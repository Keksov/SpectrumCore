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
  SysUtils, SpectrumCoreAnalysisConfig;

type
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
  public
    constructor Create(const AConfig: TSpectrumAnalysisConfig);
    destructor Destroy; override;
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
  end;

implementation

uses
  Classes,
  Math,
  SpectrumCoreWavReader,
  SpectrumCoreAudioReader,
  SpectrumCoreFftw3f,
  SpectrumCorePitchEac;

type
  { SF6.3 (opt B): one worker thread computes the standard STFT (magnitude, and
    phase/uphase when needed) for a contiguous frame range. Frames are independent
    (disjoint output rows), so this parallelizes cleanly; each worker owns its own
    FFTW plan + in/out buffers. Reassignment (scatter writes to arbitrary frames)
    stays serial and is not routed here. }
  TStftFrameWorker = class(TThread)
  public
    Analysis: TFftwAnalysis;
    Samples: PSingle;
    Window: PSingle;
    Plan: TFftwfPlan;
    InBuf: PSingle;
    OutBuf: PFftwfComplex;
    StartFrame: Integer;
    EndFrame: Integer;
    NeedPhase: Boolean;
    ErrorMsg: string;
    procedure Execute; override;
  end;

procedure TStftFrameWorker.Execute;
var
  A: TFftwAnalysis;
  FrameIdx, Index, BinIdx, PadLeft, WinSize, SpecSize, Hop: Integer;
  FrameOffset: Int64;
  Mag, Phase: Single;
  MagnitudeDest, PhaseDest, UnwrappedPhaseDest: PSingle;
begin
  ErrorMsg := '';
  try
    A := Analysis;
    WinSize := A.FWindowSize;
    SpecSize := A.FSpectrumSize;
    Hop := A.FHopSize;
    PadLeft := (A.FFftLength - WinSize) div 2;
    { The padding region stays zero; only the centered window region is overwritten. }
    FillChar(InBuf^, A.FFftLength * SizeOf(Single), 0);
    for FrameIdx := StartFrame to EndFrame - 1 do
    begin
      FrameOffset := Int64(FrameIdx) * Hop;
      for Index := 0 to WinSize - 1 do
        InBuf[PadLeft + Index] := Samples[FrameOffset + Index] * Window[Index];
      fftwf_execute(Plan);
      MagnitudeDest := A.FMagnitudeData + Int64(FrameIdx) * SpecSize;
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
        PhaseDest := A.FPhaseData + Int64(FrameIdx) * SpecSize;
        UnwrappedPhaseDest := A.FUnwrappedPhaseData + Int64(FrameIdx) * SpecSize;
        for BinIdx := 0 to SpecSize - 1 do
        begin
          Phase := ArcTan2(OutBuf[BinIdx].Im, OutBuf[BinIdx].Re);
          PhaseDest[BinIdx] := Phase;
          UnwrappedPhaseDest[BinIdx] := Phase;
        end;
        A.UnwrapFramePhases(PhaseDest, UnwrappedPhaseDest);
      end;
      A.FFrameTimes[FrameIdx] := (FrameOffset + WinSize div 2) / A.FSampleRate;
    end;
  except
    on E: Exception do
      ErrorMsg := E.Message;
  end;
end;

{ Split the independent per-frame STFT across worker threads. Plans are created in
  the calling (main) thread because FFTW planning is not thread-safe; execution on
  distinct plans/buffers is. }
procedure ComputeStandardStftParallel(A: TFftwAnalysis; ASamples, AWindow: PSingle;
  ANeedPhase: Boolean);
var
  NumThreads, I, Chunk, StartF: Integer;
  Workers: array of TStftFrameWorker;
  Plans: array of TFftwfPlan;
  InMems, OutMems: array of Pointer;
  Err: string;
begin
  NumThreads := TThread.ProcessorCount;
  if NumThreads < 1 then NumThreads := 1;
  if NumThreads > 32 then NumThreads := 32;
  if NumThreads > A.FFrameCount then NumThreads := A.FFrameCount;
  if NumThreads < 1 then NumThreads := 1;

  SetLength(Workers, NumThreads);
  SetLength(Plans, NumThreads);
  SetLength(InMems, NumThreads);
  SetLength(OutMems, NumThreads);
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
    end;

    Chunk := (A.FFrameCount + NumThreads - 1) div NumThreads;
    StartF := 0;
    for I := 0 to NumThreads - 1 do
    begin
      Workers[I] := TStftFrameWorker.Create(True);
      Workers[I].FreeOnTerminate := False;
      Workers[I].Analysis := A;
      Workers[I].Samples := ASamples;
      Workers[I].Window := AWindow;
      Workers[I].Plan := Plans[I];
      Workers[I].InBuf := PSingle(InMems[I]);
      Workers[I].OutBuf := PFftwfComplex(OutMems[I]);
      Workers[I].NeedPhase := ANeedPhase;
      Workers[I].StartFrame := StartF;
      if StartF + Chunk > A.FFrameCount then
        Workers[I].EndFrame := A.FFrameCount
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
  Approx := AFrequencyHz / (FSampleRate / FWindowSize);
  Result := ClampInt(Round(Approx), 0, FSpectrumSize - 1);
end;

function TFftwAnalysis.ClampedBinPositionFromFrequency(AFrequencyHz: Single): Double;
begin
  Result := AFrequencyHz / (FSampleRate / FWindowSize);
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
      DerivativeValue := 0.0;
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
    FWindowSize, ABinStart, ABinCount);
end;

constructor TFftwAnalysis.Create(const AConfig: TSpectrumAnalysisConfig);
var
  WavInfo: TWavInfo;
  Samples: PSingle;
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
  Eac: TPitchEac;
  EacDest: PSingle;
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

  Samples := nil;
  InMem := nil;
  OutMem := nil;
  Plan := nil;

  try
    Samples := AudioLoadChannel(FInputPath, FChannelIdx, WavInfo, FSampleCount);
    if Samples = nil then
      raise Exception.Create('FFTW analysis: failed to load audio samples');
    if FSampleCount < FWindowSize then
      raise Exception.CreateFmt('FFTW analysis: audio too short (%d samples)', [FSampleCount]);

    FSampleRate := WavInfo.SampleRate;
    FChannels := WavInfo.Channels;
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

    FMagnitudeData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
    ReassignmentMode := FConfig.DataMode = admReassignment;
    { Phase + unwrapped-phase are only read for the phase / uphase display modes.
      For magnitude / reassignment / pitch (the common case) skip their ~350M ArcTan2
      + per-frame unwrap + two full-file matrices -- the dominant open-analysis cost. }
    NeedPhase := (FConfig.DataMode = admPhase) or (FConfig.DataMode = admUnwrappedPhase);
    if ReassignmentMode then
    begin
      FReassignedMagnitudeData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
      FillChar(FReassignedMagnitudeData^,
        Int64(FFrameCount) * FSpectrumSize * SizeOf(Single), 0);
    end;
    if NeedPhase then
    begin
      FPhaseData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
      FUnwrappedPhaseData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
    end;
    SetLength(FFrameTimes, FFrameCount);

    SetLength(Window, FWindowSize);
    BuildAnalysisWindowLut(FConfig.WindowFunc, FWindowSize, Window);
    if ReassignmentMode then
    begin
      SetLength(TimeWindow, FWindowSize);
      SetLength(DerivativeWindow, FWindowSize);
      BuildReassignmentWindows(Window, TimeWindow, DerivativeWindow);
      SetLength(SpectrumBins, FSpectrumSize);
      SetLength(DerivativeBins, FSpectrumSize);
      SetLength(TimeBins, FSpectrumSize);
    end;
    Epsilon := 1e-16;

    if not ReassignmentMode then
    begin
      { Opt B: standard STFT (magnitude + optional phase) parallelized across threads. }
      ComputeStandardStftParallel(Self, Samples, @Window[0], NeedPhase);
    end
    else
    begin
    InMem := FftwfAlloc(FFftLength * SizeOf(Single));
    OutMem := FftwfAlloc(FSpectrumSize * SizeOf(TFftwfComplex));
    InBuf := PSingle(InMem);
    OutBuf := PFftwfComplex(OutMem);

    Plan := fftwf_plan_dft_r2c_1d(FFftLength, InBuf, OutBuf, FFTWF_ESTIMATE);
    if Plan = nil then
      raise Exception.Create('FFTW analysis: failed to create r2c plan');

    { Zero-padding: the windowed FWindowSize samples sit centered inside the
      FFftLength FFT buffer; the padding stays zero (written once here, never
      overwritten by the per-frame window region). }
    PadLeft := (FFftLength - FWindowSize) div 2;
    FillChar(InBuf^, FFftLength * SizeOf(Single), 0);

    FrameOffset := 0;
    for FrameIdx := 0 to FFrameCount - 1 do
    begin
      for Index := 0 to FWindowSize - 1 do
        InBuf[PadLeft + Index] := Samples[FrameOffset + Index] * Window[Index];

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
          InBuf[PadLeft + Index] := Samples[FrameOffset + Index] * DerivativeWindow[Index];
        fftwf_execute(Plan);
        Move(OutBuf^, DerivativeBins[0], FSpectrumSize * SizeOf(TFftwfComplex));

        for Index := 0 to FWindowSize - 1 do
          InBuf[PadLeft + Index] := Samples[FrameOffset + Index] * TimeWindow[Index];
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

    { Pitch (EAC): a separate pass over the (still-loaded) samples; one EAC spectrum
      per frame, half = windowSize/2 values, stored on the canonical bin axis. }
    if FConfig.DataMode = admPitchEAC then
    begin
      FEacData := GetMem(Int64(FFrameCount) * FSpectrumSize * SizeOf(Single));
      Eac := TPitchEac.Create(FWindowSize, FConfig.WindowFunc);
      try
        for FrameIdx := 0 to FFrameCount - 1 do
        begin
          FrameOffset := Int64(FrameIdx) * FHopSize;
          EacDest := FEacData + Int64(FrameIdx) * FSpectrumSize;
          Eac.ComputeFrame(Samples + FrameOffset, EacDest);
          EacDest[FSpectrumSize - 1] := 0.0;  { Nyquist bin (half) not produced by EAC }
        end;
      finally
        Eac.Free;
      end;
    end;
  finally
    if Plan <> nil then
      fftwf_destroy_plan(Plan);
    if OutMem <> nil then
      FftwfRelease(OutMem);
    if InMem <> nil then
      FftwfRelease(InMem);
    if Samples <> nil then
      FreeMem(Samples);
    fftwf_cleanup;
  end;
end;

destructor TFftwAnalysis.Destroy;
begin
  if FReassignedMagnitudeData <> nil then
    FreeMem(FReassignedMagnitudeData);
  if FUnwrappedPhaseData <> nil then
    FreeMem(FUnwrappedPhaseData);
  if FPhaseData <> nil then
    FreeMem(FPhaseData);
  if FMagnitudeData <> nil then
    FreeMem(FMagnitudeData);
  if FEacData <> nil then
    FreeMem(FEacData);
  FReassignedMagnitudeData := nil;
  FUnwrappedPhaseData := nil;
  FPhaseData := nil;
  FMagnitudeData := nil;
  FEacData := nil;
  SetLength(FFrameTimes, 0);
  inherited Destroy;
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

function TFftwAnalysis.FrameTime(AFrameIndex: Integer): Single;
begin
  Result := FFrameTimes[AFrameIndex];
end;

function TFftwAnalysis.FrameIndexAtTime(ATimeSec: Single): Integer;
begin
  Result := FrameIndexFromTime(ATimeSec);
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
  Result.FrameTimeSec := FrameTime(Result.FrameIndex);
  Result.BinHz := BinHz(Result.BinIndex);
  Result.Value := DataValueAt(Result.FrameIndex, Result.BinIndex);
  Result.Magnitude := MagnitudeAt(Result.FrameIndex, Result.BinIndex);
  Result.Db := RawMagnitudeToDb(Result.Magnitude, -120.0);
  Result.DisplayDb := MagnitudeToConfiguredDisplayDb(FConfig, FSampleRate,
    FWindowSize, Result.BinHz, Result.Magnitude);
  Result.Normalized := MagnitudeToConfiguredDisplayNormalized(FConfig,
    FSampleRate, FWindowSize, Result.BinHz, Result.Magnitude);
  Result.Scaled := MagnitudeToConfiguredScaled(FConfig, Result.Magnitude);
  Result.Phase := PhaseAt(Result.FrameIndex, Result.BinIndex);
  Result.UnwrappedPhase := UnwrappedPhaseAt(Result.FrameIndex, Result.BinIndex);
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
  Result.CellCount := 0;
  Result.MeanValue := 0.0;
  Result.MeanMagnitude := 0.0;
  Result.PeakValue := 0.0;
  Result.MaxMagnitude := 0.0;
  Result.MaxDb := -120.0;
  Result.PeakDisplayDb := MagnitudeToConfiguredDisplayDb(FConfig, FSampleRate,
    FWindowSize, Result.PeakFreqHz, 0.0);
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
          FSampleRate, FWindowSize, Result.PeakFreqHz, Mag);
        Result.PeakNormalized := MagnitudeToConfiguredDisplayNormalized(FConfig,
          FSampleRate, FWindowSize, Result.PeakFreqHz, Mag);
        Result.PeakPhase := PhaseAt(FrameIdx, BinIdx);
        Result.PeakUnwrappedPhase := UnwrappedPhaseAt(FrameIdx, BinIdx);
      end;
    end;

  if Result.CellCount > 0 then
  begin
    Result.MeanValue := SumValue / Result.CellCount;
    Result.MeanMagnitude := SumMag / Result.CellCount;
  end;
end;

end.