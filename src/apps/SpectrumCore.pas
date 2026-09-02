program SpectrumCore;
{
  SpectrumCore — offline spectrogram CLI

  Usage:
    SpectrumCore.exe --input audio.wav [options]

  See cli/spec/cli-contract.md for full option reference.

  Computation routes through the shared FFTW analysis core (SpectrumCoreFftwAnalysis),
  the same store the JSON worker uses (S1.2 — one compute kernel). The argv surface and
  the JSON-lines header/frame/footer shape are unchanged for back-compat.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  SysUtils, Math,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreWavReader,
  SpectrumCoreFftwAnalysis,
  SpectrumCoreMatrixWriter,
  SpectrumCoreRaster;

{ ---- Argument parsing ---- }

type
  TCliScaleMode = (csmDb, csmLinear, csmScaled);

  TCliArgs = record
    InputPath: string;
    WindowSize: Integer;
    HopSize:    Integer;
    ZeroPad:    Integer;
    ChannelIdx: Integer;
    WinFunc:    TAnalysisWindowFunc;
    DataMode:   TAnalysisDataMode;
    FreqScale:  TAnalysisFrequencyScale;
    FScaleName: string;
    ChannelMode: TAnalysisChannelMode;
    ModeName:   string;
    DbFloor:    Single;
    DbCeil:     Single;
    Gain:       Single;
    StartHz:    Single;
    StopHz:     Single;
    Saturation: Single;
    ScaleMode:  TCliScaleMode;           { db (normalized) | linear (raw) | scaled (family) }
    Scale:      TAnalysisIntensityScale; { used when ScaleMode = csmScaled }
    ScaleName:  string;                  { token echoed in the header }
    FormatBinary: Boolean;               { false = jsonl (stdout); true = binary matrix }
    OutBase:    string;                  { output base path for --format binary / --emit-raster }
    EmitRaster: Boolean;                 { also write <out>.bmp (parity-only palette stage) }
    Palette:    TPaletteKind;
    PaletteName: string;
  end;

const
  DEFAULT_WINDOW = 2048;
  DEFAULT_DB_FLOOR = -120.0;
  DEFAULT_DB_CEIL  =    0.0;

procedure PrintUsage;
begin
  WriteLn('Usage: SpectrumCore.exe --input <file.wav> [options]');
  WriteLn('');
  WriteLn('Options:');
  WriteLn('  --window  <n>       FFT window size (power of 2; default: 2048)');
  WriteLn('  --zero-padding <n>  Zero-padding factor; FFT length = window*n (default: 1)');
  WriteLn('  --hop     <n>       Hop size in samples (default: window/4)');
  WriteLn('  --channel <n>       Channel index, 0-based (default: 0)');
  WriteLn('  --win_func <w>     Window function: hann, hamming, blackman, rect, bartlett,');
  WriteLn('                      welch, flattop, bharris, bnuttall, bhann, sine, nuttall,');
  WriteLn('                      lanczos, gauss, tukey, dolph, cauchy, parzen, poisson,');
  WriteLn('                      bohman, kaiser, gauss25, gauss35, gauss45  (default: hann)');
  WriteLn('  --data    <d>       Data: magnitude | phase | uphase | reassign | pitch  (default: magnitude)');
  WriteLn('  --fscale  <f>       Frequency axis: lin | log | mel | bark | erb | period  (default: lin)');
  WriteLn('  --mode    <m>       Channel mode: combined (one plane from --channel) | separate (all channels)  (default: combined)');
  WriteLn('  --scale   <s>       Magnitude scale: db | linear | lin | sqrt | cbrt | log | 4thrt | 5thrt  (default: db)');
  WriteLn('  --db-floor <f>      dB floor for normalization (default: -120)');
  WriteLn('  --db-ceil  <f>      dB ceiling for normalization (default: 0)');
  WriteLn('  --gain    <f>       Linear magnitude gain before dB/scale (default: 1.0)');
  WriteLn('  --start   <hz>      Low frequency bound in Hz (default: 0 = DC)');
  WriteLn('  --stop    <hz>      High frequency bound in Hz (default: 0 = Nyquist)');
  WriteLn('  --saturation <f>   Color saturation for the optional palette stage (default: 1.0)');
  WriteLn('  --format  <fmt>     Output format: jsonl (stdout) | binary  (default: jsonl)');
  WriteLn('  --out     <base>    Output base path for --format binary / --emit-raster');
  WriteLn('  --emit-raster       Also write <base>.bmp (parity-only palette stage; needs --out)');
  WriteLn('  --palette <p>       Raster palette: intensity | rainbow  (default: intensity)');
  WriteLn('');
  WriteLn('Output (stdout, JSON-lines):');
  WriteLn('  Line 1: {"type":"header",...}');
  WriteLn('  Lines:  {"type":"frame","frameIndex":N,"timeS":T,"bins":[...]}');
  WriteLn('  Last:   {"type":"footer","frameCount":N,"durationS":T}');
end;

function ParseArgs(out AArgs: TCliArgs): Integer;
var
  i:    Integer;
  s:    string;
  Code: Integer;
  IntV: Integer;
  FltV: Single;
begin
  Result := 0;
  FillChar(AArgs, SizeOf(AArgs), 0);
  AArgs.WindowSize := DEFAULT_WINDOW;
  AArgs.HopSize    := -1;   { -1 = use window/4 }
  AArgs.ZeroPad    := 1;
  AArgs.ChannelIdx := 0;
  AArgs.WinFunc    := awfHann;
  AArgs.DataMode   := admMagnitude;
  AArgs.FreqScale  := afsLinear;
  AArgs.FScaleName := 'lin';
  AArgs.ChannelMode := acmCombined;
  AArgs.ModeName   := 'combined';
  AArgs.DbFloor    := DEFAULT_DB_FLOOR;
  AArgs.DbCeil     := DEFAULT_DB_CEIL;
  AArgs.Gain       := 1.0;
  AArgs.StartHz    := 0.0;
  AArgs.StopHz     := 0.0;
  AArgs.Saturation := 1.0;
  AArgs.ScaleMode  := csmDb;
  AArgs.Scale      := aisLog;
  AArgs.ScaleName  := 'db';
  AArgs.FormatBinary := False;
  AArgs.OutBase    := '';
  AArgs.EmitRaster := False;
  AArgs.Palette    := palIntensity;
  AArgs.PaletteName := 'intensity';

  i := 1;
  while i <= ParamCount do
  begin
    s := ParamStr(i);
    if (s = '--help') or (s = '-h') then
    begin
      PrintUsage;
      Halt(0);
    end
    else if s = '--input' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --input requires a value'); Result := 1; Exit; end;
      AArgs.InputPath := ParamStr(i);
    end
    else if s = '--window' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --window requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), IntV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --window must be an integer'); Result := 1; Exit; end;
      AArgs.WindowSize := IntV;
    end
    else if s = '--zero-padding' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --zero-padding requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), IntV, Code);
      if (Code <> 0) or (IntV < 1) then begin WriteLn(StdErr, 'ERROR: --zero-padding must be an integer >= 1'); Result := 1; Exit; end;
      AArgs.ZeroPad := IntV;
    end
    else if s = '--hop' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --hop requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), IntV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --hop must be an integer'); Result := 1; Exit; end;
      AArgs.HopSize := IntV;
    end
    else if s = '--channel' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --channel requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), IntV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --channel must be an integer'); Result := 1; Exit; end;
      AArgs.ChannelIdx := IntV;
    end
    else if s = '--win_func' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --win_func requires a value'); Result := 1; Exit; end;
      try
        AArgs.WinFunc := ParseAnalysisWindowFunc(ParamStr(i));
      except
        on E: Exception do begin WriteLn(StdErr, 'ERROR: ', E.Message); Result := 1; Exit; end;
      end;
    end
    else if s = '--data' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --data requires a value'); Result := 1; Exit; end;
      try
        AArgs.DataMode := ParseAnalysisDataMode(ParamStr(i));
      except
        on E: Exception do begin WriteLn(StdErr, 'ERROR: ', E.Message); Result := 1; Exit; end;
      end;
    end
    else if s = '--fscale' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --fscale requires a value'); Result := 1; Exit; end;
      try
        AArgs.FreqScale := ParseAnalysisFrequencyScale(ParamStr(i));
        AArgs.FScaleName := AnalysisFrequencyScaleName(AArgs.FreqScale);
      except
        on E: Exception do begin WriteLn(StdErr, 'ERROR: ', E.Message); Result := 1; Exit; end;
      end;
    end
    else if s = '--mode' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --mode requires a value'); Result := 1; Exit; end;
      try
        AArgs.ChannelMode := ParseAnalysisChannelMode(ParamStr(i));
        AArgs.ModeName := AnalysisChannelModeName(AArgs.ChannelMode);
      except
        on E: Exception do begin WriteLn(StdErr, 'ERROR: ', E.Message); Result := 1; Exit; end;
      end;
    end
    else if s = '--scale' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --scale requires a value'); Result := 1; Exit; end;
      s := LowerCase(ParamStr(i));
      if s = 'db' then
      begin AArgs.ScaleMode := csmDb; AArgs.Scale := aisLog; AArgs.ScaleName := 'db'; end
      else if s = 'linear' then
      begin AArgs.ScaleMode := csmLinear; AArgs.ScaleName := 'linear'; end
      else
      begin
        try
          AArgs.Scale := ParseAnalysisIntensityScale(s);
        except
          on E: Exception do
          begin
            WriteLn(StdErr, 'ERROR: --scale must be one of: db, linear, lin, sqrt, cbrt, log, 4thrt, 5thrt');
            Result := 1; Exit;
          end;
        end;
        AArgs.ScaleMode := csmScaled;
        AArgs.ScaleName := AnalysisIntensityScaleName(AArgs.Scale);
      end;
    end
    else if s = '--db-floor' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --db-floor requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --db-floor must be a number'); Result := 1; Exit; end;
      AArgs.DbFloor := FltV;
    end
    else if s = '--db-ceil' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --db-ceil requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --db-ceil must be a number'); Result := 1; Exit; end;
      AArgs.DbCeil := FltV;
    end
    else if s = '--gain' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --gain requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --gain must be a number'); Result := 1; Exit; end;
      AArgs.Gain := FltV;
    end
    else if s = '--start' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --start requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --start must be a number'); Result := 1; Exit; end;
      AArgs.StartHz := FltV;
    end
    else if s = '--stop' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --stop requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --stop must be a number'); Result := 1; Exit; end;
      AArgs.StopHz := FltV;
    end
    else if s = '--saturation' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --saturation requires a value'); Result := 1; Exit; end;
      Val(ParamStr(i), FltV, Code);
      if Code <> 0 then begin WriteLn(StdErr, 'ERROR: --saturation must be a number'); Result := 1; Exit; end;
      AArgs.Saturation := FltV;
    end
    else if s = '--format' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --format requires a value'); Result := 1; Exit; end;
      s := LowerCase(ParamStr(i));
      if s = 'jsonl' then
        AArgs.FormatBinary := False
      else if s = 'binary' then
        AArgs.FormatBinary := True
      else
      begin
        WriteLn(StdErr, 'ERROR: --format must be jsonl or binary');
        Result := 1; Exit;
      end;
    end
    else if s = '--out' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --out requires a value'); Result := 1; Exit; end;
      AArgs.OutBase := ParamStr(i);
    end
    else if s = '--emit-raster' then
      AArgs.EmitRaster := True
    else if s = '--palette' then
    begin
      Inc(i);
      if i > ParamCount then begin WriteLn(StdErr, 'ERROR: --palette requires a value'); Result := 1; Exit; end;
      try
        AArgs.Palette := ParsePaletteKind(ParamStr(i));
        AArgs.PaletteName := PaletteKindName(AArgs.Palette);
      except
        on E: Exception do begin WriteLn(StdErr, 'ERROR: ', E.Message); Result := 1; Exit; end;
      end;
    end
    else
    begin
      WriteLn(StdErr, 'ERROR: unknown option: ', s);
      Result := 1;
      Exit;
    end;
    Inc(i);
  end;

  if AArgs.InputPath = '' then
  begin
    WriteLn(StdErr, 'ERROR: --input is required');
    PrintUsage;
    Result := 1;
  end;
end;

{ ---- JSON-lines output ---- }

procedure WriteJsonFloat(const V: Single); forward;

procedure WriteJsonFloatArray(AData: PSingle; ACount: Integer);
var
  i: Integer;
begin
  Write('[');
  for i := 0 to ACount - 1 do
  begin
    if i > 0 then Write(',');
    WriteJsonFloat(AData[i]);
  end;
  Write(']');
end;

procedure WriteJsonFloat(const V: Single);
var
  S: string;
begin
  if IsNan(V) or IsInfinite(V) then
    Write('0')
  else
  begin
    Str(V:0:6, S);
    Write(S);
  end;
end;

procedure WriteJsonDouble(const V: Double);
var
  S: string;
begin
  if IsNan(V) or IsInfinite(V) then
    Write('0')
  else
  begin
    Str(V:0:6, S);
    Write(S);
  end;
end;

procedure WriteJsonDoubleArray(const AData: array of Double; ACount: Integer);
var
  i: Integer;
begin
  Write('[');
  for i := 0 to ACount - 1 do
  begin
    if i > 0 then Write(',');
    WriteJsonDouble(AData[i]);
  end;
  Write(']');
end;

procedure WriteHeader(ASampleRate: LongWord; AChannels: Integer;
  const AArgs: TCliArgs; ABinCount: Integer; const ABinFreqs: array of Double);
begin
  Write('{"type":"header"');
  Write(',"sampleRate":',  ASampleRate);
  Write(',"windowSize":',  AArgs.WindowSize);
  Write(',"hopSize":',     AArgs.HopSize);
  Write(',"binCount":',    ABinCount);
  Write(',"channels":',    AChannels);
  Write(',"channelIdx":',  AArgs.ChannelIdx);
  Write(',"inputFile":"',  StringReplace(AArgs.InputPath, '\', '\\', [rfReplaceAll]),  '"');
  Write(',"scale":"', AArgs.ScaleName, '"');
  Write(',"fscale":"', AArgs.FScaleName, '"');
  Write(',"binFrequenciesHz":'); WriteJsonDoubleArray(ABinFreqs, ABinCount);
  WriteLn('}');
end;

procedure WriteFrame(AChannel: Integer; AFrameIdx: Integer; ATimeS: Single;
  AData: PSingle; ABinCount: Integer);
begin
  Write('{"type":"frame"');
  if AChannel >= 0 then
    Write(',"channel":', AChannel);
  Write(',"frameIndex":', AFrameIdx);
  Write(',"timeS":');     WriteJsonFloat(ATimeS);
  Write(',"bins":');      WriteJsonFloatArray(AData, ABinCount);
  WriteLn('}');
end;

procedure WriteFooter(AFrameCount: Integer; ADurationS: Single);
begin
  Write('{"type":"footer"');
  Write(',"frameCount":', AFrameCount);
  Write(',"durationS":'); WriteJsonFloat(ADurationS);
  WriteLn('}');
end;

{ ---- Build analysis config from CLI args ---- }

function ConfigFromArgs(const AArgs: TCliArgs): TSpectrumAnalysisConfig;
begin
  Result := DefaultSpectrumAnalysisConfig;
  Result.InputPath  := AArgs.InputPath;
  Result.WindowSize := AArgs.WindowSize;
  Result.ZeroPaddingFactor := AArgs.ZeroPad;
  Result.HopSize    := AArgs.HopSize;
  Result.ChannelIdx := AArgs.ChannelIdx;
  Result.WindowFunc     := AArgs.WinFunc;
  Result.DataMode       := AArgs.DataMode;
  Result.FrequencyScale := AArgs.FreqScale;
  Result.ChannelMode    := AArgs.ChannelMode;
  if AArgs.ScaleMode = csmScaled then
    Result.IntensityScale := AArgs.Scale
  else
    Result.IntensityScale := aisLog;
  Result.Gain             := AArgs.Gain;
  Result.StartFrequencyHz := AArgs.StartHz;
  Result.StopFrequencyHz  := AArgs.StopHz;
  Result.Saturation       := AArgs.Saturation;
  { Map db-floor/db-ceil onto the shared projection dynamic range: limit = ceiling,
    dynamic range = ceiling - floor. Used by both the dB (log) normalization and the
    scale family's linear [dmin,dmax] window. }
  Result.LimitDb        := AArgs.DbCeil;
  Result.DynamicRangeDb := AArgs.DbCeil - AArgs.DbFloor;
end;

{ Compute one frame's emitted bins onto the resolved frequency map into ADest. }
procedure ComputeFrameBins(AAnalysis: TFftwAnalysis; AFrameIdx: Integer;
  const ABinFreqs: array of Double; ABinCount: Integer; const AArgs: TCliArgs;
  const ACfg: TSpectrumAnalysisConfig; ADest: PSingle);
var
  BinIdx: Integer;
  Mag: Single;
begin
  { F-0055: magnitude/phase views are computed lazily per range (Opt C) — ensure this
    frame before the interpolated reads below. Pitch/reassignment stores are eager. }
  if not (ACfg.DataMode in [admReassignment, admPitchEAC]) then
    AAnalysis.EnsureRange(AFrameIdx, 1);
  for BinIdx := 0 to ABinCount - 1 do
  begin
    if ACfg.DataMode in [admPhase, admUnwrappedPhase] then
      { phase modes carry radians; the magnitude scale does not apply }
      ADest[BinIdx] := AAnalysis.InterpolatedDataValueAtFrequency(AFrameIdx, ABinFreqs[BinIdx])
    else
    begin
      Mag := AAnalysis.InterpolatedDataValueAtFrequency(AFrameIdx, ABinFreqs[BinIdx]);
      case AArgs.ScaleMode of
        csmDb:     ADest[BinIdx] := MagnitudeToConfiguredNormalized(ACfg, Mag);
        csmLinear: ADest[BinIdx] := Mag;
        csmScaled: ADest[BinIdx] := MagnitudeToConfiguredScaled(ACfg, Mag);
      end;
    end;
  end;
end;

{ Emit all frames of one analysis as JSONL. AChannelTag < 0 omits the per-frame
  "channel" field (combined mode); >= 0 tags it (separate mode). }
procedure EmitAnalysisFrames(AAnalysis: TFftwAnalysis; AChannelTag: Integer;
  const ABinFreqs: array of Double; ABinCount: Integer; const AArgs: TCliArgs;
  const ACfg: TSpectrumAnalysisConfig);
var
  FrameIdx: Integer;
  Bins: array of Single;
begin
  SetLength(Bins, ABinCount);
  for FrameIdx := 0 to AAnalysis.FrameCount - 1 do
  begin
    ComputeFrameBins(AAnalysis, FrameIdx, ABinFreqs, ABinCount, AArgs, ACfg, @Bins[0]);
    WriteFrame(AChannelTag, FrameIdx, AAnalysis.FrameTime(FrameIdx), @Bins[0], ABinCount);
  end;
end;

{ Value semantics string for the binary manifest. }
function ValueSemantics(const AArgs: TCliArgs; const ACfg: TSpectrumAnalysisConfig): string;
begin
  if ACfg.DataMode = admPhase then
    Result := 'phase-radians'
  else if ACfg.DataMode = admUnwrappedPhase then
    Result := 'unwrapped-phase-radians'
  else
    case AArgs.ScaleMode of
      csmLinear: Result := 'linear';
      csmScaled: Result := 'scaled';
    else
      Result := 'normalized';
    end;
end;

{ ---- Main ---- }

var
  Args:     TCliArgs;
  Cfg:      TSpectrumAnalysisConfig;
  Analysis: TFftwAnalysis;
  ChAnalysis: TFftwAnalysis;
  BinIdx:   Integer;
  BinStart: Integer;
  BinCount: Integer;
  ChIdx:    Integer;
  ChannelCount: Integer;
  FrameCountVal: Integer;
  FrameIdx: Integer;
  MatChannels: Integer;
  BinFreqs: array of Double;
  FrameTimes: array of Double;
  MatBuf: array of Single;
  RangeStartHz: Double;
  RangeStopHz:  Double;
  DurationVal:  Single;
begin
  ExitCode := 0;

  if ParseArgs(Args) <> 0 then
    Halt(1);

  { Validate window size }
  if (Args.WindowSize < 4) or ((Args.WindowSize and (Args.WindowSize - 1)) <> 0) then
  begin
    WriteLn(StdErr, 'ERROR: --window must be a power of 2 (e.g. 256, 512, 1024, 2048, 4096)');
    Halt(1);
  end;
  if Args.HopSize < 0 then
    Args.HopSize := Args.WindowSize div 4;
  if Args.HopSize = 0 then Args.HopSize := 1;
  if Args.HopSize > Args.WindowSize then
  begin
    WriteLn(StdErr, 'ERROR: --hop must be <= --window');
    Halt(1);
  end;

  if not FileExists(Args.InputPath) then
  begin
    WriteLn(StdErr, 'ERROR: input file not found: ', Args.InputPath);
    Halt(2);
  end;

  if (Args.FormatBinary or Args.EmitRaster) and (Args.OutBase = '') then
  begin
    WriteLn(StdErr, 'ERROR: --format binary / --emit-raster require --out <base>');
    Halt(1);
  end;

  Cfg := ConfigFromArgs(Args);
  { separate mode analyzes every channel; the reference analysis is channel 0 }
  if Args.ChannelMode = acmSeparate then
    Cfg.ChannelIdx := 0;

  Analysis := nil;
  try
    Analysis := TFftwAnalysis.Create(Cfg);
  except
    on E: EWavError do
    begin
      WriteLn(StdErr, 'ERROR: ', E.Message);
      Halt(3);
    end;
    on E: Exception do
    begin
      WriteLn(StdErr, 'ERROR: ', E.Message);
      Halt(4);
    end;
  end;

  try
    { Resolve the display frequency map (lin or log) over the configured
      [start,stop] window using the shared ProjectedFrequencyHz helper, exactly
      like the worker get-tile. The display bin count is the natural FFT
      resolution within the range (defaults to the full [0, Nyquist] range).
      Values are interpolated onto the map via InterpolatedDataValueAtFrequency,
      so for lin/full-range they coincide with the raw FFT bins. }
    BinStart := 0;
    BinCount := Analysis.SpectrumSize;
    ApplyConfiguredFrequencyBounds(Cfg, Analysis.SampleRate, Analysis.SpectrumSize,
      Analysis.FftLength, BinStart, BinCount);
    RangeStartHz := EffectiveStartFrequencyHz(Cfg);
    RangeStopHz := EffectiveStopFrequencyHz(Cfg, Analysis.SampleRate);
    SetLength(BinFreqs, BinCount);
    for BinIdx := 0 to BinCount - 1 do
      BinFreqs[BinIdx] := ProjectedFrequencyHz(Cfg, RangeStartHz, RangeStopHz,
        BinIdx, BinCount);

    ChannelCount := Analysis.Channels;
    FrameCountVal := Analysis.FrameCount;
    DurationVal := Analysis.DurationSec;

    if Args.FormatBinary or Args.EmitRaster then
    begin
      { Build the full channel-major matrix once; write binary and/or raster. }
      if Args.ChannelMode = acmSeparate then MatChannels := ChannelCount else MatChannels := 1;
      SetLength(FrameTimes, FrameCountVal);
      for FrameIdx := 0 to FrameCountVal - 1 do
        FrameTimes[FrameIdx] := Analysis.FrameTime(FrameIdx);
      SetLength(MatBuf, Int64(MatChannels) * FrameCountVal * BinCount);

      for FrameIdx := 0 to FrameCountVal - 1 do
        ComputeFrameBins(Analysis, FrameIdx, BinFreqs, BinCount, Args, Cfg,
          @MatBuf[Int64(FrameIdx) * BinCount]);
      if Args.ChannelMode = acmSeparate then
        for ChIdx := 1 to MatChannels - 1 do
        begin
          Cfg.ChannelIdx := ChIdx;
          ChAnalysis := TFftwAnalysis.Create(Cfg);
          try
            for FrameIdx := 0 to FrameCountVal - 1 do
              ComputeFrameBins(ChAnalysis, FrameIdx, BinFreqs, BinCount, Args, Cfg,
                @MatBuf[(Int64(ChIdx) * FrameCountVal + FrameIdx) * BinCount]);
          finally
            ChAnalysis.Free;
          end;
        end;

      if Args.FormatBinary then
      begin
        WriteSpectrumMatrix(Args.OutBase, MatChannels, FrameCountVal, BinCount, @MatBuf[0],
          Cfg, Analysis.SampleRate, BinFreqs, FrameTimes, ValueSemantics(Args, Cfg),
          Args.InputPath);
        WriteLn(StdErr, Format('wrote %s.bin (%d ch x %d frames x %d bins) + %s.json',
          [Args.OutBase, MatChannels, FrameCountVal, BinCount, Args.OutBase]));
      end;
      if Args.EmitRaster then
      begin
        WriteSpectrumRasterBmp(Args.OutBase + '.bmp', MatChannels, FrameCountVal, BinCount,
          @MatBuf[0], Args.Palette);
        WriteLn(StdErr, Format('wrote %s.bmp (%d x %d, palette %s)',
          [Args.OutBase, FrameCountVal, MatChannels * BinCount, Args.PaletteName]));
      end;
    end
    else
    begin
      WriteHeader(Analysis.SampleRate, ChannelCount, Args, BinCount, BinFreqs);

      if Args.ChannelMode = acmSeparate then
      begin
        { reference analysis is channel 0; emit it tagged, then the remaining channels }
        EmitAnalysisFrames(Analysis, 0, BinFreqs, BinCount, Args, Cfg);
        for ChIdx := 1 to ChannelCount - 1 do
        begin
          Cfg.ChannelIdx := ChIdx;
          ChAnalysis := TFftwAnalysis.Create(Cfg);
          try
            EmitAnalysisFrames(ChAnalysis, ChIdx, BinFreqs, BinCount, Args, Cfg);
          finally
            ChAnalysis.Free;
          end;
        end;
      end
      else
        EmitAnalysisFrames(Analysis, -1, BinFreqs, BinCount, Args, Cfg);

      WriteFooter(FrameCountVal, DurationVal);
    end;
  finally
    Analysis.Free;
  end;
end.
