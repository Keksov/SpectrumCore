program SpectrumCoreFftwWorkerProbe;
{
  Minimal long-lived JSON worker to prove:
    - FFTW integration through the native static binding
    - open-analysis / get-tile / point-query / area-query / close-analysis
    - process-boundary friendly query contract for SpectrumCore
    - analysis-affecting config that can later be reused by other outputs
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Math, base64,
  fpjson, jsonparser,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreFftwAnalysis,
  SpectrumCoreWavReader,
  SpectrumCoreAudioReader,
  SpectrumCoreFftw3f,
  SpectrumCoreViewportCache,
  SpectrumCoreOverview,
  SpectrumCoreTileCache,
  SpectrumCoreTileDiskCache,
  SpectrumCoreMatrixWriter,
  SpectrumCoreSha256,
  SpectrumCoreBackendCaps,
  SpectrumCoreAvtxBridge,
  SpectrumCoreFftwBackend,
  SpectrumCoreAvtxBackend,
  SpectrumCoreTransformKernel,
  SpectrumCoreAuxTransformRequests;

const
  { SF11.5: max FFTs computed per emitted column in the display-resolution path. Each
    output column max-pools up to this many sub-samples of its full-res frame bucket,
    restoring the old max-pool quality; the extra FFTs are ~free (JSON emit is the floor). }
  DISPLAY_RES_MAX_OVERSAMPLE = 32;

var
  Current: TFftwAnalysis = nil;
  AuxKernel: TTransformKernel = nil;
  JsonFs: TFormatSettings;
  TileCache: TViewportCache;
  LastTileToken: Integer = 0;  { the last one given out, see NewTileToken }
  TileCacheRangeStartHz: Double = 0.0;
  TileCacheRangeStopHz: Double = 0.0;
  { W3: budgeted LRU cache of whole computed (full-resolution) tiles, in front of the
    Audacity-derived row-reuse TileCache. Bounds worker tile memory for long-file /
    time-slider browsing regardless of how many distinct ranges are visited. }
  TileResultCache: TTileCache = nil;
  TileResultBudgetBytes: Int64 = 8 * 1024 * 1024;  { 8 MiB; overridable per open-analysis }

type
  TMdctPreviewItem = record
    FrameIndex: Integer;
    FrameTimeSec: Double;
    SampleStart: Int64;
    SourceLength: Integer;
    ForwardResult: TAuxTransformResult;
    PreviewResult: TAuxTransformResult;
    EditedCoefficients: TAvtxFloatBuffer;
    PeakAbs: Double;
    Rms: Double;
  end;

{ SCA-D10: every version of an analysis' samples has a token of its own, never given out twice; the
  token is part of the key in both tile caches. So an open or a close leaves the others' tiles alone,
  a patch only gives new tokens to the patched analyses, and tiles nobody can ask for any more are
  evicted by the budget. }
function NewTileToken: Integer;
begin
  Inc(LastTileToken);
  Result := LastTileToken;
end;

procedure ResetTileCacheState;
begin
  InitViewportCache(TileCache);
  TileCacheRangeStartHz := 0.0;
  TileCacheRangeStopHz := 0.0;
  FreeAndNil(TileResultCache);
  if TileResultBudgetBytes < 1 then TileResultBudgetBytes := 1;
  TileResultCache := TTileCache.Create(TileResultBudgetBytes);
end;

procedure ResetAuxKernelState;
begin
  if AuxKernel <> nil then
    FreeAndNil(AuxKernel);
end;

function EnsureAuxKernel: TTransformKernel;
begin
  if AuxKernel = nil then
    AuxKernel := TTransformKernel.Create(TStaticFftwBackend.Create,
      TAvtxAuxBackend.Create);
  Result := AuxKernel;
end;

function TileViewportStartTimeSec(AAnalysis: TFftwAnalysis;
  AFrameStart: Integer): Double;
begin
  Result := (Int64(AFrameStart) * AAnalysis.HopSize) / AAnalysis.SampleRate;
end;

procedure BuildTileFrequencyMap(const AConfig: TSpectrumAnalysisConfig;
  ARangeStartHz, ARangeStopHz: Double; ADisplayBinCount: Integer;
  out AFrequencies: array of Double);
var
  BinIdx: Integer;
begin
  for BinIdx := 0 to ADisplayBinCount - 1 do
    AFrequencies[BinIdx] := ProjectedFrequencyHz(AConfig, ARangeStartHz,
      ARangeStopHz, BinIdx, ADisplayBinCount);
end;

procedure ComputeTileValues(AAnalysis: TFftwAnalysis; AFrameStart,
  AFrameCount, ADisplayBinCount, AReuseBegin, AReuseEnd, AOldX0: Integer;
  const AFrequencies: array of Double; const AOldValues: array of Single;
  out AValues: array of Single);
var
  FrameIdx: Integer;
  BinIdx: Integer;
  RowOffset: Integer;
  SourceRowOffset: Integer;
begin
  for FrameIdx := 0 to AFrameCount - 1 do
  begin
    RowOffset := FrameIdx * ADisplayBinCount;
    if (FrameIdx >= AReuseBegin) and (FrameIdx < AReuseEnd) then
    begin
      SourceRowOffset := (FrameIdx + AOldX0) * ADisplayBinCount;
      Move(AOldValues[SourceRowOffset], AValues[RowOffset],
        ADisplayBinCount * SizeOf(Single));
      Continue;
    end;

    for BinIdx := 0 to ADisplayBinCount - 1 do
      AValues[RowOffset + BinIdx] := AAnalysis.InterpolatedDataValueAtFrequency(
        AFrameStart + FrameIdx, AFrequencies[BinIdx]);
  end;
end;

function CanReuseTileCache(const ASignature: TViewportCacheSignature;
  AFrameCount, ADisplayBinCount: Integer; ARangeStartHz,
  ARangeStopHz: Double): Boolean;
begin
  Result := (TileCache.Len = AFrameCount) and
    (TileCache.BinCount = ADisplayBinCount) and
    SameValue(TileCacheRangeStartHz, ARangeStartHz) and
    SameValue(TileCacheRangeStopHz, ARangeStopHz) and
    ViewportCacheMatches(TileCache, ASignature);
end;

function EscapeJson(const S: string): string;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '\"', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '\r', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
end;

function JsonFloat(const V: Double): string;
begin
  if IsNan(V) or IsInfinite(V) then
    Result := '0'
  else
    Result := FloatToStrF(V, ffFixed, 18, 6, JsonFs);
end;

procedure WriteJsonFloatBuffer(const AData: TAvtxFloatBuffer;
  ALogicalLength: Integer; AStrideBytes: PtrInt);
var
  Index: Integer;
  StrideElems: Integer;
begin
  StrideElems := Max(1, AStrideBytes div SizeOf(Single));
  Write('[');
  for Index := 0 to ALogicalLength - 1 do
  begin
    if Index > 0 then
      Write(',');
    Write(JsonFloat(AData[Index * StrideElems]));
  end;
  Write(']');
end;

procedure WriteBridgeFlags(AFlags: TAvtxBridgeFlags);
var
  NeedSeparator: Boolean;
begin
  NeedSeparator := False;
  Write('[');
  if (AFlags and AVTX_BRIDGE_FLAG_UNALIGNED) <> 0 then
  begin
    Write('"unaligned"');
    NeedSeparator := True;
  end;
  if (AFlags and AVTX_BRIDGE_FLAG_FULL_IMDCT) <> 0 then
  begin
    if NeedSeparator then
      Write(',');
    Write('"full-output"');
  end;
  Write(']');
end;

procedure WriteError(const ACmd, AMessage: string);
begin
  Write('{"ok":false');
  if ACmd <> '' then
    Write(',"cmd":"', EscapeJson(ACmd), '"');
  Write(',"error":"', EscapeJson(AMessage), '"}');
  WriteLn;
  Flush(Output);
end;

procedure WriteAuxTransformResponse(const ARoute: TTransformRoute;
  const AResult: TAuxTransformResult);
begin
  Write('{"ok":true,"cmd":"aux-transform"');
  Write(',"operation":"', KernelOperationName(AResult.Operation), '"');
  Write(',"backend":"', EscapeJson(ARoute.BackendName), '"');
  Write(',"role":"', EscapeJson(BackendRoleName(ARoute.Role)), '"');
  Write(',"bridgeVersion":"', EscapeJson(AvtxBridgeVersion), '"');
  Write(',"apiLevel":', AvtxBridgeApiLevel);
  Write(',"binding":"');
  if AVTX_BRIDGE_AVAILABLE then
    Write('native-static')
  else
    Write('unavailable');
  Write('"');
  Write(',"logicalOutputLength":', AResult.LogicalOutputLength);
  Write(',"outputStrideBytes":', AResult.OutputStrideBytes);
  Write(',"effectiveFlags":');
  WriteBridgeFlags(AResult.EffectiveBridgeFlags);
  Write(',"output":');
  WriteJsonFloatBuffer(AResult.Output, AResult.LogicalOutputLength,
    AResult.OutputStrideBytes);
  Write('}');
  WriteLn;
  Flush(Output);
end;

function DenseFloatBufferCopy(const AData: TAvtxFloatBuffer;
  ALogicalLength: Integer; AStrideBytes: PtrInt): TAvtxFloatBuffer;
var
  Index: Integer;
  StrideElems: Integer;
begin
  StrideElems := Max(1, AStrideBytes div SizeOf(Single));
  SetLength(Result, ALogicalLength);
  for Index := 0 to ALogicalLength - 1 do
    Result[Index] := AData[Index * StrideElems];
end;

function BufferPeakAbs(const AData: TAvtxFloatBuffer; ALogicalLength: Integer;
  AStrideBytes: PtrInt): Double;
var
  Index: Integer;
  SampleValue: Double;
  StrideElems: Integer;
begin
  Result := 0.0;
  StrideElems := Max(1, AStrideBytes div SizeOf(Single));
  for Index := 0 to ALogicalLength - 1 do
  begin
    SampleValue := Abs(AData[Index * StrideElems]);
    if SampleValue > Result then
      Result := SampleValue;
  end;
end;

function BufferRms(const AData: TAvtxFloatBuffer; ALogicalLength: Integer;
  AStrideBytes: PtrInt): Double;
var
  Index: Integer;
  SampleValue: Double;
  SumSquares: Double;
  StrideElems: Integer;
begin
  if ALogicalLength <= 0 then
    Exit(0.0);

  SumSquares := 0.0;
  StrideElems := Max(1, AStrideBytes div SizeOf(Single));
  for Index := 0 to ALogicalLength - 1 do
  begin
    SampleValue := AData[Index * StrideElems];
    SumSquares := SumSquares + (SampleValue * SampleValue);
  end;
  Result := Sqrt(SumSquares / ALogicalLength);
end;

procedure WriteMdctEditPreviewResponse(const ARoute: TTransformRoute;
  const AForwardResult, APreviewResult: TAuxTransformResult;
  const AEditedCoefficients: TAvtxFloatBuffer; AGain: Double;
  AMuteStart, AMuteCount, ASourceLength: Integer; const ASourceMode,
  AAnalysisId: string; AFrameIndex: Integer; AFrameTimeSec: Double;
  ASampleStart: Int64);
begin
  Write('{"ok":true,"cmd":"mdct-edit-preview"');
  Write(',"sourceMode":"', EscapeJson(ASourceMode), '"');
  if AAnalysisId <> '' then
  begin
    Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
    Write(',"frameIndex":', AFrameIndex);
    Write(',"frameTimeSec":', JsonFloat(AFrameTimeSec));
    Write(',"sampleStart":', ASampleStart);
  end;
  Write(',"backend":"', EscapeJson(ARoute.BackendName), '"');
  Write(',"role":"', EscapeJson(BackendRoleName(ARoute.Role)), '"');
  Write(',"bridgeVersion":"', EscapeJson(AvtxBridgeVersion), '"');
  Write(',"apiLevel":', AvtxBridgeApiLevel);
  Write(',"binding":"');
  if AVTX_BRIDGE_AVAILABLE then
    Write('native-static')
  else
    Write('unavailable');
  Write('"');
  Write(',"sourceLength":', ASourceLength);
  Write(',"logicalCoeffCount":', AForwardResult.LogicalOutputLength);
  Write(',"previewLength":', APreviewResult.LogicalOutputLength);
  Write(',"gain":', JsonFloat(AGain));
  Write(',"muteStart":', AMuteStart);
  Write(',"muteCount":', AMuteCount);
  Write(',"coefficients":');
  WriteJsonFloatBuffer(AForwardResult.Output, AForwardResult.LogicalOutputLength,
    AForwardResult.OutputStrideBytes);
  Write(',"editedCoefficients":');
  WriteJsonFloatBuffer(AEditedCoefficients, Length(AEditedCoefficients),
    SizeOf(Single));
  Write(',"previewSamples":');
  WriteJsonFloatBuffer(APreviewResult.Output, APreviewResult.LogicalOutputLength,
    APreviewResult.OutputStrideBytes);
  Write(',"peakAbs":', JsonFloat(BufferPeakAbs(APreviewResult.Output,
    APreviewResult.LogicalOutputLength, APreviewResult.OutputStrideBytes)));
  Write(',"rms":', JsonFloat(BufferRms(APreviewResult.Output,
    APreviewResult.LogicalOutputLength, APreviewResult.OutputStrideBytes)));
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WriteMdctPreviewItem(const AItem: TMdctPreviewItem);
begin
  Write('{"frameIndex":', AItem.FrameIndex);
  Write(',"frameTimeSec":', JsonFloat(AItem.FrameTimeSec));
  Write(',"sampleStart":', AItem.SampleStart);
  Write(',"sourceLength":', AItem.SourceLength);
  Write(',"logicalCoeffCount":', AItem.ForwardResult.LogicalOutputLength);
  Write(',"previewLength":', AItem.PreviewResult.LogicalOutputLength);
  Write(',"coefficients":');
  WriteJsonFloatBuffer(AItem.ForwardResult.Output,
    AItem.ForwardResult.LogicalOutputLength,
    AItem.ForwardResult.OutputStrideBytes);
  Write(',"editedCoefficients":');
  WriteJsonFloatBuffer(AItem.EditedCoefficients, Length(AItem.EditedCoefficients),
    SizeOf(Single));
  Write(',"previewSamples":');
  WriteJsonFloatBuffer(AItem.PreviewResult.Output,
    AItem.PreviewResult.LogicalOutputLength,
    AItem.PreviewResult.OutputStrideBytes);
  Write(',"peakAbs":', JsonFloat(AItem.PeakAbs));
  Write(',"rms":', JsonFloat(AItem.Rms));
  Write('}');
end;

procedure WriteMdctEditPreviewRangeResponse(const ARoute: TTransformRoute;
  const AAnalysisId: string; AFrameStart, AFrameEnd, AFrameStep,
  ASampleCount: Integer; AGain: Double; AMuteStart, AMuteCount: Integer;
  const AItems: array of TMdctPreviewItem);
var
  Index: Integer;
  MaxPeakAbs: Double;
  SumRms: Double;
begin
  MaxPeakAbs := 0.0;
  SumRms := 0.0;
  for Index := 0 to High(AItems) do
  begin
    if AItems[Index].PeakAbs > MaxPeakAbs then
      MaxPeakAbs := AItems[Index].PeakAbs;
    SumRms := SumRms + AItems[Index].Rms;
  end;

  Write('{"ok":true,"cmd":"mdct-edit-preview-range"');
  Write(',"sourceMode":"analysis-range"');
  Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write(',"frameStart":', AFrameStart);
  Write(',"frameEnd":', AFrameEnd);
  Write(',"frameStep":', AFrameStep);
  Write(',"sampleCount":', ASampleCount);
  Write(',"itemCount":', Length(AItems));
  Write(',"backend":"', EscapeJson(ARoute.BackendName), '"');
  Write(',"role":"', EscapeJson(BackendRoleName(ARoute.Role)), '"');
  Write(',"bridgeVersion":"', EscapeJson(AvtxBridgeVersion), '"');
  Write(',"apiLevel":', AvtxBridgeApiLevel);
  Write(',"binding":"');
  if AVTX_BRIDGE_AVAILABLE then
    Write('native-static')
  else
    Write('unavailable');
  Write('"');
  Write(',"gain":', JsonFloat(AGain));
  Write(',"muteStart":', AMuteStart);
  Write(',"muteCount":', AMuteCount);
  Write(',"maxPeakAbs":', JsonFloat(MaxPeakAbs));
  if Length(AItems) > 0 then
    Write(',"meanRms":', JsonFloat(SumRms / Length(AItems)))
  else
    Write(',"meanRms":0');
  Write(',"items":[');
  for Index := 0 to High(AItems) do
  begin
    if Index > 0 then
      Write(',');
    WriteMdctPreviewItem(AItems[Index]);
  end;
  Write(']}');
  WriteLn;
  Flush(Output);
end;

procedure WriteOpenAnalysisResponse(AAnalysis: TFftwAnalysis);
begin
  Write('{"ok":true,"cmd":"open-analysis"');
  Write(',"analysisId":"', EscapeJson(AAnalysis.AnalysisId), '"');
  Write(',"sampleRate":', AAnalysis.SampleRate);
  Write(',"windowSize":', AAnalysis.WindowSize);
  Write(',"fftLength":', AAnalysis.FftLength);
  Write(',"zeroPaddingFactor":', AAnalysis.Config.ZeroPaddingFactor);
  Write(',"hopSize":', AAnalysis.HopSize);
  Write(',"overlap":', JsonFloat(AAnalysis.Config.Overlap));
  Write(',"windowFunc":"', AnalysisWindowFuncName(AAnalysis.Config.WindowFunc), '"');
  Write(',"data":"', AnalysisDataModeName(AAnalysis.Config.DataMode), '"');
  Write(',"fscale":"', AnalysisFrequencyScaleName(AAnalysis.Config.FrequencyScale), '"');
  Write(',"scale":"', AnalysisIntensityScaleName(AAnalysis.Config.IntensityScale), '"');
  Write(',"startHz":', JsonFloat(EffectiveStartFrequencyHz(AAnalysis.Config)));
  Write(',"stopHz":', JsonFloat(EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate)));
  Write(',"gain":', JsonFloat(AAnalysis.Config.Gain));
  Write(',"frequencyGain":', JsonFloat(AAnalysis.Config.FrequencyGain));
  Write(',"drange":', JsonFloat(AAnalysis.Config.DynamicRangeDb));
  Write(',"limit":', JsonFloat(AAnalysis.Config.LimitDb));
  Write(',"saturation":', JsonFloat(AAnalysis.Config.Saturation));
  Write(',"mode":"', AnalysisChannelModeName(AAnalysis.Config.ChannelMode), '"');
  Write(',"binding":"');
  if FFTWF_BINDING_AVAILABLE then
    Write('native-static')
  else
    Write('unavailable');
  Write('"');
  Write(',"frameCount":', AAnalysis.FrameCount);
  Write(',"binCount":', AAnalysis.SpectrumSize);
  Write(',"channelCount":', AAnalysis.Channels);
  Write(',"durationS":', JsonFloat(AAnalysis.DurationSec));
  { F-0107 (SWR-D12): which decoded copy this analysis shares, and what all copies cost now. }
  Write(',"samplesKey":"', EscapeJson(AAnalysis.SamplesKey), '"');
  Write(',"decodedBytes":', DecodedSamplesBytes);
  { WMM1.1 (WMM-D7): decodedBytes is private memory only; a mapped WAV is counted here instead,
    each file once. `mapped` — this analysis reads a mapped file (no copy of the channel). }
  Write(',"mapped":', LowerCase(BoolToStr(AAnalysis.IsMapped, True)));
  Write(',"mappedBytes":', MappedSamplesBytes);
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WritePointQueryResponse(const AAnalysisId: string; const AResult: TFftwPointQuery);
begin
  Write('{"ok":true,"cmd":"point-query"');
  Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write(',"frameIndex":', AResult.FrameIndex);
  Write(',"binIndex":', AResult.BinIndex);
  Write(',"frameTimeSec":', JsonFloat(AResult.FrameTimeSec));
  Write(',"binHz":', JsonFloat(AResult.BinHz));
  Write(',"value":', JsonFloat(AResult.Value));
  Write(',"magnitude":', JsonFloat(AResult.Magnitude));
  Write(',"db":', JsonFloat(AResult.Db));
  Write(',"displayDb":', JsonFloat(AResult.DisplayDb));
  Write(',"normalized":', JsonFloat(AResult.Normalized));
  Write(',"scaled":', JsonFloat(AResult.Scaled));
  Write(',"phase":', JsonFloat(AResult.Phase));
  Write(',"unwrappedPhase":', JsonFloat(AResult.UnwrappedPhase));
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WriteAreaQueryResponse(const AAnalysisId: string; const AResult: TFftwAreaQuery);
begin
  Write('{"ok":true,"cmd":"area-query"');
  Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write(',"frameStart":', AResult.FrameStart);
  Write(',"frameEnd":', AResult.FrameEnd);
  Write(',"binStart":', AResult.BinStart);
  Write(',"binEnd":', AResult.BinEnd);
  Write(',"cellCount":', AResult.CellCount);
  Write(',"meanValue":', JsonFloat(AResult.MeanValue));
  Write(',"meanMagnitude":', JsonFloat(AResult.MeanMagnitude));
  Write(',"peakValue":', JsonFloat(AResult.PeakValue));
  Write(',"maxMagnitude":', JsonFloat(AResult.MaxMagnitude));
  Write(',"maxDb":', JsonFloat(AResult.MaxDb));
  Write(',"peakDisplayDb":', JsonFloat(AResult.PeakDisplayDb));
  Write(',"peakNormalized":', JsonFloat(AResult.PeakNormalized));
  Write(',"peakPhase":', JsonFloat(AResult.PeakPhase));
  Write(',"peakUnwrappedPhase":', JsonFloat(AResult.PeakUnwrappedPhase));
  Write(',"peakFrameIndex":', AResult.PeakFrameIndex);
  Write(',"peakBinIndex":', AResult.PeakBinIndex);
  Write(',"peakTimeSec":', JsonFloat(AResult.PeakTimeSec));
  Write(',"peakFreqHz":', JsonFloat(AResult.PeakFreqHz));
  Write('}');
  WriteLn;
  Flush(Output);
end;

{ FNV-1a 64-bit over the request signature that determines the full-resolution tile
  values (zoom-independent: zoom is applied afterwards from the cached full-res tile). }
{$push}{$Q-}{$R-}
function ComputeTileCacheKey(AAnalysis: TFftwAnalysis; ATileToken: Integer;
  AFrameStart, AFrameCount, ADisplayBinCount: Integer;
  ARangeStartHz, ARangeStopHz: Double): Int64;
var
  H: QWord;

  procedure MixBytes(AValue: QWord);
  var
    k: Integer;
  begin
    for k := 0 to 7 do
    begin
      H := (H xor (AValue and $FF)) * QWord(1099511628211);
      AValue := AValue shr 8;
    end;
  end;

begin
  H := QWord(14695981039346656037);
  MixBytes(QWord(AFrameStart));
  MixBytes(QWord(AFrameCount));
  MixBytes(QWord(ADisplayBinCount));
  MixBytes(PQWord(@ARangeStartHz)^);
  MixBytes(PQWord(@ARangeStopHz)^);
  MixBytes(QWord(Ord(AAnalysis.Config.DataMode)));
  MixBytes(QWord(Ord(AAnalysis.Config.FrequencyScale)));
  MixBytes(QWord(Round(AAnalysis.Config.FrequencyGain * 1000000)));
  MixBytes(QWord(ATileToken));
  Result := Int64(H);
end;
{$pop}

{ wave-spectrum-cache WC2.2 (WC-D5 REVISED): the disk-cache key for a coarse (display-res) tile.
  Composes the analysis identity (content + params hash, set at open-analysis) with this tile's
  geometry (zoom, frame span, display bins, frequency range). Empty content/params hash => no cache. }
function BuildTileDiskKey(AAnalysis: TFftwAnalysis; AFrameStart, AFrameCount, AZoom,
  ADisplayBinCount: Integer; ARangeStartHz, ARangeStopHz: Double): string;
var
  Fs: TFormatSettings;
  Geom: string;
begin
  Fs := DefaultFormatSettings;
  Fs.DecimalSeparator := '.';
  Geom := Format('z%d.fs%d.fc%d.b%d.%s.%s',
    [AZoom, AFrameStart, AFrameCount, ADisplayBinCount,
     FloatToStrF(ARangeStartHz, ffFixed, 15, 4, Fs),
     FloatToStrF(ARangeStopHz, ffFixed, 15, 4, Fs)]);
  Result := TileBlobKey(AAnalysis.TileContentHash, AAnalysis.TileParamsHash, Geom);
end;

{ wave-spectrum-cache WC2.2: paramsHash over ONLY the fields that change a stored tile's VALUES —
  the STFT shape (window/hop/zeroPad/channel/overlap/winFunc) and the value mapping (dataMode/fscale/
  frequencyGain), mirroring the in-memory viewport-cache Signature. Intensity/colour fields (scale,
  drange, limit, saturation, gain) are applied later and are deliberately excluded, so changing
  brightness still reuses the cached STFT blobs. }
function ComputeAnalysisParamsHash(const AConfig: TSpectrumAnalysisConfig): string;
var
  Fs: TFormatSettings;
  S: AnsiString;
begin
  Fs := DefaultFormatSettings;
  Fs.DecimalSeparator := '.';
  S := Format('w%d.h%d.z%d.c%d.ov%.6f.wf%d.dm%d.fs%d.fg%.6f',
    [AConfig.WindowSize, AConfig.HopSize, AConfig.ZeroPaddingFactor, AConfig.ChannelIdx,
     AConfig.Overlap, Ord(AConfig.WindowFunc), Ord(AConfig.DataMode),
     Ord(AConfig.FrequencyScale), AConfig.FrequencyGain], Fs);
  Result := Sha256Hex(S[1], Length(S));
end;

procedure WriteTileResponse(AAnalysis: TFftwAnalysis; ATileToken: Integer;
  AFrameStart, AFrameCount, ABinStart, ABinCount, ADisplayBinCount: Integer;
  AUseConfiguredRange: Boolean; AZoom: Integer);
var
  FrameIdx: Integer;
  BinIdx: Integer;
  CopyBegin: Integer;
  CopyEnd: Integer;
  OldX0: Integer;
  Correction: Double;
  RangeStartHz: Double;
  RangeStopHz: Double;
  Signature: TViewportCacheSignature;
  BinFrequenciesHz: array of Double;
  TileValues: array of Single;
  Pyr: TOverviewPyramid;
  UsePyramid: Boolean;
  EmitFrames: Integer;
  Factor: Integer;
  SrcFrame: Integer;
  CacheKey: Int64;
  CachedVals: TTileFloatArray;
  CacheHit: Boolean;
  { wave-spectrum-cache WC2.2: persistent coarse-tile disk cache. }
  CoarseCacheable: Boolean;
  DiskHit: Boolean;
  DiskCacheHit: Boolean;
  TileDiskKey: string;
  DiskEmit, DiskBins: Integer;
  DiskVals: TTileBlobArray;
  { SF11.5: bounded-oversample max-pool for the display-res path. }
  KPool: Integer;
  SubStride: Integer;
  { SF11.6: base64 float32 blob emit. }
  OutBins: array of Single;
  RawBytes: AnsiString;
begin
  if AUseConfiguredRange then
  begin
    RangeStartHz := EffectiveStartFrequencyHz(AAnalysis.Config);
    RangeStopHz := EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate);
  end
  else
  begin
    RangeStartHz := AAnalysis.BinHz(ABinStart);
    RangeStopHz := AAnalysis.BinHz(ABinStart + ABinCount - 1);
  end;

  Signature := DefaultViewportCacheSignature;
  Signature.DirtyToken := ATileToken;
  Signature.SamplesPerPixel := AAnalysis.HopSize;
  Signature.StartTimeSec := TileViewportStartTimeSec(AAnalysis, AFrameStart);
  Signature.SampleRate := AAnalysis.SampleRate;
  Signature.StretchRatio := 1.0;
  Signature.WindowSize := AAnalysis.WindowSize;
  Signature.FrequencyGain := AAnalysis.Config.FrequencyGain;
  Signature.DataMode := AAnalysis.Config.DataMode;
  Signature.FrequencyScale := AAnalysis.Config.FrequencyScale;

  SetLength(BinFrequenciesHz, ADisplayBinCount);
  BuildTileFrequencyMap(AAnalysis.Config, RangeStartHz, RangeStopHz,
    ADisplayBinCount, BinFrequenciesHz);

  if AZoom < 0 then AZoom := 0;
  Pyr := nil;
  Factor := 1;
  EmitFrames := AFrameCount;
  UsePyramid := False;
  CacheHit := False;
  DiskCacheHit := False;

  if (AZoom > 0) and AAnalysis.IsLazy and
     (AAnalysis.Config.DataMode <> admPitchEAC) then
  begin
    { SF11.4 (Audacity-style) + SF11.5 (bounded-oversample max-pool): the display-res
      path computes only a handful of FFTs per emitted column instead of the full-res
      STFT over the whole span. Each output column covers a bucket of `Factor` full-res
      frames; we compute K = min(Factor, DISPLAY_RES_MAX_OVERSAMPLE) frames spread across
      the bucket (sub-stride Factor/K) and take the MAX per display bin, restoring the old
      max-pool's bright/transient-preserving look at a fraction of the cost (JSON emit is
      the floor anyway). Shallow zoom (Factor<=K) computes the whole bucket = full quality. }

    { wave-spectrum-cache WC2.2 (WC-D5 REVISED): these coarse (display-res) tiles are the ones
      persisted to disk. Try the disk cache first — on a hit we emit the stored blob with NO STFT,
      so a re-open across a reload/restart skips the "cold overview" recompute. On a miss compute as
      before, then persist. An empty TileCacheDir (cache not wired / disabled) skips all of this. }
    CoarseCacheable := AAnalysis.TileCacheDir <> '';
    TileDiskKey := '';
    DiskHit := False;
    if CoarseCacheable then
    begin
      TileDiskKey := BuildTileDiskKey(AAnalysis, AFrameStart, AFrameCount, AZoom,
        ADisplayBinCount, RangeStartHz, RangeStopHz);
      if ReadTileBlob(AAnalysis.TileCacheDir, TileDiskKey, DiskEmit, DiskBins, DiskVals) and
         (DiskBins = ADisplayBinCount) and (DiskEmit > 0) then
      begin
        EmitFrames := DiskEmit;
        SetLength(TileValues, DiskEmit * DiskBins);
        if Length(TileValues) > 0 then
          Move(DiskVals[0], TileValues[0], Length(TileValues) * SizeOf(Single));
        DiskHit := True;
        DiskCacheHit := True;
      end;
    end;

    if not DiskHit then
    begin
      Factor := 1 shl AZoom;
      EmitFrames := (AFrameCount + Factor - 1) div Factor;
      if EmitFrames < 1 then EmitFrames := 1;

      KPool := Factor;
      if KPool > DISPLAY_RES_MAX_OVERSAMPLE then KPool := DISPLAY_RES_MAX_OVERSAMPLE;
      if KPool < 1 then KPool := 1;
      SubStride := Factor div KPool;
      if SubStride < 1 then SubStride := 1;

      { Compute KPool decimated sub-frames per column and MAX-POOL the raw magnitude
        spectra into EmitFrames pooled columns; the per-column frequency interpolation then
        runs once per output column (not once per sub-frame). }
      EmitFrames := AAnalysis.EnsureColumnsMaxPooled(AFrameStart, SubStride, EmitFrames, KPool);
      if EmitFrames < 1 then EmitFrames := 1;
      SetLength(TileValues, EmitFrames * ADisplayBinCount);
      try
        ComputeTileValues(AAnalysis, 0, EmitFrames, ADisplayBinCount,
          0, 0, 0, BinFrequenciesHz, TileCache.Values, TileValues);
      finally
        AAnalysis.ClearRange;
      end;

      if CoarseCacheable then
        WriteTileBlob(AAnalysis.TileCacheDir, TileDiskKey, EmitFrames, ADisplayBinCount, TileValues);
    end;
  end
  else
  begin
    { Full-resolution path (zoom=0 / narrow views / eager reassignment). W3 whole-tile
      cache in front of the row-reuse TileCache; on a hit skip the per-frame frequency
      interpolation and just (re)apply the zoom pyramid below. }
    CacheKey := ComputeTileCacheKey(AAnalysis, ATileToken, AFrameStart, AFrameCount,
      ADisplayBinCount, RangeStartHz, RangeStopHz);
    SetLength(TileValues, AFrameCount * ADisplayBinCount);
    if (TileResultCache <> nil) and
       TileResultCache.TryGet(CacheKey, CachedVals) and
       (Length(CachedVals) = AFrameCount * ADisplayBinCount) then
    begin
      if Length(TileValues) > 0 then
        Move(CachedVals[0], TileValues[0], Length(TileValues) * SizeOf(Single));
      CacheHit := True;
    end
    else
    begin
      CopyBegin := 0;
      CopyEnd := 0;
      OldX0 := 0;
      Correction := 0.0;
      if CanReuseTileCache(Signature, AFrameCount, ADisplayBinCount,
         RangeStartHz, RangeStopHz) then
        FindViewportCopyRange(TileCache.Where, TileCache.Len, AFrameCount,
          Signature, OldX0, Correction, CopyBegin, CopyEnd);

      { Opt C: compute this tile's frame range on demand (lazy modes) before reading. }
      AAnalysis.EnsureRange(AFrameStart, AFrameCount);
      try
        ComputeTileValues(AAnalysis, AFrameStart, AFrameCount, ADisplayBinCount,
          CopyBegin, CopyEnd, OldX0, BinFrequenciesHz, TileCache.Values, TileValues);
      finally
        AAnalysis.ClearRange;
      end;

      ViewportCacheGrow(TileCache, AFrameCount, ADisplayBinCount, Signature);
      FillViewportWhere(TileCache.Where, AFrameCount, True, Correction, Signature);
      if Length(TileValues) > 0 then
        Move(TileValues[0], TileCache.Values[0], Length(TileValues) * SizeOf(Single));
      TileCacheRangeStartHz := RangeStartHz;
      TileCacheRangeStopHz := RangeStopHz;
      if TileResultCache <> nil then
        TileResultCache.Put(CacheKey, TileValues);
    end;

    { Zoom>0 (full-res path): emit the max-pooled tier via the overview pyramid. }
    UsePyramid := (AZoom > 0) and (AFrameCount > 0) and (ADisplayBinCount > 0);
    if UsePyramid then
    begin
      Pyr := TOverviewPyramid.Create(@TileValues[0], AFrameCount, ADisplayBinCount, 1);
      if AZoom > Pyr.TierCount - 1 then
        AZoom := Pyr.TierCount - 1;
      EmitFrames := Pyr.TierFrameCount(AZoom);
      Factor := Pyr.DownsampleFactor(AZoom);
    end;
  end;

  try
    Write('{"ok":true,"cmd":"get-tile"');
    Write(',"analysisId":"', EscapeJson(AAnalysis.AnalysisId), '"');
    Write(',"frameStart":', AFrameStart);
    Write(',"frameCount":', AFrameCount);
    Write(',"zoom":', AZoom);
    Write(',"emittedFrameCount":', EmitFrames);
    Write(',"tileCacheHit":', LowerCase(BoolToStr(CacheHit, True)));
    { wave-spectrum-cache WC2.2: true when this coarse tile was served from the persistent disk cache. }
    Write(',"diskTileCacheHit":', LowerCase(BoolToStr(DiskCacheHit, True)));
    if TileResultCache <> nil then
    begin
      Write(',"tileCacheBytes":', TileResultCache.TotalBytes);
      Write(',"tileCacheCount":', TileResultCache.Count);
      Write(',"tileCacheEvictions":', TileResultCache.Evictions);
    end;
    Write(',"binStart":', ABinStart);
    Write(',"binCount":', ADisplayBinCount);
    Write(',"sourceBinCount":', ABinCount);
    Write(',"data":"', AnalysisDataModeName(AAnalysis.Config.DataMode), '"');
    Write(',"fscale":"', AnalysisFrequencyScaleName(AAnalysis.Config.FrequencyScale), '"');
    Write(',"viewStartHz":', JsonFloat(EffectiveStartFrequencyHz(AAnalysis.Config)));
    Write(',"viewStopHz":', JsonFloat(EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate)));

    Write(',"binFrequenciesHz":[');
    for BinIdx := 0 to ADisplayBinCount - 1 do
    begin
      if BinIdx > 0 then
        Write(',');
      Write(JsonFloat(BinFrequenciesHz[BinIdx]));
    end;
    Write(']');
    { SF11.6: emit the bin matrix as a base64 little-endian Float32 blob (row-major
      [frame][bin]) instead of per-bin JSON -> no FloatToStrF over the bulk data.
      CT-D9: the field "frames" is NOT emitted. It used to be sent as a permanently empty
      array "for older readers", and that is precisely what let a dead reader survive
      unnoticed (F-0053: the parity harness indexed frames[0].bins for two releases).
      An absent field breaks such a reader loudly; an empty one lets it pass in silence. }
    SetLength(OutBins, EmitFrames * ADisplayBinCount);
    for FrameIdx := 0 to EmitFrames - 1 do
      for BinIdx := 0 to ADisplayBinCount - 1 do
      begin
        if UsePyramid then
          OutBins[(FrameIdx * ADisplayBinCount) + BinIdx] := Pyr.Value(AZoom, FrameIdx, BinIdx)
        else
          OutBins[(FrameIdx * ADisplayBinCount) + BinIdx] := TileValues[(FrameIdx * ADisplayBinCount) + BinIdx];
      end;
    RawBytes := '';
    if Length(OutBins) > 0 then
      SetString(RawBytes, PAnsiChar(@OutBins[0]), Length(OutBins) * SizeOf(Single));
    Write(',"binsB64":"', EncodeStringBase64(RawBytes), '"');
    Write('}');
    WriteLn;
    Flush(Output);
  finally
    Pyr.Free;
  end;
end;

procedure WriteCloseResponse(const AAnalysisId: string);
begin
  Write('{"ok":true,"cmd":"close-analysis"');
  if AAnalysisId <> '' then
    Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write('}');
  WriteLn;
  Flush(Output);
end;

function JsonValue(AObj: TJSONObject; const AName: string): TJSONData;
begin
  Result := AObj.FindPath(AName);
end;

function JsonHas(AObj: TJSONObject; const AName: string): Boolean;
begin
  Result := JsonValue(AObj, AName) <> nil;
end;

function JsonString(AObj: TJSONObject; const AName, ADefault: string): string;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsString;
end;

function JsonInteger(AObj: TJSONObject; const AName: string; ADefault: Integer): Integer;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsInteger;
end;

function JsonFloatValue(AObj: TJSONObject; const AName: string; ADefault: Double): Double;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsFloat;
end;

function JsonBooleanValue(AObj: TJSONObject; const AName: string;
  ADefault: Boolean): Boolean;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsBoolean;
end;

function JsonFloatBufferValue(AObj: TJSONObject;
  const AName: string): TAvtxFloatBuffer;
var
  D: TJSONData;
  Arr: TJSONArray;
  Index: Integer;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    raise Exception.CreateFmt('%s is required', [AName]);
  if D.JSONType <> jtArray then
    raise Exception.CreateFmt('%s must be a JSON array', [AName]);

  Arr := TJSONArray(D);
  SetLength(Result, Arr.Count);
  for Index := 0 to Arr.Count - 1 do
    Result[Index] := Arr.Items[Index].AsFloat;
end;

function ParseAuxOperation(const AValue: string): TKernelOperation;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = 'mdct-forward') or (LowerValue = 'mdct') then
    Exit(koMdctForward);
  if (LowerValue = 'mdct-inverse') or (LowerValue = 'imdct') then
    Exit(koMdctInverse);
  if (LowerValue = 'mdct-inverse-full') or (LowerValue = 'imdct-full') then
    Exit(koMdctInverseFull);
  if LowerValue = 'dct-forward' then
    Exit(koDctForward);
  if LowerValue = 'dct-inverse' then
    Exit(koDctInverse);
  if LowerValue = 'dst-forward' then
    Exit(koDstForward);
  if LowerValue = 'dst-inverse' then
    Exit(koDstInverse);
  raise Exception.CreateFmt('unsupported aux operation: %s', [AValue]);
end;

procedure ParseAuxFlags(AObj: TJSONObject; var ARequest: TAuxTransformRequest);
var
  D: TJSONData;
  Arr: TJSONArray;
  FlagName: string;
  Index: Integer;
begin
  if JsonHas(AObj, 'flags') then
  begin
    D := JsonValue(AObj, 'flags');
    if D.JSONType <> jtArray then
      raise Exception.Create('flags must be a JSON array');
    Arr := TJSONArray(D);
    for Index := 0 to Arr.Count - 1 do
    begin
      FlagName := LowerCase(Trim(Arr.Items[Index].AsString));
      if FlagName = 'unaligned' then
        Include(ARequest.Flags, atrfUnaligned)
      else if (FlagName = 'full-output') or (FlagName = 'full-imdct') then
        Include(ARequest.Flags, atrfFullOutput)
      else
        raise Exception.CreateFmt('unsupported aux flag: %s', [Arr.Items[Index].AsString]);
    end;
  end;

  if JsonHas(AObj, 'unaligned') and JsonBooleanValue(AObj, 'unaligned', False) then
    Include(ARequest.Flags, atrfUnaligned);
  if JsonHas(AObj, 'fullOutput') and JsonBooleanValue(AObj, 'fullOutput', False) then
    Include(ARequest.Flags, atrfFullOutput);
end;

{ Registry of concurrently-open analyses (e.g. a stereo split opens one per
  channel). stdio commands are serial, so each command selects its analysis by id
  and EnsureCurrent switches Current. Token keys the analysis' tiles in both tile
  caches (TileTokenOf). }
type
  TAnalysisSlot = record
    AnalysisObj: TFftwAnalysis;
    Token: Integer;
  end;
var
  Analyses: array of TAnalysisSlot;

{ SF17.4 (variant C): per-tile window override. A `get-tile` with `windowOverride` is
  served from a lazy SIBLING analysis built with that window over the same source/channel
  (decode is cached, so creation is cheap; lazy => no whole-track STFT, only the visible
  tile's columns are computed). Siblings are keyed by (base analysisId, window) and freed
  when the base closes. This avoids the whole-track reconfigure the owner reported. }
type
  TSiblingSlot = record
    BaseId: string;
    Window: Integer;
    AnalysisObj: TFftwAnalysis;
    Token: Integer;
  end;
var
  Siblings: array of TSiblingSlot;

procedure FreeSiblingsFor(const ABaseId: string); forward;

function FindAnalysisSlot(const AAnalysisId: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(Analyses) do
    if Analyses[I].AnalysisObj.AnalysisId = AAnalysisId then
      Exit(I);
end;

procedure RegisterAnalysis(AAnalysis: TFftwAnalysis; AToken: Integer);
var
  Idx: Integer;
begin
  Idx := FindAnalysisSlot(AAnalysis.AnalysisId);
  if Idx >= 0 then
  begin
    { an id opened again: the siblings of the analysis it replaces read the old samples }
    FreeSiblingsFor(AAnalysis.AnalysisId);
    if Analyses[Idx].AnalysisObj <> AAnalysis then
      Analyses[Idx].AnalysisObj.Free;
    Analyses[Idx].AnalysisObj := AAnalysis;
    Analyses[Idx].Token := AToken;
    Exit;
  end;
  SetLength(Analyses, Length(Analyses) + 1);
  Analyses[High(Analyses)].AnalysisObj := AAnalysis;
  Analyses[High(Analyses)].Token := AToken;
end;

procedure UnregisterAnalysis(const AAnalysisId: string);
var
  Idx, J: Integer;
begin
  Idx := FindAnalysisSlot(AAnalysisId);
  if Idx < 0 then
    Exit;
  FreeSiblingsFor(AAnalysisId); // SF17.4: drop this base's override siblings too
  if Assigned(Analyses[Idx].AnalysisObj) then
  begin
    if Current = Analyses[Idx].AnalysisObj then
      Current := nil;
    Analyses[Idx].AnalysisObj.Free;
  end;
  for J := Idx to High(Analyses) - 1 do
    Analyses[J] := Analyses[J + 1];
  SetLength(Analyses, Length(Analyses) - 1);
end;

procedure FreeAllAnalyses;
var
  I: Integer;
  CurrentInRegistry: Boolean;
begin
  CurrentInRegistry := False;
  for I := 0 to High(Siblings) do // SF17.4: free every override sibling first
    Siblings[I].AnalysisObj.Free;
  SetLength(Siblings, 0);
  for I := 0 to High(Analyses) do
  begin
    if Analyses[I].AnalysisObj = Current then
      CurrentInRegistry := True;
    Analyses[I].AnalysisObj.Free;
  end;
  SetLength(Analyses, 0);
  if Assigned(Current) and (not CurrentInRegistry) then
    Current.Free;
  Current := nil;
end;

procedure EnsureCurrent(const AAnalysisId, ACmd: string);
var
  Idx: Integer;
begin
  if AAnalysisId <> '' then
  begin
    Idx := FindAnalysisSlot(AAnalysisId);
    if Idx < 0 then
      raise Exception.CreateFmt('%s: unknown analysisId %s', [ACmd, AAnalysisId]);
    Current := Analyses[Idx].AnalysisObj;
    Exit;
  end;
  if Current = nil then
    raise Exception.Create('no active analysis; call open-analysis first');
end;

{ The token of an open analysis or of an override sibling. }
function TileTokenOf(AAnalysis: TFftwAnalysis): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Analyses) do
    if Analyses[I].AnalysisObj = AAnalysis then
      Exit(Analyses[I].Token);
  for I := 0 to High(Siblings) do
    if Siblings[I].AnalysisObj = AAnalysis then
      Exit(Siblings[I].Token);
  raise Exception.CreateFmt('analysis %s is not registered', [AAnalysis.AnalysisId]);
end;

{ SF17.4: get (or lazily create) the override-window sibling for a base analysis. Returns
  the base itself when no override applies (override <= 0, equals the base window, or the
  base is not lazy -- e.g. reassignment, which is inherently whole-track). A sibling has a
  tile token of its own, so its tiles stay isolated from the base's. }
function ResolveTileAnalysis(ABase: TFftwAnalysis; AWindowOverride: Integer): TFftwAnalysis;
var
  I: Integer;
  Config: TSpectrumAnalysisConfig;
  Sib: TFftwAnalysis;
begin
  Result := ABase;
  if (AWindowOverride <= 0) or (AWindowOverride = ABase.WindowSize) or (not ABase.IsLazy) then
    Exit;
  for I := 0 to High(Siblings) do
    if (Siblings[I].BaseId = ABase.AnalysisId) and (Siblings[I].Window = AWindowOverride) then
      Exit(Siblings[I].AnalysisObj);
  { Not cached yet -> build a lazy sibling with the override window. Inherit the BASE hop
    so the sibling's frame grid has the SAME density as the base: same column/FFT count per
    tile (no slowdown), but each FFT is over the smaller override window (~cheaper AND sharper
    in time). Clamp hop to the window so a small override window never leaves gaps. The sibling
    shares the base's decoded samples (F-0107), so creation decodes nothing. }
  Config := ABase.Config;
  Config.WindowSize := AWindowOverride;
  Config.HopSize := ABase.HopSize;
  if Config.HopSize > AWindowOverride then Config.HopSize := AWindowOverride;
  if Config.HopSize < 1 then Config.HopSize := 1;
  { F-0107 (SWR-D12): the base's CURRENT samples — after a patch the input file is the old
    version, and a fresh decode of it would show the audio from before the edit. }
  Sib := TFftwAnalysis.Create(Config, ABase.SamplesKey);
  SetLength(Siblings, Length(Siblings) + 1);
  Siblings[High(Siblings)].BaseId := ABase.AnalysisId;
  Siblings[High(Siblings)].Window := AWindowOverride;
  Siblings[High(Siblings)].AnalysisObj := Sib;
  Siblings[High(Siblings)].Token := NewTileToken;
  Result := Sib;
end;

{ Free every sibling built for a base analysis id (called when the base closes). }
procedure FreeSiblingsFor(const ABaseId: string);
var
  I, J: Integer;
begin
  I := 0;
  while I <= High(Siblings) do
  begin
    if Siblings[I].BaseId = ABaseId then
    begin
      Siblings[I].AnalysisObj.Free;
      for J := I to High(Siblings) - 1 do
        Siblings[J] := Siblings[J + 1];
      SetLength(Siblings, Length(Siblings) - 1);
    end
    else
      Inc(I);
  end;
end;

function ClampFrameIndex(AAnalysis: TFftwAnalysis; AFrameIndex: Integer): Integer;
begin
  if AFrameIndex < 0 then
    Result := 0
  else if AFrameIndex >= AAnalysis.FrameCount then
    Result := AAnalysis.FrameCount - 1
  else
    Result := AFrameIndex;
end;

function AnalysisFrameIndexFromTimeSec(AAnalysis: TFftwAnalysis;
  ATimeSec: Double): Integer;
var
  Approx: Double;
begin
  Approx := ((ATimeSec * AAnalysis.SampleRate) - (AAnalysis.WindowSize / 2.0)) /
    AAnalysis.HopSize;
  Result := ClampFrameIndex(AAnalysis, Round(Approx));
end;

function LoadChannelSegment(const APath: string; AChannelIdx: Integer;
  AStartSample: Int64; ASampleCount: Integer): TAvtxFloatBuffer;
var
  WavInfo: TWavInfo;
  WavFile: File;
  Interleaved: array of Single;
  FrameIdx: Integer;
  FramesRead: Integer;
  Opened: Boolean;
  WholeBuf: PSingle;
  WholeCount: Int64;
begin
  if ASampleCount <= 0 then
    raise Exception.Create('mdct-edit-preview sampleCount must be > 0');

  { Non-WAV (flac/ogg/...): decode the whole channel via the unified reader, then slice. }
  if DetectAudioFormat(APath) <> afkWav then
  begin
    WholeBuf := AudioLoadChannel(APath, AChannelIdx, WavInfo, WholeCount);
    try
      if (AStartSample < 0) or (AStartSample + ASampleCount > WholeCount) then
        raise Exception.Create('mdct-edit-preview requested sample window is out of range');
      SetLength(Result, ASampleCount);
      for FrameIdx := 0 to ASampleCount - 1 do
        Result[FrameIdx] := (WholeBuf + AStartSample + FrameIdx)^;
    finally
      FreeMem(WholeBuf);
    end;
    Exit;
  end;

  Opened := False;
  try
    if not WavOpen(APath, WavFile, WavInfo) then
      raise Exception.Create('WavReader: could not locate data chunk');
    Opened := True;

    if (AChannelIdx < 0) or (AChannelIdx >= WavInfo.Channels) then
      raise Exception.CreateFmt('WavReader: channel %d out of range (file has %d)',
        [AChannelIdx, WavInfo.Channels]);
    if (AStartSample < 0) or (AStartSample + ASampleCount > WavInfo.SampleCount) then
      raise Exception.Create('mdct-edit-preview requested sample window is out of range');

    Seek(WavFile, WavInfo.DataOffset + (AStartSample * WavInfo.BytesPerFrame));
    SetLength(Interleaved, ASampleCount * WavInfo.Channels);
    FramesRead := WavReadFrames(WavFile, WavInfo, @Interleaved[0], ASampleCount);
    if FramesRead <> ASampleCount then
      raise Exception.CreateFmt('mdct-edit-preview read %d of %d samples',
        [FramesRead, ASampleCount]);

    SetLength(Result, ASampleCount);
    for FrameIdx := 0 to ASampleCount - 1 do
      Result[FrameIdx] := Interleaved[(FrameIdx * WavInfo.Channels) + AChannelIdx];
  finally
    if Opened then
      CloseFile(WavFile);
  end;
end;

procedure LoadAnalysisWindow(AAnalysis: TFftwAnalysis; AFrameIndex,
  ASampleCount: Integer; out ASamples: TAvtxFloatBuffer;
  out AFrameTimeSec: Double; out ASampleStart: Int64);
var
  CenterSample: Int64;
begin
  AFrameIndex := ClampFrameIndex(AAnalysis, AFrameIndex);
  AFrameTimeSec := AAnalysis.FrameTime(AFrameIndex);
  CenterSample := Int64(AFrameIndex) * AAnalysis.HopSize +
    (AAnalysis.WindowSize div 2);
  ASampleStart := CenterSample - (ASampleCount div 2);
  if ASampleStart < 0 then
    ASampleStart := 0
  else if ASampleStart + ASampleCount > AAnalysis.SampleCount then
    ASampleStart := AAnalysis.SampleCount - ASampleCount;

  ASamples := LoadChannelSegment(AAnalysis.InputPath, AAnalysis.ChannelIdx,
    ASampleStart, ASampleCount);
end;

procedure ResolveMdctPreviewSource(AObj: TJSONObject;
  out ASamples: TAvtxFloatBuffer; out ASourceMode, AAnalysisId: string;
  out AFrameIndex: Integer; out AFrameTimeSec: Double; out ASampleStart: Int64);
var
  Analysis: TFftwAnalysis;
  RequestedSampleCount: Integer;
begin
  ASourceMode := 'samples';
  AAnalysisId := '';
  AFrameIndex := -1;
  AFrameTimeSec := 0.0;
  ASampleStart := -1;

  if JsonHas(AObj, 'samples') then
  begin
    ASamples := JsonFloatBufferValue(AObj, 'samples');
    Exit;
  end;

  EnsureCurrent(JsonString(AObj, 'analysisId', ''), 'mdct-edit-preview');
  Analysis := Current;
  ASourceMode := 'analysis-window';
  AAnalysisId := Analysis.AnalysisId;

  RequestedSampleCount := JsonInteger(AObj, 'sampleCount', Analysis.WindowSize);
  if RequestedSampleCount <= 0 then
    raise Exception.Create('mdct-edit-preview sampleCount must be > 0');
  if Odd(RequestedSampleCount) then
    raise Exception.Create('mdct-edit-preview sampleCount must be even');
  if RequestedSampleCount > Analysis.SampleCount then
    raise Exception.Create('mdct-edit-preview sampleCount exceeds analysis length');

  if JsonHas(AObj, 'frameIndex') then
    AFrameIndex := ClampFrameIndex(Analysis,
      JsonInteger(AObj, 'frameIndex', 0))
  else if JsonHas(AObj, 'timeSec') then
    AFrameIndex := AnalysisFrameIndexFromTimeSec(Analysis,
      JsonFloatValue(AObj, 'timeSec', 0.0))
  else
    AFrameIndex := 0;

  LoadAnalysisWindow(Analysis, AFrameIndex, RequestedSampleCount, ASamples,
    AFrameTimeSec, ASampleStart);
end;

procedure ApplyMdctPreviewEdits(var ACoefficients: TAvtxFloatBuffer;
  AGain: Double; AMuteStart, AMuteCount: Integer); forward;

procedure ExecuteMdctEditPreviewCore(const ASamples: TAvtxFloatBuffer;
  AGain: Double; AMuteStart, AMuteCount: Integer; out ARoute: TTransformRoute;
  out AForwardResult, APreviewResult: TAuxTransformResult;
  out AEditedCoefficients: TAvtxFloatBuffer);
var
  Kernel: TTransformKernel;
  ForwardRequest: TAuxTransformRequest;
  PreviewRequest: TAuxTransformRequest;
begin
  Kernel := EnsureAuxKernel;

  ForwardRequest := DefaultAuxTransformRequest(koMdctForward, ASamples);
  ExecuteAuxTransformRequest(Kernel, ForwardRequest, AForwardResult);
  if AForwardResult.LogicalOutputLength <= 0 then
    raise Exception.Create('mdct-edit-preview failed to produce MDCT coefficients');

  AEditedCoefficients := DenseFloatBufferCopy(AForwardResult.Output,
    AForwardResult.LogicalOutputLength, AForwardResult.OutputStrideBytes);
  ApplyMdctPreviewEdits(AEditedCoefficients, AGain, AMuteStart, AMuteCount);

  PreviewRequest := DefaultAuxTransformRequest(koMdctInverseFull,
    AEditedCoefficients);
  ExecuteAuxTransformRequest(Kernel, PreviewRequest, APreviewResult);
  if APreviewResult.LogicalOutputLength <= 0 then
    raise Exception.Create('mdct-edit-preview failed to reconstruct preview samples');

  ARoute := Kernel.ResolveRoute(koMdctInverseFull);
end;

procedure HandleOpenAnalysis(AObj: TJSONObject);
var
  NewAnalysis: TFftwAnalysis;
  Config: TSpectrumAnalysisConfig;
  SamplesKey: string;
begin
  NewAnalysis := nil;
  try
    Config := DefaultSpectrumAnalysisConfig;
    Config.AnalysisId := JsonString(AObj, 'analysisId', 'probe');
    Config.InputPath := JsonString(AObj, 'input', '');
    Config.WindowSize := JsonInteger(AObj, 'window', Config.WindowSize);
    Config.HopSize := JsonInteger(AObj, 'hop', Config.HopSize);
    if JsonHas(AObj, 'zeroPaddingFactor') then
      Config.ZeroPaddingFactor := JsonInteger(AObj, 'zeroPaddingFactor', Config.ZeroPaddingFactor);
    Config.ChannelIdx := JsonInteger(AObj, 'channel', Config.ChannelIdx);
    if JsonHas(AObj, 'overlap') then
      Config.Overlap := JsonFloatValue(AObj, 'overlap', Config.Overlap);
    if JsonHas(AObj, 'win_func') then
      Config.WindowFunc := ParseAnalysisWindowFunc(JsonString(AObj, 'win_func', ''))
    else if JsonHas(AObj, 'windowFunc') then
      Config.WindowFunc := ParseAnalysisWindowFunc(JsonString(AObj, 'windowFunc', ''));
    if JsonHas(AObj, 'data') then
      Config.DataMode := ParseAnalysisDataMode(JsonString(AObj, 'data', ''));
    if JsonHas(AObj, 'fscale') then
      Config.FrequencyScale := ParseAnalysisFrequencyScale(JsonString(AObj, 'fscale', ''));
    if JsonHas(AObj, 'scale') then
      Config.IntensityScale := ParseAnalysisIntensityScale(JsonString(AObj, 'scale', ''));
    if JsonHas(AObj, 'start') then
      Config.StartFrequencyHz := JsonFloatValue(AObj, 'start', Config.StartFrequencyHz)
    else if JsonHas(AObj, 'startHz') then
      Config.StartFrequencyHz := JsonFloatValue(AObj, 'startHz', Config.StartFrequencyHz);
    if JsonHas(AObj, 'stop') then
      Config.StopFrequencyHz := JsonFloatValue(AObj, 'stop', Config.StopFrequencyHz)
    else if JsonHas(AObj, 'stopHz') then
      Config.StopFrequencyHz := JsonFloatValue(AObj, 'stopHz', Config.StopFrequencyHz);
    if JsonHas(AObj, 'gain') then
      Config.Gain := JsonFloatValue(AObj, 'gain', Config.Gain);
    if JsonHas(AObj, 'frequencyGain') then
      Config.FrequencyGain := JsonFloatValue(AObj, 'frequencyGain', Config.FrequencyGain);
    if JsonHas(AObj, 'drange') then
      Config.DynamicRangeDb := JsonFloatValue(AObj, 'drange', Config.DynamicRangeDb);
    if JsonHas(AObj, 'limit') then
      Config.LimitDb := JsonFloatValue(AObj, 'limit', Config.LimitDb);
    if JsonHas(AObj, 'saturation') then
      Config.Saturation := JsonFloatValue(AObj, 'saturation', Config.Saturation);
    if JsonHas(AObj, 'mode') then
      Config.ChannelMode := ParseAnalysisChannelMode(JsonString(AObj, 'mode', ''));

    { F-0107 (SWR-D12): every analysis of this content and channel shares one decode.
      F-0108 (SRE-D3): a `samplesKey` joins that very copy — a reopen with new params reads the
      samples its predecessor holds now, patched ones included, and never decodes `input`; a copy
      the worker does not hold is an error, not a silent decode of a file of another version. }
    SamplesKey := JsonString(AObj, 'samplesKey', '');
    if SamplesKey <> '' then
    begin
      if not SharedSamplesHeld(SamplesKey) then
        raise Exception.CreateFmt('unknown samplesKey %s', [SamplesKey]);
    end
    else
      SamplesKey := ContentSamplesKey(JsonString(AObj, 'tileContentHash', ''), Config.ChannelIdx);
    { wav-memory-map WMM1.1 (WMM-D1/WMM-D4): `mapInput: true` — the host owns this WAV (a render, a
      chunk): read it through a memory map, not a private copy. Off by default: a user's file is
      read the old way. A file that does not map (not a plain PCM16/float32 WAV) is decoded as
      before; the reply's `mapped` says which way it went. }
    NewAnalysis := TFftwAnalysis.Create(Config, SamplesKey,
      JsonBooleanValue(AObj, 'mapInput', False));
    // Keep previously-opened analyses (concurrent stereo L/R); register this one.
    Current := NewAnalysis;
    NewAnalysis := nil;
    { wave-spectrum-cache WC2.2/WC2.3: wire the persistent coarse-tile disk cache. tileCacheDir +
      tileContentHash come from the caller (empty tileCacheDir disables it); paramsHash is computed
      here from the normalized config so it stays authoritative. }
    Current.TileCacheDir := JsonString(AObj, 'tileCacheDir', '');
    Current.TileContentHash := JsonString(AObj, 'tileContentHash', '');
    Current.TileParamsHash := ComputeAnalysisParamsHash(Current.Config);
    if JsonHas(AObj, 'tileCacheBudgetBytes') then
    begin
      TileResultBudgetBytes := JsonInteger(AObj, 'tileCacheBudgetBytes', TileResultBudgetBytes);
      TileResultCache.SetBudget(TileResultBudgetBytes);
    end;
    RegisterAnalysis(Current, NewTileToken);
    WriteOpenAnalysisResponse(Current);
  finally
    NewAnalysis.Free;
  end;
end;

procedure HandlePointQuery(AObj: TJSONObject);
var
  AnalysisId: string;
  ResultRec: TFftwPointQuery;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'point-query');
  ResultRec := Current.PointQuery(
    JsonFloatValue(AObj, 'timeSec', 0.0),
    JsonFloatValue(AObj, 'frequencyHz', 0.0)
  );
  WritePointQueryResponse(Current.AnalysisId, ResultRec);
end;

procedure HandleAreaQuery(AObj: TJSONObject);
var
  AnalysisId: string;
  ResultRec: TFftwAreaQuery;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'area-query');
  ResultRec := Current.AreaQuery(
    JsonFloatValue(AObj, 'timeStartSec', 0.0),
    JsonFloatValue(AObj, 'timeEndSec', 0.0),
    JsonFloatValue(AObj, 'freqStartHz', 0.0),
    JsonFloatValue(AObj, 'freqEndHz', 0.0)
  );
  WriteAreaQueryResponse(Current.AnalysisId, ResultRec);
end;

procedure HandleAuxTransform(AObj: TJSONObject);
var
  InputData: TAvtxFloatBuffer;
  Kernel: TTransformKernel;
  Request: TAuxTransformRequest;
  ResultData: TAuxTransformResult;
  Route: TTransformRoute;
begin
  InputData := JsonFloatBufferValue(AObj, 'input');
  if Length(InputData) <= 0 then
    raise Exception.Create('aux-transform input must not be empty');

  Request := DefaultAuxTransformRequest(
    ParseAuxOperation(JsonString(AObj, 'operation', '')), InputData);
  if JsonHas(AObj, 'logicalLength') then
    Request.LogicalLength := JsonInteger(AObj, 'logicalLength', Request.LogicalLength);
  if JsonHas(AObj, 'inputStrideBytes') then
    Request.InputStrideBytes := JsonInteger(AObj, 'inputStrideBytes', Request.InputStrideBytes);
  if JsonHas(AObj, 'outputStrideBytes') then
    Request.OutputStrideBytes := JsonInteger(AObj, 'outputStrideBytes', Request.OutputStrideBytes);
  ParseAuxFlags(AObj, Request);

  Kernel := EnsureAuxKernel;
  Route := Kernel.ResolveRoute(Request.Operation);
  ExecuteAuxTransformRequest(Kernel, Request, ResultData);
  if ResultData.LogicalOutputLength <= 0 then
    raise Exception.CreateFmt('aux-transform %s produced no output; check input length and flags',
      [KernelOperationName(Request.Operation)]);
  WriteAuxTransformResponse(Route, ResultData);
end;

procedure ApplyMdctPreviewEdits(var ACoefficients: TAvtxFloatBuffer;
  AGain: Double; AMuteStart, AMuteCount: Integer);
var
  Index: Integer;
  MuteStop: Integer;
begin
  for Index := 0 to High(ACoefficients) do
    ACoefficients[Index] := ACoefficients[Index] * AGain;

  if AMuteCount <= 0 then
    Exit;

  MuteStop := Min(Length(ACoefficients), AMuteStart + AMuteCount);
  for Index := Max(0, AMuteStart) to MuteStop - 1 do
    ACoefficients[Index] := 0.0;
end;

procedure HandleMdctEditPreview(AObj: TJSONObject);
var
  Samples: TAvtxFloatBuffer;
  EditedCoefficients: TAvtxFloatBuffer;
  ForwardResult: TAuxTransformResult;
  PreviewResult: TAuxTransformResult;
  Route: TTransformRoute;
  GainValue: Double;
  MuteStart: Integer;
  MuteCount: Integer;
  SourceMode: string;
  AnalysisId: string;
  FrameIndex: Integer;
  FrameTimeSec: Double;
  SampleStart: Int64;
begin
  ResolveMdctPreviewSource(AObj, Samples, SourceMode, AnalysisId,
    FrameIndex, FrameTimeSec, SampleStart);
  if Length(Samples) <= 0 then
    raise Exception.Create('mdct-edit-preview samples must not be empty');
  if Odd(Length(Samples)) then
    raise Exception.Create('mdct-edit-preview requires an even number of samples');

  GainValue := JsonFloatValue(AObj, 'gain', 1.0);
  MuteStart := JsonInteger(AObj, 'muteStart', 0);
  MuteCount := JsonInteger(AObj, 'muteCount', 0);
  if MuteStart < 0 then
    raise Exception.Create('mdct-edit-preview muteStart must be >= 0');
  if MuteCount < 0 then
    raise Exception.Create('mdct-edit-preview muteCount must be >= 0');

  ExecuteMdctEditPreviewCore(Samples, GainValue, MuteStart, MuteCount,
    Route, ForwardResult, PreviewResult, EditedCoefficients);
  WriteMdctEditPreviewResponse(Route, ForwardResult, PreviewResult,
    EditedCoefficients, GainValue, MuteStart, MuteCount, Length(Samples),
    SourceMode, AnalysisId, FrameIndex, FrameTimeSec, SampleStart);
end;

procedure HandleMdctEditPreviewRange(AObj: TJSONObject);
var
  Analysis: TFftwAnalysis;
  AnalysisId: string;
  FrameStart: Integer;
  FrameEnd: Integer;
  FrameStep: Integer;
  FrameIndex: Integer;
  RequestedSampleCount: Integer;
  GainValue: Double;
  MuteStart: Integer;
  MuteCount: Integer;
  Route: TTransformRoute;
  Samples: TAvtxFloatBuffer;
  ItemIndex: Integer;
  ItemCount: Integer;
  Items: array of TMdctPreviewItem;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'mdct-edit-preview-range');
  Analysis := Current;

  RequestedSampleCount := JsonInteger(AObj, 'sampleCount', Analysis.WindowSize);
  if RequestedSampleCount <= 0 then
    raise Exception.Create('mdct-edit-preview-range sampleCount must be > 0');
  if Odd(RequestedSampleCount) then
    raise Exception.Create('mdct-edit-preview-range sampleCount must be even');
  if RequestedSampleCount > Analysis.SampleCount then
    raise Exception.Create('mdct-edit-preview-range sampleCount exceeds analysis length');

  if JsonHas(AObj, 'frameStart') then
    FrameStart := ClampFrameIndex(Analysis, JsonInteger(AObj, 'frameStart', 0))
  else if JsonHas(AObj, 'timeStartSec') then
    FrameStart := AnalysisFrameIndexFromTimeSec(Analysis,
      JsonFloatValue(AObj, 'timeStartSec', 0.0))
  else
    FrameStart := 0;

  if JsonHas(AObj, 'frameEnd') then
    FrameEnd := ClampFrameIndex(Analysis, JsonInteger(AObj, 'frameEnd', FrameStart))
  else if JsonHas(AObj, 'timeEndSec') then
    FrameEnd := AnalysisFrameIndexFromTimeSec(Analysis,
      JsonFloatValue(AObj, 'timeEndSec', Analysis.FrameTime(FrameStart)))
  else
    FrameEnd := FrameStart;

  if FrameEnd < FrameStart then
    raise Exception.Create('mdct-edit-preview-range frameEnd must be >= frameStart');

  FrameStep := JsonInteger(AObj, 'frameStep', 1);
  if FrameStep <= 0 then
    raise Exception.Create('mdct-edit-preview-range frameStep must be > 0');

  GainValue := JsonFloatValue(AObj, 'gain', 1.0);
  MuteStart := JsonInteger(AObj, 'muteStart', 0);
  MuteCount := JsonInteger(AObj, 'muteCount', 0);
  if MuteStart < 0 then
    raise Exception.Create('mdct-edit-preview-range muteStart must be >= 0');
  if MuteCount < 0 then
    raise Exception.Create('mdct-edit-preview-range muteCount must be >= 0');

  ItemCount := ((FrameEnd - FrameStart) div FrameStep) + 1;
  if ItemCount > 32 then
    raise Exception.Create('mdct-edit-preview-range selects too many frames; narrow the range or increase frameStep');

  SetLength(Items, ItemCount);
  ItemIndex := 0;
  FrameIndex := FrameStart;
  while FrameIndex <= FrameEnd do
  begin
    Items[ItemIndex].FrameIndex := FrameIndex;
    Items[ItemIndex].SourceLength := RequestedSampleCount;
    LoadAnalysisWindow(Analysis, FrameIndex, RequestedSampleCount, Samples,
      Items[ItemIndex].FrameTimeSec, Items[ItemIndex].SampleStart);
    ExecuteMdctEditPreviewCore(Samples, GainValue, MuteStart, MuteCount,
      Route, Items[ItemIndex].ForwardResult, Items[ItemIndex].PreviewResult,
      Items[ItemIndex].EditedCoefficients);
    Items[ItemIndex].PeakAbs := BufferPeakAbs(Items[ItemIndex].PreviewResult.Output,
      Items[ItemIndex].PreviewResult.LogicalOutputLength,
      Items[ItemIndex].PreviewResult.OutputStrideBytes);
    Items[ItemIndex].Rms := BufferRms(Items[ItemIndex].PreviewResult.Output,
      Items[ItemIndex].PreviewResult.LogicalOutputLength,
      Items[ItemIndex].PreviewResult.OutputStrideBytes);

    Inc(ItemIndex);
    Inc(FrameIndex, FrameStep);
  end;

  WriteMdctEditPreviewRangeResponse(Route, Analysis.AnalysisId, FrameStart,
    FrameEnd, FrameStep, RequestedSampleCount, GainValue, MuteStart,
    MuteCount, Items);
end;

procedure HandleGetTile(AObj: TJSONObject);
var
  AnalysisId: string;
  FrameStart: Integer;
  FrameCount: Integer;
  BinStart: Integer;
  BinCount: Integer;
  DisplayBinCount: Integer;
  UseConfiguredRange: Boolean;
  Zoom: Integer;
  TimeStartSec: Double;
  TimeEndSec: Double;
  FrameEnd: Integer;
  WindowOverride: Integer;
  Target: TFftwAnalysis;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'get-tile');
  { SF17.4 (variant C): an optional per-tile windowOverride routes this tile to a lazy
    sibling analysis with that window (only the visible columns are computed -- no
    whole-track reconfigure). ResolveTileAnalysis returns Current unchanged when it does
    not apply. }
  WindowOverride := JsonInteger(AObj, 'windowOverride', 0);
  Target := ResolveTileAnalysis(Current, WindowOverride);
  { Additive time-range addressing: (timeStartSec, timeEndSec) -> full-res frames
    via the analysis frame times. Falls back to (frameStart, frameCount). }
  if JsonHas(AObj, 'timeStartSec') or JsonHas(AObj, 'timeEndSec') then
  begin
    TimeStartSec := JsonFloatValue(AObj, 'timeStartSec', 0.0);
    TimeEndSec := JsonFloatValue(AObj, 'timeEndSec', Target.DurationSec);
    FrameStart := Target.FrameIndexAtTime(TimeStartSec);
    FrameEnd := Target.FrameIndexAtTime(TimeEndSec);
    if FrameEnd < FrameStart then
    begin
      FrameCount := FrameStart;
      FrameStart := FrameEnd;
      FrameEnd := FrameCount;
    end;
    FrameCount := FrameEnd - FrameStart + 1;
  end
  else
  begin
    FrameStart := JsonInteger(AObj, 'frameStart', 0);
    FrameCount := JsonInteger(AObj, 'frameCount', 1);
  end;
  Zoom := JsonInteger(AObj, 'zoom', 0);
  UseConfiguredRange := not JsonHas(AObj, 'binStart') and not JsonHas(AObj, 'binCount');
  if JsonHas(AObj, 'binStart') then
    BinStart := JsonInteger(AObj, 'binStart', 0)
  else
    BinStart := -1;
  if JsonHas(AObj, 'binCount') then
    BinCount := JsonInteger(AObj, 'binCount', Target.SpectrumSize)
  else
    BinCount := 0;
  if JsonHas(AObj, 'viewBinCount') then
    DisplayBinCount := JsonInteger(AObj, 'viewBinCount', 0)
  else
    DisplayBinCount := 0;
  Target.GetTileBounds(FrameStart, FrameCount, BinStart, BinCount);
  if DisplayBinCount <= 0 then
    DisplayBinCount := BinCount;
  WriteTileResponse(Target, TileTokenOf(Target), FrameStart, FrameCount, BinStart, BinCount, DisplayBinCount,
    UseConfiguredRange, Zoom);
end;

{ SF24.1: waveform peaks — min/max envelope + RMS per bucket over a time range, from the
  raw decoded channel samples. Emitted as a base64 little-endian Float32 blob, interleaved
  [min, max, rms] per bucket (3*buckets floats). Drives the backend-computed waveform. }
procedure HandleGetPeaks(AObj: TJSONObject);
var
  AnalysisId: string;
  TimeStartSec, TimeEndSec: Double;
  Buckets, b: Integer;
  StartSample, EndSample: Int64;
  PeakMin, PeakMax, PeakRms: TFftwSingleArray;
  OutVals: array of Single;
  RawBytes: AnsiString;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'get-peaks');
  TimeStartSec := JsonFloatValue(AObj, 'timeStartSec', 0.0);
  TimeEndSec := JsonFloatValue(AObj, 'timeEndSec', Current.DurationSec);
  Buckets := JsonInteger(AObj, 'buckets', 0);
  if Buckets < 1 then Buckets := 1;
  if Buckets > 100000 then Buckets := 100000;

  StartSample := Round(TimeStartSec * Current.SampleRate);
  EndSample := Round(TimeEndSec * Current.SampleRate);
  Current.ComputePeaks(StartSample, EndSample, Buckets, PeakMin, PeakMax, PeakRms);

  Write('{"ok":true,"cmd":"get-peaks"');
  Write(',"buckets":', Length(PeakMin));
  Write(',"sampleRate":', Current.SampleRate);
  Write(',"durationSec":', JsonFloat(Current.DurationSec));
  SetLength(OutVals, Length(PeakMin) * 3);
  for b := 0 to Length(PeakMin) - 1 do
  begin
    OutVals[b * 3]     := PeakMin[b];
    OutVals[b * 3 + 1] := PeakMax[b];
    OutVals[b * 3 + 2] := PeakRms[b];
  end;
  RawBytes := '';
  if Length(OutVals) > 0 then
    SetString(RawBytes, PAnsiChar(@OutVals[0]), Length(OutVals) * SizeOf(Single));
  Write(',"peaksB64":"', EncodeStringBase64(RawBytes), '"}');
  WriteLn;
end;

{ W1: export the current analysis as a binary float32 matrix + JSON manifest via the
  shared SpectrumCoreMatrixWriter -- the same blob the one-shot CLI writes with
  --format binary --scale linear (combined -> single channel), so the worker and
  one-shot exports are byte-identical (sha256 match). }
procedure HandleExportMatrix(AObj: TJSONObject);
var
  AnalysisId, OutBase, ValueSem, Sha: string;
  BinStart, BinCount, FrameIdx, BinIdx: Integer;
  RangeStartHz, RangeStopHz: Double;
  BinFreqs: array of Double;
  FrameTimes: array of Double;
  MatBuf: array of Single;
  Cfg: TSpectrumAnalysisConfig;
  ByteLen: Int64;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'export-matrix');
  OutBase := JsonString(AObj, 'out', '');
  if OutBase = '' then
    raise Exception.Create('export-matrix requires "out" (output base path)');
  Cfg := Current.Config;

  { Resolve the display frequency map exactly like the one-shot binary path. }
  BinStart := 0;
  BinCount := Current.SpectrumSize;
  ApplyConfiguredFrequencyBounds(Cfg, Current.SampleRate, Current.SpectrumSize,
    Current.FftLength, BinStart, BinCount);
  RangeStartHz := EffectiveStartFrequencyHz(Cfg);
  RangeStopHz := EffectiveStopFrequencyHz(Cfg, Current.SampleRate);
  SetLength(BinFreqs, BinCount);
  for BinIdx := 0 to BinCount - 1 do
    BinFreqs[BinIdx] := ProjectedFrequencyHz(Cfg, RangeStartHz, RangeStopHz, BinIdx, BinCount);

  SetLength(FrameTimes, Current.FrameCount);
  for FrameIdx := 0 to Current.FrameCount - 1 do
    FrameTimes[FrameIdx] := Current.FrameTime(FrameIdx);

  { Linear magnitude (phase modes carry radians) -- matches one-shot --scale linear.
    Opt C: export needs every frame -> materialize the full range on demand. }
  Current.EnsureRange(0, Current.FrameCount);
  SetLength(MatBuf, Int64(Current.FrameCount) * BinCount);
  for FrameIdx := 0 to Current.FrameCount - 1 do
    for BinIdx := 0 to BinCount - 1 do
      MatBuf[Int64(FrameIdx) * BinCount + BinIdx] :=
        Current.InterpolatedDataValueAtFrequency(FrameIdx, BinFreqs[BinIdx]);
  Current.ClearRange;

  if Cfg.DataMode = admPhase then
    ValueSem := 'phase-radians'
  else if Cfg.DataMode = admUnwrappedPhase then
    ValueSem := 'unwrapped-phase-radians'
  else
    ValueSem := 'linear';

  WriteSpectrumMatrix(OutBase, 1, Current.FrameCount, BinCount, @MatBuf[0],
    Cfg, Current.SampleRate, BinFreqs, FrameTimes, ValueSem, Current.InputPath);

  ByteLen := Int64(Length(MatBuf)) * SizeOf(Single);
  if ByteLen > 0 then
    Sha := Sha256Hex(MatBuf[0], ByteLen)
  else
    Sha := '';

  Write('{"ok":true,"cmd":"export-matrix"');
  Write(',"analysisId":"', EscapeJson(Current.AnalysisId), '"');
  Write(',"blob":"', EscapeJson(OutBase + '.bin'), '"');
  Write(',"manifest":"', EscapeJson(OutBase + '.json'), '"');
  Write(',"channels":1');
  Write(',"frames":', Current.FrameCount);
  Write(',"bins":', BinCount);
  Write(',"valueSemantics":"', EscapeJson(ValueSem), '"');
  Write(',"sha256":"', Sha, '"');
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure HandleCloseAnalysis(AObj: TJSONObject);
var
  AnalysisId: string;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  if (AnalysisId = '') and Assigned(Current) then
    AnalysisId := Current.AnalysisId;
  if FindAnalysisSlot(AnalysisId) >= 0 then
    UnregisterAnalysis(AnalysisId);
  WriteCloseResponse(AnalysisId);
end;

{ incremental-resynth IR8.1: overwrite a stretch of an OPEN analysis's decoded samples from a
  separately rendered file, instead of re-decoding the whole source.

  This is the worker half of "the graph goes ahead of the WAV": after an edit the host renders only
  the changed range (Gnaural --range, byte-identical to that slice of a full render, so the seams
  carry no phase discontinuity) and patches it in here. The analysisId, and therefore every tile the
  client already holds, survives.

  The SF17.4 override siblings analyse the same samples with a different window, so they are
  patched too — otherwise sharp (high-zoom) tiles would keep showing the pre-edit audio. Since
  F-0107 they share the base's copy: the base's patch moves the samples to the new version's copy
  and the sibling's patch joins it there (case 2 of PatchSamples). }
procedure HandlePatchAnalysis(AObj: TJSONObject);
var
  AnalysisId: string;
  PatchPath: string;
  ContentHash: string;
  StartSample: Int64;
  Written: Int64;
  Patched: Integer;
  I: Integer;
  Base: TFftwAnalysis;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'patch-analysis');
  Base := Current;
  AnalysisId := Base.AnalysisId;

  PatchPath := JsonString(AObj, 'input', '');
  if PatchPath = '' then
    raise Exception.Create('patch-analysis: input is required');
  if not FileExists(PatchPath) then
    raise Exception.CreateFmt('patch-analysis: input not found: %s', [PatchPath]);

  { Accept the offset in samples or in seconds; the host thinks in the frame grid it snapped the
    render window to, so samples are the primary form. }
  if JsonValue(AObj, 'startSample') <> nil then
    StartSample := Round(JsonFloatValue(AObj, 'startSample', 0))
  else
    StartSample := Round(JsonFloatValue(AObj, 'startSec', 0) * Base.SampleRate);

  { The in-memory tiles of the old samples are retired by new tokens — of this analysis and of its
    siblings only (SCA-D10). Before the write: if it fails halfway, no stale tile is left either. }
  Analyses[FindAnalysisSlot(AnalysisId)].Token := NewTileToken;
  for I := 0 to High(Siblings) do
    if Siblings[I].BaseId = AnalysisId then
      Siblings[I].Token := NewTileToken;

  { F-0107 (SWR-D13): the samples are shared — the write goes to the copy of the NEW version, and
    every analysis still on the old one keeps its samples. }
  ContentHash := JsonString(AObj, 'tileContentHash', '');
  Written := Base.PatchSamples(PatchPath, StartSample,
    PatchSamplesKey(ContentHash, Base.ChannelIdx));
  Patched := 1;
  for I := 0 to High(Siblings) do
    if Siblings[I].BaseId = AnalysisId then
    begin
      Siblings[I].AnalysisObj.PatchSamples(PatchPath, StartSample,
        PatchSamplesKey(ContentHash, Siblings[I].AnalysisObj.ChannelIdx));
      Inc(Patched);
    end;

  { The persistent coarse-tile cache is keyed by content hash, so handing over the NEW hash retires
    every stale entry at once — no scan, no deletion. }
  if ContentHash <> '' then
  begin
    Base.TileContentHash := ContentHash;
    for I := 0 to High(Siblings) do
      if Siblings[I].BaseId = AnalysisId then
        Siblings[I].AnalysisObj.TileContentHash := ContentHash;
  end;

  Write('{"ok":true,"cmd":"patch-analysis"');
  Write(',"analysisId":"', EscapeJson(AnalysisId), '"');
  Write(',"startSample":', StartSample);
  Write(',"sampleCount":', Written);
  Write(',"analysesPatched":', Patched);
  Write(',"samplesKey":"', EscapeJson(Base.SamplesKey), '"');
  Write(',"decodedBytes":', DecodedSamplesBytes);
  { WMM1.1 (WMM-D7): whether the base still reads the mapped file, and the mapped data now. }
  Write(',"mapped":', LowerCase(BoolToStr(Base.IsMapped, True)));
  Write(',"mappedBytes":', MappedSamplesBytes);
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure HandlePing;
begin
  WriteLn('{"ok":true,"cmd":"ping"}');
  Flush(Output);
end;

procedure HandleQuit(var ADone: Boolean);
begin
  FreeAllAnalyses;
  ResetAuxKernelState;
  ResetTileCacheState;
  WriteLn('{"ok":true,"cmd":"quit"}');
  Flush(Output);
  ADone := True;
end;

const
  { F-0183: the JSON parser recurses into every level, and on this stack it dies between 20000 and
    50000 of them (measured 2026-12-28) — with the process, not with an exception. No command nests
    deeper than two levels. }
  MAX_JSON_DEPTH = 64;

{ Refuses a line nested deeper than MAX_JSON_DEPTH before the parser sees it. Brackets inside strings
  do not count; fpjson takes strings in either kind of quotes. }
procedure CheckJsonDepth(const ALine: string);
var
  Index: Integer;
  Depth: Integer;
  Quote: Char;
begin
  Depth := 0;
  Quote := #0;
  Index := 1;
  while Index <= Length(ALine) do
  begin
    if Quote <> #0 then
    begin
      if ALine[Index] = '\' then
        Inc(Index)
      else if ALine[Index] = Quote then
        Quote := #0;
    end
    else
      case ALine[Index] of
        '"', '''':
          Quote := ALine[Index];
        '[', '{':
          begin
            Inc(Depth);
            if Depth > MAX_JSON_DEPTH then
              raise Exception.CreateFmt('JSON is nested deeper than %d levels', [MAX_JSON_DEPTH]);
          end;
        ']', '}':
          Dec(Depth);
      end;
    Inc(Index);
  end;
end;

procedure ProcessLine(const ALine: string; var ADone: Boolean);
var
  Data: TJSONData;
  Obj: TJSONObject;
  Cmd: string;
begin
  Data := nil;
  Cmd := '';
  try
    CheckJsonDepth(ALine);
    Data := GetJSON(ALine);
    if (Data = nil) or (Data.JSONType <> jtObject) then
      raise Exception.Create('expected JSON object command');
    Obj := TJSONObject(Data);
    Cmd := LowerCase(JsonString(Obj, 'cmd', ''));
    if Cmd = '' then
      raise Exception.Create('cmd is required');

    if Cmd = 'open-analysis' then
      HandleOpenAnalysis(Obj)
    else if Cmd = 'point-query' then
      HandlePointQuery(Obj)
    else if Cmd = 'area-query' then
      HandleAreaQuery(Obj)
    else if Cmd = 'aux-transform' then
      HandleAuxTransform(Obj)
    else if Cmd = 'mdct-edit-preview' then
      HandleMdctEditPreview(Obj)
    else if Cmd = 'mdct-edit-preview-range' then
      HandleMdctEditPreviewRange(Obj)
    else if Cmd = 'get-peaks' then
      HandleGetPeaks(Obj)
    else if Cmd = 'get-tile' then
      HandleGetTile(Obj)
    else if Cmd = 'export-matrix' then
      HandleExportMatrix(Obj)
    else if Cmd = 'patch-analysis' then
      HandlePatchAnalysis(Obj)
    else if Cmd = 'close-analysis' then
      HandleCloseAnalysis(Obj)
    else if Cmd = 'ping' then
      HandlePing
    else if Cmd = 'quit' then
      HandleQuit(ADone)
    else
      raise Exception.CreateFmt('unknown cmd: %s', [Cmd]);
  except
    on E: Exception do
      WriteError(Cmd, E.Message);
  end;
  Data.Free;
end;

var
  Line: string;
  Done: Boolean;
begin
  { F-0164 (SCA-D4): the host speaks UTF-8, paths included, and every string here is UTF-8 — the same
    pair as Gnaural.pas (F-0062). Without it the RTL reads the bytes of a path in the machine's ANSI
    code page: a WAV with a Cyrillic name was "File not found", and the tile cache folder was created
    under a garbled name. The second call covers the names the RTL returns (ExpandFileName — the key
    of a mapped WAV). The text files are pinned too, so no reply is converted on its way out. }
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
  SetTextCodePage(Input, CP_UTF8);
  SetTextCodePage(Output, CP_UTF8);
  SetTextCodePage(ErrOutput, CP_UTF8);
  JsonFs := DefaultFormatSettings;
  JsonFs.DecimalSeparator := '.';
  ResetAuxKernelState;
  ResetTileCacheState;
  Done := False;
  while not EOF(Input) do
  begin
    ReadLn(Line);
    if Line = '' then
      Continue;
    ProcessLine(Line, Done);
    if Done then
      Break;
  end;
  FreeAllAnalyses;
  ResetAuxKernelState;
  ResetTileCacheState;
end.