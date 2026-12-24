unit SpectrumCoreFftwAnalysis;
{
  Minimal FFTW-backed analysis store for worker probing.

  Purpose:
    - prove FFTW integration through the native static binding
    - keep canonical spectral frames inside a long-lived worker session
    - answer point/area/tile queries without raster reverse-engineering

  Scope:
    - mono channel extraction from WAV via SpectrumCoreWavReader
    - forward real FFT only
    - linear magnitudes persisted in memory
    - optional reassigned-magnitude view persisted alongside canonical frames
    - analysis-affecting config carried with the session
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils, SpectrumCoreAnalysisConfig, SpectrumCoreSampleSource;

type
  { SF24.1: dynamic Single array for waveform peaks. }
  TFftwSingleArray = array of Single;

  TFftwPointQuery = record
    FrameIndex: Integer;
    BinIndex: Integer;
    FrameTimeSec: Single;
    BinHz: Single;
    Value: Single;
    Magnitude: Single;
    Db: Single;
    DisplayDb: Single;
    Normalized: Single;
    Scaled: Single;
    Phase: Single;
    UnwrappedPhase: Single;
  end;

  TFftwAreaQuery = record
    FrameStart: Integer;
    FrameEnd: Integer;
    BinStart: Integer;
    BinEnd: Integer;
    CellCount: Integer;
    MeanValue: Single;
    MeanMagnitude: Single;
    PeakValue: Single;
    MaxMagnitude: Single;
    MaxDb: Single;
    PeakDisplayDb: Single;
    PeakNormalized: Single;
    PeakPhase: Single;
    PeakUnwrappedPhase: Single;
    PeakFrameIndex: Integer;
    PeakBinIndex: Integer;
    PeakTimeSec: Single;
    PeakFreqHz: Single;
  end;

  TFftwAnalysis = class
  private
    FConfig: TSpectrumAnalysisConfig;
    FAnalysisId: string;
    FInputPath: string;
    FWindowSize: Integer;
    FHopSize: Integer;
    FChannelIdx: Integer;
    FChannels: Integer;
    FSampleRate: LongWord;
    FSampleCount: Int64;
    FFrameCount: Integer;
    FSpectrumSize: Integer;
    FFftLength: Integer;       { = WindowSize * effective zero-padding factor }
    FZeroPad: Integer;
    FDurationSec: Single;
    FMagnitudeData: PSingle;
    FReassignedMagnitudeData: PSingle;
    FPhaseData: PSingle;
    FUnwrappedPhaseData: PSingle;
    FEacData: PSingle;
    FFrameTimes: array of Single;
    { Opt C: lazy STFT. For magnitude/phase/uphase/pitch keep the decoded samples and
      compute the requested frame range on demand into a transient buffer, biasing
      FMagnitudeData/FPhaseData/FUnwrappedPhaseData/FEacData onto it so absolute-frame
      readers work unchanged. Reassignment stays eager (full matrix).
      F-0163 (SCA-D2): the pitch (EAC) values too. They used to be computed for the whole file in
      the constructor, so a patch of the samples never reached them. }
    FLazy: Boolean;
    FNeedPhase: Boolean;
    { wav-memory-map WMM1.1 (WMM-D2): where the channel is read from — a private copy or a mapped
      WAV; every reader goes through it (TSampleBlockReader), never through a raw pointer.
      F-0107 (SWR-D12): the source is SHARED, held by FSamplesKey in the unit's registry — every
      analysis of the same content and channel reads the same samples. Not owned here. }
    FSource: TSampleSource;
    FSamplesKey: string;
    FWindowLut: array of Single;
    FRangeMag: PSingle;
    FRangePhase: PSingle;
    FRangeUph: PSingle;
    FRangeEac: PSingle;
    FRangeStart: Integer;
    FRangeCount: Integer;
    FRangeCapacity: Integer;
    { wave-spectrum-cache WC2.2/WC2.3: identity for the persistent coarse-tile disk cache. Empty
      (the default) disables the cache; the worker fills these at open-analysis. }
    FTileCacheDir: string;
    FTileContentHash: string;
    FTileParamsHash: string;
    function ClampInt(AValue, AMin, AMax: Integer): Integer; inline;
    function FrameIndexFromTime(ATimeSec: Single): Integer;
    function BinIndexFromFrequency(AFrequencyHz: Single): Integer;
    function ClampedBinPositionFromFrequency(AFrequencyHz: Single): Double;
    function WrapPhaseRadians(AValue: Double): Single;
    function BufferValueAt(ABuffer: PSingle; AFrameIndex, ABinIndex: Integer): Single; inline;
    function InterpolatedBufferValueAtFrequency(ABuffer: PSingle;
      AFrameIndex: Integer; AFrequencyHz: Single): Single;
    procedure BuildReassignmentWindows(var AWindow, ATimeWindow,
      ADerivativeWindow: array of Single);
    procedure FinalizeReassignedMagnitudes;
    procedure UnwrapFramePhases(AWrapped, AUnwrapped: PSingle);
    procedure DefaultViewBins(out ABinStart, ABinCount: Integer);
    procedure FreeRangeBuffers;
    procedure ReserveRange(AFrames: Integer);
  public
    { F-0107 (SWR-D12): ASamplesKey names the decoded channel this analysis shares — ContentSamplesKey
      for an open, a base analysis' SamplesKey for its sibling. Empty: a copy of its own.
      WMM1.1 (WMM-D1/WMM-D4): AMapInput — read a WAV input through a memory map instead of a private
      copy (the host asks for it for the WAVs it owns: renders, chunks). Ignored when ASamplesKey is
      already held: the analysis joins that source as it is. }
    constructor Create(const AConfig: TSpectrumAnalysisConfig; const ASamplesKey: string = '';
      AMapInput: Boolean = False);
    destructor Destroy; override;
    { Opt C: ensure [AStart, AStart+ACount) magnitude(+phase, +pitch) is computed (lazy modes);
      no-op for the eager reassignment path. ClearRange frees the transient buffer. }
    procedure EnsureRange(AStart, ACount: Integer);
    { SF11.4: Audacity-style display-resolution STFT. Compute AColumns decimated frames
      (column c = absolute frame ABaseFrame + c*AStride) into the range buffer and present
      them as contiguous frames 0..N-1 (bias 0) so tile readers see one column per emitted
      pixel. Returns the actual column count computed (clamped to the available frames).
      Lazy magnitude/phase/uphase/pitch modes only; ClearRange frees the buffer. }
    function EnsureColumns(ABaseFrame, AStride, AColumns: Integer): Integer;
    { SF11.5: like EnsureColumns but computes AGroups*AGroupSize decimated sub-frames at
      ASubStride and MAX-POOLs each group of AGroupSize into one column (magnitude only;
      the other modes get one column per group), presented as AGroups contiguous frames (bias 0). Restores the overview's peak
      preservation at ~1/AGroupSize of the full-res cost, while keeping the frequency
      interpolation at one pass per output column. Returns the actual pooled column count. }
    function EnsureColumnsMaxPooled(ABaseFrame, ASubStride, AGroups, AGroupSize: Integer): Integer;
    procedure ClearRange;
    procedure GetTileBounds(var AFrameStart, AFrameCount, ABinStart, ABinCount: Integer);
    function FrameTime(AFrameIndex: Integer): Single; inline;
    function FrameIndexAtTime(ATimeSec: Single): Integer;
    function BinHz(ABinIndex: Integer): Single; inline;
    function DataValueAt(AFrameIndex, ABinIndex: Integer): Single;
    function MagnitudeAt(AFrameIndex, ABinIndex: Integer): Single;
    function ReassignedMagnitudeAt(AFrameIndex, ABinIndex: Integer): Single;
    function PhaseAt(AFrameIndex, ABinIndex: Integer): Single;
    function UnwrappedPhaseAt(AFrameIndex, ABinIndex: Integer): Single;
    function PitchEacAt(AFrameIndex, ABinIndex: Integer): Single;
    function InterpolatedDataValueAtFrequency(AFrameIndex: Integer; AFrequencyHz: Single): Single;
    function InterpolatedMagnitudeAtFrequency(AFrameIndex: Integer; AFrequencyHz: Single): Single;
    function PointQuery(ATimeSec, AFrequencyHz: Single): TFftwPointQuery;
    function AreaQuery(ATimeStartSec, ATimeEndSec,
      AFreqStartHz, AFreqEndHz: Single): TFftwAreaQuery;
    { SF24.1: waveform peaks — min/max envelope + RMS per bucket over [AStartSample,
      AEndSample) split into ABuckets equal spans, from the raw decoded channel samples
      (lazy modes only). Fills AMin/AMax/ARms (length ABuckets); empty on no data. }
    procedure ComputePeaks(AStartSample, AEndSample: Int64; ABuckets: Integer;
      out AMin, AMax, ARms: TFftwSingleArray);
    { incremental-resynth IR8.1: overwrite [ADestStartSample, +patch length) of the decoded
      channel with the channel of APatchPath, and drop the transient computed range so the
      next EnsureRange recomputes from the new samples.

      This is what lets a Save update the graph without re-decoding the whole file: the caller
      synthesizes only the edited stretch and hands it here. Correctness rests on that stretch
      being byte-identical to the same slice of a full render (Gnaural's --range guarantees it),
      so there is no phase discontinuity at the seams and the STFT frames spanning them stay
      valid. Lazy modes only — the eager reassignment path has no FSamples to patch.

      F-0107 (SWR-D13): the samples may be shared, so the write is copy-on-write by content version.
      ATargetKey (PatchSamplesKey of the new version) names the samples once patched:
        1. this analysis already holds ATargetKey — write in place;
        2. another analysis already moved there — switch to that copy, then write (the same version's
           same stretch: the bytes are already the same);
        3. this analysis is the copy's only holder — write in place, the copy takes ATargetKey;
        4. otherwise — copy, write, register the copy under ATargetKey.
      Analyses of the old version keep their samples untouched. Empty ATargetKey: never shared.

      wav-memory-map WMM1.2 (WMM-D3): for a MAPPED channel "copy" is an overlay — the same mapping
      plus the patched stretches in buffers of their own (TOverlaySampleSource): private memory grows
      by the patch, not by the channel. A patched overlay is patched in place (1, 3) or cloned with
      its patches only (4). A decoded copy (a user's file) keeps the copy-on-write above.

      Returns the number of samples written. }
    function PatchSamples(const APatchPath: string; ADestStartSample: Int64;
      const ATargetKey: string = ''): Int64;
    property SamplesKey: string read FSamplesKey;
    { WMM1.1: true while this analysis reads a memory-mapped WAV (no private copy of the channel). }
    function IsMapped: Boolean;
    property AnalysisId: string read FAnalysisId;
    property InputPath: string read FInputPath;
    property WindowSize: Integer read FWindowSize;
    property HopSize: Integer read FHopSize;
    property ChannelIdx: Integer read FChannelIdx;
    property Channels: Integer read FChannels;
    property SampleRate: LongWord read FSampleRate;
    property SampleCount: Int64 read FSampleCount;
    property FrameCount: Integer read FFrameCount;
    property SpectrumSize: Integer read FSpectrumSize;
    property FftLength: Integer read FFftLength;
    property DurationSec: Single read FDurationSec;
    property Config: TSpectrumAnalysisConfig read FConfig;
    { SF11.4: true for lazy magnitude/phase/uphase/pitch modes (EnsureColumns available);
      false for the eager reassignment path. }
    property IsLazy: Boolean read FLazy;
    { wave-spectrum-cache WC2.2/WC2.3: persistent coarse-tile disk cache identity (set by the worker
      at open-analysis; empty disables caching). }
    property TileCacheDir: string read FTileCacheDir write FTileCacheDir;
    property TileContentHash: string read FTileContentHash write FTileContentHash;
    property TileParamsHash: string read FTileParamsHash write FTileParamsHash;
  end;

{ F-0107 (SWR-D12): the shared-samples key of a channel decoded from content AContentHash (the
  open's tileContentHash); empty hash -> empty key (not shared). }
function ContentSamplesKey(const AContentHash: string; AChannelIdx: Integer): string;
{ F-0107 (SWR-D13): the key of samples patched to content version AContentHash — a namespace of
  its own, so a patched copy is never handed out as the full render of that version. }
function PatchSamplesKey(const AContentHash: string; AChannelIdx: Integer): string;
{ F-0108 (SRE-D3): whether a copy under AKey is held right now — an open by samplesKey joins it. }
function SharedSamplesHeld(const AKey: string): Boolean;
{ F-0107: bytes of decoded samples the registry holds right now, each shared copy counted once.
  WMM-D7: PRIVATE memory only — copies of the old path (and, from WMM1.2, patch overlays); a mapped
  channel costs nothing here. }
function DecodedSamplesBytes: Int64;
{ WMM-D7: bytes of WAV audio data mapped right now, each file counted once (for the trace). }
function MappedSamplesBytes: Int64;

implementation

uses
  Classes,
  Math,
  SpectrumCoreWavReader,
  SpectrumCoreAudioReader,
  SpectrumCoreWavMap,
  SpectrumCoreFftw3f,
  SpectrumCorePitchEac;

{ F-0107 (SWR-D12): the registry of shared decoded channels. Measured on the owner's screen
  (2026-10-27): a 73-minute schedule shows four spectrogram graphs, each one an analysis with its own
  decode — 778 MB apiece, 2.2 GB in the worker for three of them, and the host's budget evicted the
  fourth's sibling. The samples do not depend on the analysis params at all; they are decoded once
  per (content, channel) and refcounted. Only the worker's main thread touches the registry: stdio
  commands are serial, and the STFT threads only READ samples, inside one command.
  WMM1.1: an entry holds a TSampleSource — a decoded copy or a mapped channel (SpectrumCoreWavMap
  shares one mapping between the two channels of a file). }
type
  TSharedSamples = record
    Key: string;
    Source: TSampleSource;
    RefCount: Integer;
  end;

var
  GSharedSamples: array of TSharedSamples;
  GPrivateSamplesSeq: Int64 = 0;

function ContentSamplesKey(const AContentHash: string; AChannelIdx: Integer): string;
begin
  if AContentHash = '' then
    Result := ''
  else
    Result := 'c:' + AContentHash + '#' + IntToStr(AChannelIdx);
end;

function PatchSamplesKey(const AContentHash: string; AChannelIdx: Integer): string;
begin
  if AContentHash = '' then
    Result := ''
  else
    Result := 'p:' + AContentHash + '#' + IntToStr(AChannelIdx);
end;

{ An empty key means "share with nobody": a key no other analysis can ask for. }
function PrivateSamplesKey: string;
begin
  Inc(GPrivateSamplesSeq);
  Result := 'u:' + IntToStr(GPrivateSamplesSeq);
end;

function SharedSamplesIndex(const AKey: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(GSharedSamples) do
    if GSharedSamples[I].Key = AKey then
      Exit(I);
  Result := -1;
end;

function SharedSamplesHeld(const AKey: string): Boolean;
begin
  Result := (AKey <> '') and (SharedSamplesIndex(AKey) >= 0);
end;

procedure SharedSamplesAdd(const AKey: string; ASource: TSampleSource);
begin
  SetLength(GSharedSamples, Length(GSharedSamples) + 1);
  GSharedSamples[High(GSharedSamples)].Key := AKey;
  GSharedSamples[High(GSharedSamples)].Source := ASource;
  GSharedSamples[High(GSharedSamples)].RefCount := 1;
end;

{ The samples under AKey, opening APath's channel only if nobody holds them yet — mapped when
  AMapInput asks for it and the file maps, a decoded copy otherwise. nil on failure. }
function SharedSamplesAcquire(const AKey, APath: string; AChannelIdx: Integer;
  AMapInput: Boolean): TSampleSource;
var
  Idx: Integer;
begin
  Idx := SharedSamplesIndex(AKey);
  if Idx >= 0 then
  begin
    Inc(GSharedSamples[Idx].RefCount);
    Exit(GSharedSamples[Idx].Source);
  end;
  Result := OpenSampleSource(APath, AChannelIdx, AMapInput);
  if Result <> nil then
    SharedSamplesAdd(AKey, Result);
end;

procedure SharedSamplesRelease(const AKey: string);
var
  Idx, J: Integer;
begin
  Idx := SharedSamplesIndex(AKey);
  if Idx < 0 then
    Exit;
  Dec(GSharedSamples[Idx].RefCount);
  if GSharedSamples[Idx].RefCount > 0 then
    Exit;
  GSharedSamples[Idx].Source.Free;
  for J := Idx to High(GSharedSamples) - 1 do
    GSharedSamples[J] := GSharedSamples[J + 1];
  SetLength(GSharedSamples, Length(GSharedSamples) - 1);
end;

function DecodedSamplesBytes: Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(GSharedSamples) do
    Inc(Result, GSharedSamples[I].Source.PrivateBytes);
end;

function MappedSamplesBytes: Int64;
begin
  Result := WavMappedBytes;
end;

type
  { SF6.3 (opt B): one worker thread computes the standard STFT (magnitude, and
    phase/uphase when needed) for a contiguous frame range. Frames are independent
    (disjoint output rows), so this parallelizes cleanly; each worker owns its own
    FFTW plan + in/out buffers. Reassignment (scatter writes to arbitrary frames)
    stays serial and is not routed here. In the pitch mode the thread also computes the
    frame's EAC spectrum from the same window (SCA-D2), with a TPitchEac of its own. }
  TStftFrameWorker = class(TThread)
  public
    Analysis: TFftwAnalysis;
    Source: TSampleSource;    { WMM1.1: read through a reader of this thread's own }
    Window: PSingle;
    Plan: TFftwfPlan;
    InBuf: PSingle;
    OutBuf: PFftwfComplex;
    StartFrame: Integer;      { SF11.4: column index range [StartFrame, EndFrame) }
    EndFrame: Integer;
    BaseFrame: Integer;       { absolute frame of column 0 }
    Stride: Integer;          { SF11.4: absolute frame = BaseFrame + col*Stride (1 = contiguous) }
    NeedPhase: Boolean;
    DestMag: PSingle;
    DestPhase: PSingle;
    DestUph: PSingle;
    Eac: TPitchEac;           { nil outside the pitch mode; owned by the caller }
    DestEac: PSingle;
    ErrorMsg: string;
    procedure Execute; override;
  end;

procedure TStftFrameWorker.Execute;
var
  A: TFftwAnalysis;
  ColIdx, Index, BinIdx, PadLeft, WinSize, SpecSize, Hop: Integer;
  FrameOffset, Horizon: Int64;
  Mag, Phase: Single;
  MagnitudeDest, PhaseDest, UnwrappedPhaseDest, EacDest: PSingle;
  Reader: TSampleBlockReader;
  Frame: PSingle;
begin
  ErrorMsg := '';
  Reader := nil;
  try
    A := Analysis;
    WinSize := A.FWindowSize;
    SpecSize := A.FSpectrumSize;
    Hop := A.FHopSize;
    PadLeft := (A.FFftLength - WinSize) div 2;
    Reader := TSampleBlockReader.Create(Source);
    { WMM-D2: windows that overlap (Stride*Hop < WinSize) read ahead to the end of this thread's
      range, so the reader slides and converts each sample once; disjoint ones read just the window. }
    if Int64(Stride) * Hop < WinSize then
      Horizon := Int64(BaseFrame + Int64(EndFrame - 1) * Stride) * Hop + WinSize
    else
      Horizon := -1;
    { The padding region stays zero; only the centered window region is overwritten. }
    FillChar(InBuf^, A.FFftLength * SizeOf(Single), 0);
    { SF11.4: iterate COLUMNS; column ColIdx maps to absolute frame BaseFrame+ColIdx*Stride
      and to the ColIdx-th output row. Stride=1 is the contiguous full-res path. }
    for ColIdx := StartFrame to EndFrame - 1 do
    begin
      FrameOffset := Int64(BaseFrame + Int64(ColIdx) * Stride) * Hop;
      if Horizon < 0 then
        Frame := Reader.Window(FrameOffset, WinSize, FrameOffset + WinSize)
      else
        Frame := Reader.Window(FrameOffset, WinSize, Horizon);
      for Index := 0 to WinSize - 1 do
        InBuf[PadLeft + Index] := Frame[Index] * Window[Index];
      fftwf_execute(Plan);
      MagnitudeDest := DestMag + Int64(ColIdx) * SpecSize;
      for BinIdx := 0 to SpecSize - 1 do
      begin
        Mag := Sqrt(OutBuf[BinIdx].Re * OutBuf[BinIdx].Re +
          OutBuf[BinIdx].Im * OutBuf[BinIdx].Im);
        if (BinIdx = 0) or (BinIdx = SpecSize - 1) then
          MagnitudeDest[BinIdx] := Mag / WinSize
        else
          MagnitudeDest[BinIdx] := Mag * 2.0 / WinSize;
      end;
      if NeedPhase then
      begin
        PhaseDest := DestPhase + Int64(ColIdx) * SpecSize;
        UnwrappedPhaseDest := DestUph + Int64(ColIdx) * SpecSize;
        for BinIdx := 0 to SpecSize - 1 do
        begin
          Phase := ArcTan2(OutBuf[BinIdx].Im, OutBuf[BinIdx].Re);
          PhaseDest[BinIdx] := Phase;
          UnwrappedPhaseDest[BinIdx] := Phase;
        end;
        A.UnwrapFramePhases(PhaseDest, UnwrappedPhaseDest);
      end;
      if Eac <> nil then
      begin
        { WinSize/2 values on the canonical bin axis; the Nyquist bin is not produced by EAC. }
        EacDest := DestEac + Int64(ColIdx) * SpecSize;
        Eac.ComputeFrame(Frame, EacDest);
        EacDest[SpecSize - 1] := 0.0;
      end;
    end;
  except
    on E: Exception do
      ErrorMsg := E.Message;
  end;
  Reader.Free;
end;

{ Split the independent per-frame STFT across worker threads. Plans are created in
  the calling (main) thread because FFTW planning is not thread-safe; execution on
  distinct plans/buffers is. ADestEac <> nil: compute the pitch (EAC) rows as well. }
procedure ComputeStandardStftParallel(A: TFftwAnalysis; ASource: TSampleSource; AWindow: PSingle;
  ANeedPhase: Boolean; ADestMag, ADestPhase, ADestUph, ADestEac: PSingle;
  ABaseFrame, AFrameCount: Integer; AStride: Integer = 1);
var
  NumThreads, I, Chunk, StartF: Integer;
  Workers: array of TStftFrameWorker;
  Plans: array of TFftwfPlan;
  InMems, OutMems: array of Pointer;
  Eacs: array of TPitchEac;
  Err: string;
begin
  if AFrameCount <= 0 then
    Exit;
  if AStride < 1 then AStride := 1;
  NumThreads := TThread.ProcessorCount;
  if NumThreads < 1 then NumThreads := 1;
  if NumThreads > 32 then NumThreads := 32;
  if NumThreads > AFrameCount then NumThreads := AFrameCount;
  if NumThreads < 1 then NumThreads := 1;

  SetLength(Workers, NumThreads);
  SetLength(Plans, NumThreads);
  SetLength(InMems, NumThreads);
  SetLength(OutMems, NumThreads);
  SetLength(Eacs, NumThreads);
  Err := '';
  try
    for I := 0 to NumThreads - 1 do
    begin
      InMems[I] := FftwfAlloc(A.FFftLength * SizeOf(Single));
      OutMems[I] := FftwfAlloc(A.FSpectrumSize * SizeOf(TFftwfComplex));
      Plans[I] := fftwf_plan_dft_r2c_1d(A.FFftLength, PSingle(InMems[I]),
        PFftwfComplex(OutMems[I]), FFTWF_ESTIMATE);
      if Plans[I] = nil then
        raise Exception.Create('FFTW analysis: failed to create r2c plan (thread)');
      if ADestEac <> nil then
        Eacs[I] := TPitchEac.Create(A.FWindowSize, A.FConfig.WindowFunc);
    end;

    { Chunk over COLUMN indices [0, AFrameCount); column c -> absolute frame
      ABaseFrame + c*AStride, output row c. }
    Chunk := (AFrameCount + NumThreads - 1) div NumThreads;
    StartF := 0;
    for I := 0 to NumThreads - 1 do
    begin
      Workers[I] := TStftFrameWorker.Create(True);
      Workers[I].FreeOnTerminate := False;
      Workers[I].Analysis := A;
      Workers[I].Source := ASource;
      Workers[I].Window := AWindow;
      Workers[I].Plan := Plans[I];
      Workers[I].InBuf := PSingle(InMems[I]);
      Workers[I].OutBuf := PFftwfComplex(OutMems[I]);
      Workers[I].NeedPhase := ANeedPhase;
      Workers[I].BaseFrame := ABaseFrame;
      Workers[I].Stride := AStride;
      Workers[I].DestMag := ADestMag;
      Workers[I].DestPhase := ADestPhase;
      Workers[I].DestUph := ADestUph;
      Workers[I].Eac := Eacs[I];
      Workers[I].DestEac := ADestEac;
      Workers[I].StartFrame := StartF;
      if StartF + Chunk > AFrameCount then
        Workers[I].EndFrame := AFrameCount
      else
        Workers[I].EndFrame := StartF + Chunk;
      StartF := Workers[I].EndFrame;
    end;
    for I := 0 to NumThreads - 1 do
      Workers[I].Start;
    for I := 0 to NumThreads - 1 do
    begin
      Workers[I].WaitFor;
      if (Err = '') and (Workers[I].ErrorMsg <> '') then
        Err := Workers[I].ErrorMsg;
    end;
  finally
    for I := 0 to High(Workers) do
      if Workers[I] <> nil then
        Workers[I].Free;
    for I := 0 to High(Eacs) do
      Eacs[I].Free;
    for I := 0 to High(Plans) do
      if Plans[I] <> nil then
        fftwf_destroy_plan(Plans[I]);
    for I := 0 to High(OutMems) do
      if OutMems[I] <> nil then
        FftwfRelease(OutMems[I]);
    for I := 0 to High(InMems) do
      if InMems[I] <> nil then
        FftwfRelease(InMems[I]);
  end;
  if Err <> '' then
    raise Exception.Create('FFTW analysis (parallel STFT): ' + Err);
end;

function TFftwAnalysis.ClampInt(AValue, AMin, AMax: Integer): Integer;
begin
  if AValue < AMin then
    Result := AMin
  else if AValue > AMax then
    Result := AMax
  else
    Result := AValue;
end;

function TFftwAnalysis.FrameIndexFromTime(ATimeSec: Single): Integer;
var
  Approx: Double;
begin
  Approx := ((ATimeSec * FSampleRate) - (FWindowSize / 2.0)) / FHopSize;
  Result := ClampInt(Round(Approx), 0, FFrameCount - 1);
end;

function TFftwAnalysis.BinIndexFromFrequency(AFrequencyHz: Single): Integer;
var
  Approx: Double;
begin
  { Bin spacing is SampleRate/FftLength (zero-padding included) — the inverse of BinHz. }
  Approx := AFrequencyHz / (FSampleRate / FFftLength);
  Result := ClampInt(Round(Approx), 0, FSpectrumSize - 1);
end;

function TFftwAnalysis.ClampedBinPositionFromFrequency(AFrequencyHz: Single): Double;
begin
  Result := AFrequencyHz / (FSampleRate / FFftLength);
  if Result < 0.0 then
    Result := 0.0
  else if Result > (FSpectrumSize - 1) then
    Result := FSpectrumSize - 1;
end;

function TFftwAnalysis.WrapPhaseRadians(AValue: Double): Single;
begin
  while AValue <= -Pi do
    AValue := AValue + (2.0 * Pi);
  while AValue > Pi do
    AValue := AValue - (2.0 * Pi);
  Result := AValue;
end;

function TFftwAnalysis.BufferValueAt(ABuffer: PSingle; AFrameIndex,
  ABinIndex: Integer): Single;
var
  P: PSingle;
begin
  P := ABuffer + Int64(AFrameIndex) * FSpectrumSize + ABinIndex;
  Result := P^;
end;

function TFftwAnalysis.InterpolatedBufferValueAtFrequency(ABuffer: PSingle;
  AFrameIndex: Integer; AFrequencyHz: Single): Single;
var
  BinPos: Double;
  LeftIndex: Integer;
  RightIndex: Integer;
  Alpha: Double;
begin
  BinPos := ClampedBinPositionFromFrequency(AFrequencyHz);
  LeftIndex := Floor(BinPos);
  RightIndex := Ceil(BinPos);
  if LeftIndex = RightIndex then
    Exit(BufferValueAt(ABuffer, AFrameIndex, LeftIndex));

  Alpha := BinPos - LeftIndex;
  Result := (BufferValueAt(ABuffer, AFrameIndex, LeftIndex) * (1.0 - Alpha)) +
    (BufferValueAt(ABuffer, AFrameIndex, RightIndex) * Alpha);
end;

procedure TFftwAnalysis.BuildReassignmentWindows(var AWindow, ATimeWindow,
  ADerivativeWindow: array of Single);
var
  Index: Integer;
  PrevIndex: Integer;
  NextIndex: Integer;
  Theta: Double;
  DerivativeValue: Double;
begin
  if (Length(AWindow) <> FWindowSize) or
     (Length(ATimeWindow) <> FWindowSize) or
     (Length(ADerivativeWindow) <> FWindowSize) then
    raise Exception.Create('FFTW analysis: reassignment window buffer length mismatch');

  BuildAnalysisWindowLut(FConfig.WindowFunc, FWindowSize, AWindow);
  for Index := 0 to FWindowSize - 1 do
  begin
    ATimeWindow[Index] := AWindow[Index] * (Index - (FWindowSize div 2));
    Theta := 2.0 * Pi * Index / FWindowSize;
    case FConfig.WindowFunc of
      awfHann:
        DerivativeValue := (Pi / FWindowSize) * Sin(Theta);
      awfHamming:
        DerivativeValue := (0.92 * Pi / FWindowSize) * Sin(Theta);
      awfBlackman:
        DerivativeValue := (2.0 * Pi / FWindowSize) *
          ((0.5 * Sin(Theta)) - (0.16 * Sin(2.0 * Theta)));
    else
      { F-0165 (SCA-D7): every other window — the central difference of its own table (one-sided at
        the edges), so a new window needs no formula here. It was 0, and the frequency correction was
        lost. rect and dolph gain nothing from it: their edges are steps (SCA-D8). The three formulas
        above stay as they are: the goldens hold their values. }
      PrevIndex := Max(Index - 1, 0);
      NextIndex := Min(Index + 1, FWindowSize - 1);
      DerivativeValue := (Double(AWindow[NextIndex]) - Double(AWindow[PrevIndex])) /
        Max(NextIndex - PrevIndex, 1);
    end;
    ADerivativeWindow[Index] := DerivativeValue;
  end;
end;

procedure TFftwAnalysis.FinalizeReassignedMagnitudes;
var
  FrameIdx: Integer;
  BinIdx: Integer;
  MagnitudePtr: PSingle;
  Power: Single;
begin
  if FReassignedMagnitudeData = nil then
    Exit;

  for FrameIdx := 0 to FFrameCount - 1 do
  begin
    MagnitudePtr := FReassignedMagnitudeData + Int64(FrameIdx) * FSpectrumSize;
    for BinIdx := 0 to FSpectrumSize - 1 do
    begin
      Power := MagnitudePtr[BinIdx];
      if Power <= 0.0 then
      begin
        MagnitudePtr[BinIdx] := 0.0;
        Continue;
      end;
      if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
        MagnitudePtr[BinIdx] := Sqrt(Power) / FWindowSize
      else
        MagnitudePtr[BinIdx] := Sqrt(Power) * 2.0 / FWindowSize;
    end;
  end;
end;

procedure TFftwAnalysis.UnwrapFramePhases(AWrapped, AUnwrapped: PSingle);
var
  BinIdx: Integer;
  Delta: Double;
  PhaseOffset: Double;
begin
  if FSpectrumSize <= 0 then
    Exit;

  AUnwrapped[0] := AWrapped[0];
  PhaseOffset := 0.0;
  for BinIdx := 1 to FSpectrumSize - 1 do
  begin
    Delta := AWrapped[BinIdx] - AWrapped[BinIdx - 1];
    if Delta > Pi then
      PhaseOffset := PhaseOffset - (2.0 * Pi)
    else if Delta < -Pi then
      PhaseOffset := PhaseOffset + (2.0 * Pi);
    AUnwrapped[BinIdx] := AWrapped[BinIdx] + PhaseOffset;
  end;
end;

procedure TFftwAnalysis.DefaultViewBins(out ABinStart, ABinCount: Integer);
begin
  ABinStart := 0;
  ABinCount := FSpectrumSize;
  ApplyConfiguredFrequencyBounds(FConfig, FSampleRate, FSpectrumSize,
    FFftLength, ABinStart, ABinCount);
end;

constructor TFftwAnalysis.Create(const AConfig: TSpectrumAnalysisConfig;
  const ASamplesKey: string; AMapInput: Boolean);
var
  Source: TSampleSource;
  Reader: TSampleBlockReader;
  Frame: PSingle;
  InMem: Pointer;
  OutMem: Pointer;
  InBuf: PSingle;
  OutBuf: PFftwfComplex;
  Plan: TFftwfPlan;
  Window: array of Single;
  FrameIdx: Integer;
  FrameOffset: Int64;
  Index: Integer;
  BinIdx: Integer;
  CorrectedFrame: Integer;
  CorrectedBin: Integer;
  Mag: Single;
  Phase: Single;
  Power: Double;
  FreqCorrection: Double;
  TimeCorrection: Double;
  DenomRe: Double;
  DenomIm: Double;
  NumRe: Double;
  NumIm: Double;
  MagnitudeDest: PSingle;
  ReassignedDest: PSingle;
  PhaseDest: PSingle;
  UnwrappedPhaseDest: PSingle;
  TimeWindow: array of Single;
  DerivativeWindow: array of Single;
  SpectrumBins: array of TFftwfComplex;
  DerivativeBins: array of TFftwfComplex;
  TimeBins: array of TFftwfComplex;
  ReassignmentMode: Boolean;
  NeedPhase: Boolean;
  Epsilon: Double;
  PadLeft: Integer;
begin
  inherited Create;

  if not FFTWF_BINDING_AVAILABLE then
    raise Exception.Create('FFTW analysis: native static FFTW binding is not enabled');

  FConfig := AConfig;
  NormalizeSpectrumAnalysisConfig(FConfig);

  FAnalysisId := FConfig.AnalysisId;
  FInputPath := FConfig.InputPath;
  FWindowSize := FConfig.WindowSize;
  FHopSize := FConfig.HopSize;
  FChannelIdx := FConfig.ChannelIdx;
  FZeroPad := FConfig.ZeroPaddingFactor;
  if FZeroPad < 1 then FZeroPad := 1;
  { Audacity forces zero-padding off for the Pitch(EAC) algorithm (it operates on the
    window directly); reassignment + standard STFT honour the factor. }
  if FConfig.DataMode = admPitchEAC then
    FFftLength := FWindowSize
  else
    FFftLength := FWindowSize * FZeroPad;
  FSpectrumSize := (FFftLength div 2) + 1;
  FMagnitudeData := nil;
  FReassignedMagnitudeData := nil;
  FPhaseData := nil;
  FUnwrappedPhaseData := nil;
  FEacData := nil;

  Source := nil;
  Reader := nil;
  InMem := nil;
  OutMem := nil;
  Plan := nil;

  if ASamplesKey = '' then
    FSamplesKey := PrivateSamplesKey
  else
    FSamplesKey := ASamplesKey;

  try
    Source := SharedSamplesAcquire(FSamplesKey, FInputPath, FChannelIdx, AMapInput);
    if Source = nil then
      raise Exception.Create('FFTW analysis: failed to load audio samples');
    FSampleCount := Source.SampleCount;
    if FSampleCount < FWindowSize then
      raise Exception.CreateFmt('FFTW analysis: audio too short (%d samples)', [FSampleCount]);

    FSampleRate := Source.Info.SampleRate;
    FChannels := Source.Info.Channels;
    FDurationSec := FSampleCount / FSampleRate;

    FFrameCount := 0;
    FrameOffset := 0;
    while FrameOffset + FWindowSize <= FSampleCount do
    begin
      Inc(FFrameCount);
      Inc(FrameOffset, FHopSize);
    end;

    if FFrameCount <= 0 then
      raise Exception.Create('FFTW analysis: no frames to analyze');

    ReassignmentMode := FConfig.DataMode = admReassignment;
    { Phase + unwrapped-phase are only read for the phase / uphase display modes. }
    NeedPhase := (FConfig.DataMode = admPhase) or (FConfig.DataMode = admUnwrappedPhase);
    FNeedPhase := NeedPhase;
    { Opt C: lazy per-range computation for everything except reassignment, which
      scatter-writes to arbitrary frames and needs the eager full-file pass. }
    FLazy := not ReassignmentMode;

    SetLength(FWindowLut, FWindowSize);
    BuildAnalysisWindowLut(FConfig.WindowFunc, FWindowSize, FWindowLut);

    { Frame times are cheap and always available (no STFT required). }
    SetLength(FFrameTimes, FFrameCount);
    for FrameIdx := 0 to FFrameCount - 1 do
      FFrameTimes[FrameIdx] :=
        (Int64(FrameIdx) * FHopSize + FWindowSize div 2) / FSampleRate;

    if FLazy then
    begin
      { Keep the samples' source; magnitude/phase are computed on demand per requested
        frame range via EnsureRange -> no full-file matrix, so no OOM on long files. }
      FSource := Source;
      Source := nil;
    end
    else
    begin
      Epsilon := 1e-16;
      FMagnitudeData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
      FReassignedMagnitudeData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
      FillChar(FReassignedMagnitudeData^,
        Int64(FFrameCount) * FSpectrumSize * SizeOf(Single), 0);
      SetLength(TimeWindow, FWindowSize);
      SetLength(DerivativeWindow, FWindowSize);
      BuildReassignmentWindows(FWindowLut, TimeWindow, DerivativeWindow);
      SetLength(SpectrumBins, FSpectrumSize);
      SetLength(DerivativeBins, FSpectrumSize);
      SetLength(TimeBins, FSpectrumSize);

      InMem := FftwfAlloc(FFftLength * SizeOf(Single));
      OutMem := FftwfAlloc(FSpectrumSize * SizeOf(TFftwfComplex));
      InBuf := PSingle(InMem);
      OutBuf := PFftwfComplex(OutMem);

      Plan := fftwf_plan_dft_r2c_1d(FFftLength, InBuf, OutBuf, FFTWF_ESTIMATE);
      if Plan = nil then
        raise Exception.Create('FFTW analysis: failed to create r2c plan');

      { Zero-padding: the windowed FWindowSize samples sit centered inside the
        FFftLength FFT buffer; the padding stays zero. }
      PadLeft := (FFftLength - FWindowSize) div 2;
      FillChar(InBuf^, FFftLength * SizeOf(Single), 0);
      { WMM-D2: one sliding reader for the whole pass; the three windowings of a frame read the
        same pointer. }
      Reader := TSampleBlockReader.Create(Source);

    FrameOffset := 0;
    for FrameIdx := 0 to FFrameCount - 1 do
    begin
      Frame := Reader.Window(FrameOffset, FWindowSize, FSampleCount);
      for Index := 0 to FWindowSize - 1 do
        InBuf[PadLeft + Index] := Frame[Index] * FWindowLut[Index];

      fftwf_execute(Plan);

      if ReassignmentMode then
        Move(OutBuf^, SpectrumBins[0], FSpectrumSize * SizeOf(TFftwfComplex));

      MagnitudeDest := FMagnitudeData + Int64(FrameIdx) * FSpectrumSize;
      PhaseDest := FPhaseData + Int64(FrameIdx) * FSpectrumSize;
      UnwrappedPhaseDest := FUnwrappedPhaseData + Int64(FrameIdx) * FSpectrumSize;
      for BinIdx := 0 to FSpectrumSize - 1 do
      begin
        if ReassignmentMode then
          Mag := Sqrt(SpectrumBins[BinIdx].Re * SpectrumBins[BinIdx].Re +
            SpectrumBins[BinIdx].Im * SpectrumBins[BinIdx].Im)
        else
          Mag := Sqrt(OutBuf[BinIdx].Re * OutBuf[BinIdx].Re +
            OutBuf[BinIdx].Im * OutBuf[BinIdx].Im);
        if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
          MagnitudeDest[BinIdx] := Mag / FWindowSize
        else
          MagnitudeDest[BinIdx] := Mag * 2.0 / FWindowSize;
        if NeedPhase then
        begin
          if ReassignmentMode then
            Phase := ArcTan2(SpectrumBins[BinIdx].Im, SpectrumBins[BinIdx].Re)
          else
            Phase := ArcTan2(OutBuf[BinIdx].Im, OutBuf[BinIdx].Re);
          PhaseDest[BinIdx] := Phase;
          UnwrappedPhaseDest[BinIdx] := Phase;
        end;
      end;
      if NeedPhase then
        UnwrapFramePhases(PhaseDest, UnwrappedPhaseDest);

      if ReassignmentMode then
      begin
        for Index := 0 to FWindowSize - 1 do
          InBuf[PadLeft + Index] := Frame[Index] * DerivativeWindow[Index];
        fftwf_execute(Plan);
        Move(OutBuf^, DerivativeBins[0], FSpectrumSize * SizeOf(TFftwfComplex));

        for Index := 0 to FWindowSize - 1 do
          InBuf[PadLeft + Index] := Frame[Index] * TimeWindow[Index];
        fftwf_execute(Plan);
        Move(OutBuf^, TimeBins[0], FSpectrumSize * SizeOf(TFftwfComplex));

        for BinIdx := 0 to FSpectrumSize - 1 do
        begin
          DenomRe := SpectrumBins[BinIdx].Re;
          if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
            DenomIm := 0.0
          else
            DenomIm := SpectrumBins[BinIdx].Im;
          Power := (DenomRe * DenomRe) + (DenomIm * DenomIm);
          if Power < Epsilon then
            Continue;

          NumRe := DerivativeBins[BinIdx].Re;
          if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
            NumIm := 0.0
          else
            NumIm := DerivativeBins[BinIdx].Im;
          FreqCorrection := -(FFftLength / (2.0 * Pi)) *
            ((-NumRe * DenomIm + NumIm * DenomRe) / Power);
          CorrectedBin := Floor(BinIdx + FreqCorrection + 0.5);
          if (CorrectedBin < 0) or (CorrectedBin >= FSpectrumSize) then
            Continue;

          NumRe := TimeBins[BinIdx].Re;
          if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
            NumIm := 0.0
          else
            NumIm := TimeBins[BinIdx].Im;
          TimeCorrection := (NumRe * DenomRe + NumIm * DenomIm) / Power;
          CorrectedFrame := Floor(0.5 + FrameIdx + (TimeCorrection / FHopSize));
          if (CorrectedFrame < 0) or (CorrectedFrame >= FFrameCount) then
            Continue;

          ReassignedDest := FReassignedMagnitudeData +
            Int64(CorrectedFrame) * FSpectrumSize;
          ReassignedDest[CorrectedBin] := ReassignedDest[CorrectedBin] + Power;
        end;
      end;

      FFrameTimes[FrameIdx] := (FrameOffset + FWindowSize div 2) / FSampleRate;
      Inc(FrameOffset, FHopSize);
    end;

    FinalizeReassignedMagnitudes;
    end;
  finally
    Reader.Free;
    if Plan <> nil then
      fftwf_destroy_plan(Plan);
    if OutMem <> nil then
      FftwfRelease(OutMem);
    if InMem <> nil then
      FftwfRelease(InMem);
    { Not kept (eager mode, or a failure before the lazy branch took it): give the reference back. }
    if Source <> nil then
      SharedSamplesRelease(FSamplesKey);
    fftwf_cleanup;
  end;
end;

destructor TFftwAnalysis.Destroy;
begin
  if FLazy then
  begin
    { FMagnitudeData/FPhaseData/FUnwrappedPhaseData/FEacData are biased pointers into the
      transient range buffers (not separately owned) -- free the buffers instead. }
    ClearRange;
    if FSource <> nil then
      SharedSamplesRelease(FSamplesKey);
    FSource := nil;
  end
  else
  begin
    if FReassignedMagnitudeData <> nil then
      FreeMem(FReassignedMagnitudeData);
    if FUnwrappedPhaseData <> nil then
      FreeMem(FUnwrappedPhaseData);
    if FPhaseData <> nil then
      FreeMem(FPhaseData);
    if FMagnitudeData <> nil then
      FreeMem(FMagnitudeData);
    FReassignedMagnitudeData := nil;
    FUnwrappedPhaseData := nil;
    FPhaseData := nil;
    FMagnitudeData := nil;
  end;
  SetLength(FFrameTimes, 0);
  inherited Destroy;
end;

function TFftwAnalysis.PatchSamples(const APatchPath: string;
  ADestStartSample: Int64; const ATargetKey: string): Int64;
var
  PatchInfo: TWavInfo;
  PatchSampleCount: Int64;
  PatchBuf: PSingle;

  { wav-memory-map WMM1.2 (WMM-D3): a writable source of the same samples as ASource — the patched
    version of a mapped channel is an overlay on the same mapping (no copy of the channel), of an
    overlay its clone (copies of the patches only), of a decoded copy a copy (the old path: a user's
    file, not mapped). }
  function WritableDuplicate(ASource: TSampleSource): TSampleSource;
  begin
    if ASource is TMappedSampleSource then
      Result := TOverlaySampleSource.Create(TMappedSampleSource(ASource).Map,
        TMappedSampleSource(ASource).Channel)
    else if ASource is TOverlaySampleSource then
      Result := TOverlaySampleSource.CreateCloneOf(TOverlaySampleSource(ASource))
    else
      Result := TCopySampleSource.CreateCopyOf(ASource);
  end;

  { SWR-D13: make FSource a source this analysis may write as version TargetKey (see the interface). }
  procedure TakeSamplesForWrite;
  var
    TargetKey: string;
    Idx: Integer;
    Dup: TSampleSource;
  begin
    TargetKey := ATargetKey;
    if TargetKey = '' then
      TargetKey := PrivateSamplesKey;
    { Cases 1 and 2 meet a TargetKey entry, and only cases 3 and 4 below make one — always a copy
      or an overlay, never the bare mapping (checked after the call). }
    if FSamplesKey = TargetKey then
      Exit; { 1 }
    Idx := SharedSamplesIndex(TargetKey);
    if Idx >= 0 then
    begin
      { 2: a copy of exactly this version already exists. A different length would mean the key
        lies about the content — refuse, the host falls back to a full open. }
      if GSharedSamples[Idx].Source.SampleCount <> FSampleCount then
        raise Exception.CreateFmt(
          'patch-analysis: samples %s hold %d samples, the analysis %d',
          [TargetKey, GSharedSamples[Idx].Source.SampleCount, FSampleCount]);
      Inc(GSharedSamples[Idx].RefCount);
      Dup := GSharedSamples[Idx].Source;
      SharedSamplesRelease(FSamplesKey);
      FSource := Dup;
      FSamplesKey := TargetKey;
      Exit;
    end;
    Idx := SharedSamplesIndex(FSamplesKey);
    if Idx < 0 then
      raise Exception.CreateFmt('patch-analysis: samples %s are not registered', [FSamplesKey]);
    if GSharedSamples[Idx].RefCount = 1 then
    begin
      { 3. The sole holder: a copy or an overlay is written in place; the bare mapping is swapped for
        an overlay on it (safe — no other analysis points at this source). }
      if GSharedSamples[Idx].Source is TMappedSampleSource then
      begin
        Dup := WritableDuplicate(GSharedSamples[Idx].Source);
        GSharedSamples[Idx].Source.Free;
        GSharedSamples[Idx].Source := Dup;
      end;
      FSource := GSharedSamples[Idx].Source;
      GSharedSamples[Idx].Key := TargetKey;
      FSamplesKey := TargetKey;
      Exit;
    end;
    { 4 }
    Dup := WritableDuplicate(FSource);
    SharedSamplesAdd(TargetKey, Dup);
    SharedSamplesRelease(FSamplesKey);
    FSource := Dup;
    FSamplesKey := TargetKey;
  end;

begin
  Result := 0;
  if not FLazy then
    raise Exception.Create('patch-analysis: this analysis keeps no samples (eager mode)');
  if FSource = nil then
    raise Exception.Create('patch-analysis: analysis has no decoded samples');
  if ADestStartSample < 0 then
    raise Exception.Create('patch-analysis: destination start must be >= 0');

  PatchBuf := AudioLoadChannel(APatchPath, FChannelIdx, PatchInfo, PatchSampleCount);
  if PatchBuf = nil then
    raise Exception.Create('patch-analysis: failed to load the patch audio');
  try
    { A patch rendered with different settings would splice foreign audio into the middle of
      the file and be visible as a discontinuity rather than as an error. Refuse instead. }
    if PatchInfo.SampleRate <> FSampleRate then
      raise Exception.CreateFmt(
        'patch-analysis: sample rate %d does not match the analysis (%d)',
        [PatchInfo.SampleRate, FSampleRate]);
    if PatchInfo.Channels <> FChannels then
      raise Exception.CreateFmt(
        'patch-analysis: channel count %d does not match the analysis (%d)',
        [PatchInfo.Channels, FChannels]);
    if ADestStartSample + PatchSampleCount > FSampleCount then
      raise Exception.CreateFmt(
        'patch-analysis: patch [%d, %d) does not fit the analysis (%d samples)',
        [ADestStartSample, ADestStartSample + PatchSampleCount, FSampleCount]);

    TakeSamplesForWrite;
    if FSource is TCopySampleSource then
    begin
      if PatchSampleCount > 0 then
        Move(PatchBuf^, (TCopySampleSource(FSource).Samples + ADestStartSample)^,
          PatchSampleCount * SizeOf(Single));
    end
    else if FSource is TOverlaySampleSource then
    begin
      if PatchSampleCount > High(Integer) then
        raise Exception.CreateFmt('patch-analysis: patch of %d samples is too long', [PatchSampleCount]);
      TOverlaySampleSource(FSource).AddPatch(ADestStartSample, Integer(PatchSampleCount), PatchBuf);
    end
    else
      raise Exception.CreateFmt('patch-analysis: samples %s are not writable', [FSamplesKey]);
    Result := PatchSampleCount;
  finally
    FreeMem(PatchBuf);
  end;

  { Whatever was computed from the old samples is now wrong; the next EnsureRange rebuilds it. }
  ClearRange;
end;

procedure TFftwAnalysis.FreeRangeBuffers;
begin
  if FRangeMag <> nil then
    FreeMem(FRangeMag);
  if FRangePhase <> nil then
    FreeMem(FRangePhase);
  if FRangeUph <> nil then
    FreeMem(FRangeUph);
  if FRangeEac <> nil then
    FreeMem(FRangeEac);
  FRangeMag := nil;
  FRangePhase := nil;
  FRangeUph := nil;
  FRangeEac := nil;
  FRangeCapacity := 0;
  FRangeStart := -1;
  FRangeCount := 0;
  { biased pointers no longer valid }
  FMagnitudeData := nil;
  FPhaseData := nil;
  FUnwrappedPhaseData := nil;
  FEacData := nil;
end;

{ Room for AFrames rows in every buffer the data mode needs; what was computed before is dropped
  when the buffers have to grow. }
procedure TFftwAnalysis.ReserveRange(AFrames: Integer);
var
  Bytes: Int64;
begin
  if (FRangeMag <> nil) and (AFrames <= FRangeCapacity) then
  begin
    { the rows are about to be overwritten: nothing is covered until the caller says so }
    FRangeStart := -1;
    FRangeCount := 0;
    Exit;
  end;
  FreeRangeBuffers;
  Bytes := Int64(AFrames) * FSpectrumSize * SizeOf(Single);
  FRangeMag := GetMem(Bytes);
  if FNeedPhase then
  begin
    FRangePhase := GetMem(Bytes);
    FRangeUph := GetMem(Bytes);
  end;
  if FConfig.DataMode = admPitchEAC then
    FRangeEac := GetMem(Bytes);
  FRangeCapacity := AFrames;
end;

procedure TFftwAnalysis.ClearRange;
begin
  if not FLazy then
    Exit;
  FreeRangeBuffers;
end;

procedure TFftwAnalysis.EnsureRange(AStart, ACount: Integer);
var
  Bias: Int64;
begin
  if not FLazy then
    Exit;
  if ACount <= 0 then
    Exit;
  if AStart < 0 then
    AStart := 0;
  if AStart >= FFrameCount then
    Exit;
  if AStart + ACount > FFrameCount then
    ACount := FFrameCount - AStart;
  if ACount <= 0 then
    Exit;

  { Already covered by the current range? }
  if (FRangeMag <> nil) and (AStart >= FRangeStart) and
     (AStart + ACount <= FRangeStart + FRangeCount) then
    Exit;

  ReserveRange(ACount);
  ComputeStandardStftParallel(Self, FSource, @FWindowLut[0], FNeedPhase,
    FRangeMag, FRangePhase, FRangeUph, FRangeEac, AStart, ACount);
  FRangeStart := AStart;
  FRangeCount := ACount;

  { Bias so absolute-frame readers (MagnitudeAt/PhaseAt/... + point/area/tile) index
    into the range buffer: FMagnitudeData[frame*spec+bin] == FRangeMag[(frame-AStart)*spec+bin]. }
  Bias := Int64(AStart) * FSpectrumSize;
  FMagnitudeData := FRangeMag - Bias;
  if FNeedPhase then
  begin
    FPhaseData := FRangePhase - Bias;
    FUnwrappedPhaseData := FRangeUph - Bias;
  end;
  if FRangeEac <> nil then
    FEacData := FRangeEac - Bias;
end;

function TFftwAnalysis.EnsureColumns(ABaseFrame, AStride, AColumns: Integer): Integer;
begin
  Result := 0;
  if not FLazy then
    Exit;
  if AStride < 1 then AStride := 1;
  if AColumns <= 0 then
    Exit;
  if ABaseFrame < 0 then
    ABaseFrame := 0;
  if ABaseFrame >= FFrameCount then
    Exit;
  { Clamp so the last column's frame (ABaseFrame + (AColumns-1)*AStride) stays in range. }
  if ABaseFrame + Int64(AColumns - 1) * AStride > FFrameCount - 1 then
    AColumns := ((FFrameCount - 1 - ABaseFrame) div AStride) + 1;
  if AColumns <= 0 then
    Exit;

  ReserveRange(AColumns);
  ComputeStandardStftParallel(Self, FSource, @FWindowLut[0], FNeedPhase,
    FRangeMag, FRangePhase, FRangeUph, FRangeEac, ABaseFrame, AColumns, AStride);

  { Present the decimated columns as contiguous frames 0..AColumns-1 (bias 0), so tile
    readers (InterpolatedDataValueAtFrequency(col, ...)) index the emitted columns. }
  FRangeStart := 0;
  FRangeCount := AColumns;
  FMagnitudeData := FRangeMag;
  if FNeedPhase then
  begin
    FPhaseData := FRangePhase;
    FUnwrappedPhaseData := FRangeUph;
  end;
  if FRangeEac <> nil then
    FEacData := FRangeEac;
  Result := AColumns;
end;

function TFftwAnalysis.EnsureColumnsMaxPooled(ABaseFrame, ASubStride,
  AGroups, AGroupSize: Integer): Integer;
var
  ActualSub, G, S, J, SrcIdx: Integer;
  V: Single;
  OutRow, InRow: PSingle;
begin
  Result := 0;
  if AGroupSize < 1 then
    AGroupSize := 1;
  { Pooling is magnitude-only (max of phase is meaningless); phase/uphase and pitch (whose EAC
    rows are not pooled here) fall back to one column per group. }
  if (AGroupSize = 1) or FNeedPhase or (FConfig.DataMode = admPitchEAC) then
  begin
    Result := EnsureColumns(ABaseFrame, ASubStride, AGroups);
    Exit;
  end;

  ActualSub := EnsureColumns(ABaseFrame, ASubStride, AGroups * AGroupSize);
  if ActualSub < 1 then
    Exit;

  { Max-pool each group of AGroupSize consecutive sub-columns into column G, in place at
    the front of FRangeMag. Output slot G (<= G*AGroupSize) is only read as an input by an
    earlier group (already processed), so the forward in-place pass is safe. }
  for G := 0 to AGroups - 1 do
  begin
    if G * AGroupSize >= ActualSub then
      Break;
    OutRow := FRangeMag + Int64(G) * FSpectrumSize;
    InRow := FRangeMag + Int64(G * AGroupSize) * FSpectrumSize;
    if OutRow <> InRow then
      Move(InRow^, OutRow^, FSpectrumSize * SizeOf(Single));
    for J := 1 to AGroupSize - 1 do
    begin
      SrcIdx := G * AGroupSize + J;
      if SrcIdx >= ActualSub then
        Break;
      InRow := FRangeMag + Int64(SrcIdx) * FSpectrumSize;
      for S := 0 to FSpectrumSize - 1 do
      begin
        V := InRow[S];
        if V > OutRow[S] then
          OutRow[S] := V;
      end;
    end;
    Inc(Result);
  end;

  { Present the pooled columns as contiguous frames 0..Result-1 (bias 0). }
  FRangeStart := 0;
  FRangeCount := Result;
  FMagnitudeData := FRangeMag;
end;

procedure TFftwAnalysis.GetTileBounds(var AFrameStart, AFrameCount, ABinStart,
  ABinCount: Integer);
begin
  if FFrameCount <= 0 then
    raise Exception.Create('FFTW analysis: no frames available');

  AFrameStart := ClampInt(AFrameStart, 0, FFrameCount - 1);
  if AFrameCount <= 0 then
    AFrameCount := 1;
  if AFrameStart + AFrameCount > FFrameCount then
    AFrameCount := FFrameCount - AFrameStart;

  if (ABinStart < 0) or (ABinCount <= 0) then
    DefaultViewBins(ABinStart, ABinCount);

  ABinStart := ClampInt(ABinStart, 0, FSpectrumSize - 1);
  if ABinStart + ABinCount > FSpectrumSize then
    ABinCount := FSpectrumSize - ABinStart;
end;

function TFftwAnalysis.IsMapped: Boolean;
begin
  Result := (FSource <> nil) and FSource.IsMapped;
end;

function TFftwAnalysis.FrameTime(AFrameIndex: Integer): Single;
begin
  Result := FFrameTimes[AFrameIndex];
end;

function TFftwAnalysis.FrameIndexAtTime(ATimeSec: Single): Integer;
begin
  Result := FrameIndexFromTime(ATimeSec);
end;

procedure TFftwAnalysis.ComputePeaks(AStartSample, AEndSample: Int64; ABuckets: Integer;
  out AMin, AMax, ARms: TFftwSingleArray);
const
  PEAK_CHUNK = 65536;
var
  b, k, n: Integer;
  i, fromI, toI, cnt, s, e, total: Int64;
  mn, mx, v: Single;
  sumSq: Double;
  Reader: TSampleBlockReader;
  P: PSingle;
begin
  AMin := nil; AMax := nil; ARms := nil;
  { Peaks come from the raw channel (lazy modes keep FSource). }
  if (not FLazy) or (FSource = nil) or (ABuckets <= 0) then Exit;
  s := AStartSample;
  if s < 0 then s := 0;
  if s > FSampleCount then s := FSampleCount;
  e := AEndSample;
  if e < s then e := s;
  if e > FSampleCount then e := FSampleCount;
  total := e - s;
  if total <= 0 then Exit;

  SetLength(AMin, ABuckets);
  SetLength(AMax, ABuckets);
  SetLength(ARms, ABuckets);
  { WMM-D2: one sequential pass through a reader, chunk by chunk, in the same order as before. }
  Reader := TSampleBlockReader.Create(FSource);
  try
    for b := 0 to ABuckets - 1 do
    begin
      fromI := s + (Int64(b) * total) div ABuckets;
      toI := s + (Int64(b + 1) * total) div ABuckets;
      mn := 1.0e30; mx := -1.0e30; sumSq := 0; cnt := 0;
      i := fromI;
      while i < toI do
      begin
        n := PEAK_CHUNK;
        if i + n > toI then
          n := Integer(toI - i);
        P := Reader.Window(i, n, e);
        for k := 0 to n - 1 do
        begin
          v := P[k];
          if v < mn then mn := v;
          if v > mx then mx := v;
          sumSq := sumSq + Double(v) * v;
        end;
        Inc(cnt, n);
        Inc(i, n);
      end;
      if cnt = 0 then
      begin
        { more buckets than samples -> nearest-sample fallback (fromI < e <= FSampleCount) }
        v := Reader.Window(fromI, 1, e)^;
        AMin[b] := v; AMax[b] := v; ARms[b] := Abs(v);
      end
      else
      begin
        AMin[b] := mn; AMax[b] := mx; ARms[b] := Sqrt(sumSq / cnt);
      end;
    end;
  finally
    Reader.Free;
  end;
end;

function TFftwAnalysis.BinHz(ABinIndex: Integer): Single;
begin
  Result := ABinIndex * (FSampleRate / FFftLength);
end;

function TFftwAnalysis.DataValueAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  case FConfig.DataMode of
    admReassignment:
      Result := ReassignedMagnitudeAt(AFrameIndex, ABinIndex);
    admPhase:
      Result := PhaseAt(AFrameIndex, ABinIndex);
    admUnwrappedPhase:
      Result := UnwrappedPhaseAt(AFrameIndex, ABinIndex);
    admPitchEAC:
      Result := PitchEacAt(AFrameIndex, ABinIndex);
  else
    Result := MagnitudeAt(AFrameIndex, ABinIndex);
  end;
end;

function TFftwAnalysis.MagnitudeAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  Result := BufferValueAt(FMagnitudeData, AFrameIndex, ABinIndex);
end;

function TFftwAnalysis.ReassignedMagnitudeAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  if FReassignedMagnitudeData = nil then
    Result := 0.0
  else
    Result := BufferValueAt(FReassignedMagnitudeData, AFrameIndex, ABinIndex);
end;

function TFftwAnalysis.PhaseAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  if FPhaseData = nil then
    Result := 0.0
  else
    Result := BufferValueAt(FPhaseData, AFrameIndex, ABinIndex);
end;

function TFftwAnalysis.UnwrappedPhaseAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  if FUnwrappedPhaseData = nil then
    Result := 0.0
  else
    Result := BufferValueAt(FUnwrappedPhaseData, AFrameIndex, ABinIndex);
end;

function TFftwAnalysis.PitchEacAt(AFrameIndex, ABinIndex: Integer): Single;
begin
  if FEacData = nil then
    Result := 0.0
  else
    Result := BufferValueAt(FEacData, AFrameIndex, ABinIndex);
end;

function TFftwAnalysis.InterpolatedDataValueAtFrequency(AFrameIndex: Integer;
  AFrequencyHz: Single): Single;
var
  BinPos: Double;
  LeftIndex: Integer;
  RightIndex: Integer;
  Alpha: Double;
  LeftPhase: Double;
  RightPhase: Double;
  PhaseDelta: Double;
begin
  case FConfig.DataMode of
    admMagnitude:
      Exit(InterpolatedMagnitudeAtFrequency(AFrameIndex, AFrequencyHz));
    admReassignment:
      Exit(InterpolatedBufferValueAtFrequency(FReassignedMagnitudeData, AFrameIndex,
        AFrequencyHz));
    admPitchEAC:
      begin
        if FEacData = nil then
          Exit(0.0);
        Exit(InterpolatedBufferValueAtFrequency(FEacData, AFrameIndex, AFrequencyHz));
      end;
    admUnwrappedPhase:
      Exit(InterpolatedBufferValueAtFrequency(FUnwrappedPhaseData, AFrameIndex,
        AFrequencyHz));
    admPhase:
      begin
        BinPos := ClampedBinPositionFromFrequency(AFrequencyHz);
        LeftIndex := Floor(BinPos);
        RightIndex := Ceil(BinPos);
        if LeftIndex = RightIndex then
          Exit(PhaseAt(AFrameIndex, LeftIndex));

        Alpha := BinPos - LeftIndex;
        LeftPhase := PhaseAt(AFrameIndex, LeftIndex);
        RightPhase := PhaseAt(AFrameIndex, RightIndex);
        PhaseDelta := RightPhase - LeftPhase;
        if PhaseDelta > Pi then
          PhaseDelta := PhaseDelta - (2.0 * Pi)
        else if PhaseDelta < -Pi then
          PhaseDelta := PhaseDelta + (2.0 * Pi);
        Result := WrapPhaseRadians(LeftPhase + (PhaseDelta * Alpha));
      end;
  else
    Result := InterpolatedMagnitudeAtFrequency(AFrameIndex, AFrequencyHz);
  end;
end;

function TFftwAnalysis.InterpolatedMagnitudeAtFrequency(AFrameIndex: Integer;
  AFrequencyHz: Single): Single;
begin
  Result := InterpolatedBufferValueAtFrequency(FMagnitudeData, AFrameIndex,
    AFrequencyHz);
end;

function TFftwAnalysis.PointQuery(ATimeSec, AFrequencyHz: Single): TFftwPointQuery;
begin
  Result.FrameIndex := FrameIndexFromTime(ATimeSec);
  Result.BinIndex := BinIndexFromFrequency(AFrequencyHz);
  EnsureRange(Result.FrameIndex, 1);
  Result.FrameTimeSec := FrameTime(Result.FrameIndex);
  Result.BinHz := BinHz(Result.BinIndex);
  Result.Value := DataValueAt(Result.FrameIndex, Result.BinIndex);
  Result.Magnitude := MagnitudeAt(Result.FrameIndex, Result.BinIndex);
  Result.Db := RawMagnitudeToDb(Result.Magnitude, -120.0);
  Result.DisplayDb := MagnitudeToConfiguredDisplayDb(FConfig, FSampleRate,
    FFftLength, Result.BinHz, Result.Magnitude);
  Result.Normalized := MagnitudeToConfiguredDisplayNormalized(FConfig,
    FSampleRate, FFftLength, Result.BinHz, Result.Magnitude);
  Result.Scaled := MagnitudeToConfiguredScaled(FConfig, Result.Magnitude);
  Result.Phase := PhaseAt(Result.FrameIndex, Result.BinIndex);
  Result.UnwrappedPhase := UnwrappedPhaseAt(Result.FrameIndex, Result.BinIndex);
  ClearRange;
end;

function TFftwAnalysis.AreaQuery(ATimeStartSec, ATimeEndSec,
  AFreqStartHz, AFreqEndHz: Single): TFftwAreaQuery;
var
  FrameIdx: Integer;
  BinIdx: Integer;
  SumMag: Double;
  SumValue: Double;
  MaxMag: Double;
  PeakSelector: Double;
  PeakCandidate: Double;
  Mag: Single;
  Value: Single;
begin
  if ATimeStartSec > ATimeEndSec then
  begin
    Result := AreaQuery(ATimeEndSec, ATimeStartSec, AFreqStartHz, AFreqEndHz);
    Exit;
  end;
  if AFreqStartHz > AFreqEndHz then
  begin
    Result := AreaQuery(ATimeStartSec, ATimeEndSec, AFreqEndHz, AFreqStartHz);
    Exit;
  end;

  Result.FrameStart := FrameIndexFromTime(ATimeStartSec);
  Result.FrameEnd := FrameIndexFromTime(ATimeEndSec);
  Result.BinStart := BinIndexFromFrequency(AFreqStartHz);
  Result.BinEnd := BinIndexFromFrequency(AFreqEndHz);
  EnsureRange(Result.FrameStart, Result.FrameEnd - Result.FrameStart + 1);
  Result.CellCount := 0;
  Result.MeanValue := 0.0;
  Result.MeanMagnitude := 0.0;
  Result.PeakValue := 0.0;
  Result.MaxMagnitude := 0.0;
  Result.MaxDb := -120.0;
  Result.PeakDisplayDb := MagnitudeToConfiguredDisplayDb(FConfig, FSampleRate,
    FFftLength, Result.PeakFreqHz, 0.0);
  Result.PeakNormalized := 0.0;
  Result.PeakPhase := PhaseAt(Result.FrameStart, Result.BinStart);
  Result.PeakUnwrappedPhase := UnwrappedPhaseAt(Result.FrameStart, Result.BinStart);
  Result.PeakFrameIndex := Result.FrameStart;
  Result.PeakBinIndex := Result.BinStart;
  Result.PeakTimeSec := FrameTime(Result.FrameStart);
  Result.PeakFreqHz := BinHz(Result.BinStart);

  SumMag := 0.0;
  SumValue := 0.0;
  MaxMag := -1.0;
  PeakSelector := -1.0;
  for FrameIdx := Result.FrameStart to Result.FrameEnd do
    for BinIdx := Result.BinStart to Result.BinEnd do
    begin
      Mag := MagnitudeAt(FrameIdx, BinIdx);
      Value := DataValueAt(FrameIdx, BinIdx);
      SumMag := SumMag + Mag;
      SumValue := SumValue + Value;
      Inc(Result.CellCount);
      if Mag > MaxMag then
      begin
        MaxMag := Mag;
        Result.MaxMagnitude := Mag;
        Result.MaxDb := RawMagnitudeToDb(Mag, -120.0);
      end;

      if FConfig.DataMode = admReassignment then
        PeakCandidate := Value
      else
        PeakCandidate := Mag;

      if PeakCandidate > PeakSelector then
      begin
        PeakSelector := PeakCandidate;
        Result.PeakValue := Value;
        Result.PeakFrameIndex := FrameIdx;
        Result.PeakBinIndex := BinIdx;
        Result.PeakTimeSec := FrameTime(FrameIdx);
        Result.PeakFreqHz := BinHz(BinIdx);
        Result.PeakDisplayDb := MagnitudeToConfiguredDisplayDb(FConfig,
          FSampleRate, FFftLength, Result.PeakFreqHz, Mag);
        Result.PeakNormalized := MagnitudeToConfiguredDisplayNormalized(FConfig,
          FSampleRate, FFftLength, Result.PeakFreqHz, Mag);
        Result.PeakPhase := PhaseAt(FrameIdx, BinIdx);
        Result.PeakUnwrappedPhase := UnwrappedPhaseAt(FrameIdx, BinIdx);
      end;
    end;

  if Result.CellCount > 0 then
  begin
    Result.MeanValue := SumValue / Result.CellCount;
    Result.MeanMagnitude := SumMag / Result.CellCount;
  end;
  ClearRange;
end;

end.