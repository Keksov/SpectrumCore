unit SpectrumCoreStreamingStft;
{
  Streaming, bounded-memory STFT (S4.1).

  Produces the same per-frame magnitude/phase/unwrapped-phase as the batch
  TFftwAnalysis, but reads the WAV incrementally and holds only a single window of
  samples plus one frame of output. Memory is O(window + bins), independent of the
  number of frames / file duration -- so multi-minute inputs process within a fixed
  budget.

  Kept apart from TFftwAnalysis on purpose (SSC-D7): no program uses it, it is the second opinion
  SpectrumCoreStreamTests checks the main computation against. Do not make the two share the
  framing, the magnitude normalization, the phase or the unwrap: the check would then compare the
  code with itself. What they do share it cannot see: the window table (BuildAnalysisWindowLut),
  the WAV decoding (SpectrumCoreWavReader) and FFTW itself. Nor does it cover zero-padding (always
  1 here), the pitch and the reassignment modes.

  Usage:
    S := TStreamingStft.Create(Config);
    while S.NextFrame do
      use S.CurrentFrameIndex / S.CurrentTimeSec / S.MagnitudeAt(bin) / ...
    S.Free;
}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, SpectrumCoreAnalysisConfig, SpectrumCoreWavReader, SpectrumCoreFftw3f;

type
  TStreamingStft = class
  private
    FConfig: TSpectrumAnalysisConfig;
    FFile: File;
    FInfo: TWavInfo;
    FFileOpen: Boolean;
    FWindowSize: Integer;
    FHopSize: Integer;
    FChannelIdx: Integer;
    FChannels: Integer;
    FSampleRate: LongWord;
    FSampleCount: Int64;
    FFrameCount: Integer;
    FSpectrumSize: Integer;
    FDurationSec: Single;
    FWindowLut: array of Single;
    FSampleWin: array of Single;       { current window of channel samples }
    FInterleave: array of Single;      { interleaved read scratch }
    FInMem: Pointer;
    FOutMem: Pointer;
    FPlan: TFftwfPlan;
    FMag: array of Single;
    FPhase: array of Single;
    FUnwrapped: array of Single;
    FNextFrame: Integer;
    FCurrentIndex: Integer;
    FCurrentTimeSec: Single;
    function ReadChannel(ACount: Integer; ADest: PSingle): Integer;
  public
    constructor Create(const AConfig: TSpectrumAnalysisConfig);
    destructor Destroy; override;
    function NextFrame: Boolean;
    function MagnitudeAt(ABin: Integer): Single;
    function PhaseAt(ABin: Integer): Single;
    function UnwrappedPhaseAt(ABin: Integer): Single;
    property CurrentFrameIndex: Integer read FCurrentIndex;
    property CurrentTimeSec: Single read FCurrentTimeSec;
    property FrameCount: Integer read FFrameCount;
    property SpectrumSize: Integer read FSpectrumSize;
    property SampleRate: LongWord read FSampleRate;
    property Channels: Integer read FChannels;
    property DurationSec: Single read FDurationSec;
    property WindowSize: Integer read FWindowSize;
    property HopSize: Integer read FHopSize;
  end;

implementation

uses
  Math;

constructor TStreamingStft.Create(const AConfig: TSpectrumAnalysisConfig);
var
  FrameOffset: Int64;
  InBuf: PSingle;
  OutBuf: PFftwfComplex;
begin
  inherited Create;
  if not FFTWF_BINDING_AVAILABLE then
    raise Exception.Create('streaming STFT: native static FFTW binding is not enabled');

  FConfig := AConfig;
  NormalizeSpectrumAnalysisConfig(FConfig);
  FWindowSize := FConfig.WindowSize;
  FHopSize := FConfig.HopSize;
  FChannelIdx := FConfig.ChannelIdx;
  FSpectrumSize := (FWindowSize div 2) + 1;
  FFileOpen := False;
  FInMem := nil;
  FOutMem := nil;
  FPlan := nil;

  if not WavOpen(FConfig.InputPath, FFile, FInfo) then
    raise Exception.Create('streaming STFT: could not open input');
  FFileOpen := True;
  FSampleRate := FInfo.SampleRate;
  FChannels := FInfo.Channels;
  FSampleCount := FInfo.SampleCount;
  if (FChannelIdx < 0) or (FChannelIdx >= FChannels) then
    raise Exception.CreateFmt('streaming STFT: channel %d out of range', [FChannelIdx]);
  if FSampleCount < FWindowSize then
    raise Exception.CreateFmt('streaming STFT: audio too short (%d samples)', [FSampleCount]);

  FDurationSec := FSampleCount / FSampleRate;
  FFrameCount := 0;
  FrameOffset := 0;
  while FrameOffset + FWindowSize <= FSampleCount do
  begin
    Inc(FFrameCount);
    Inc(FrameOffset, FHopSize);
  end;

  SetLength(FWindowLut, FWindowSize);
  BuildAnalysisWindowLut(FConfig.WindowFunc, FWindowSize, FWindowLut);
  SetLength(FSampleWin, FWindowSize);
  { the first frame reads a whole window; later frames read a hop }
  SetLength(FInterleave, Int64(FWindowSize) * FChannels);
  SetLength(FMag, FSpectrumSize);
  SetLength(FPhase, FSpectrumSize);
  SetLength(FUnwrapped, FSpectrumSize);

  FInMem := FftwfAlloc(FWindowSize * SizeOf(Single));
  FOutMem := FftwfAlloc(FSpectrumSize * SizeOf(TFftwfComplex));
  InBuf := PSingle(FInMem);
  OutBuf := PFftwfComplex(FOutMem);
  FPlan := fftwf_plan_dft_r2c_1d(FWindowSize, InBuf, OutBuf, FFTWF_ESTIMATE);
  if FPlan = nil then
    raise Exception.Create('streaming STFT: failed to create r2c plan');

  FNextFrame := 0;
  FCurrentIndex := -1;
  FCurrentTimeSec := 0.0;
end;

destructor TStreamingStft.Destroy;
begin
  if FPlan <> nil then fftwf_destroy_plan(FPlan);
  if FOutMem <> nil then FftwfRelease(FOutMem);
  if FInMem <> nil then FftwfRelease(FInMem);
  if FFileOpen then
  begin
    CloseFile(FFile);
    FFileOpen := False;
  end;
  { Note: fftwf_cleanup is process-global and is not called here (it would
    invalidate any other live FFTW plans). }
  inherited Destroy;
end;

function TStreamingStft.ReadChannel(ACount: Integer; ADest: PSingle): Integer;
var
  Got, i: Integer;
begin
  Got := WavReadFrames(FFile, FInfo, @FInterleave[0], ACount);
  for i := 0 to Got - 1 do
    ADest[i] := FInterleave[i * FChannels + FChannelIdx];
  Result := Got;
end;

function TStreamingStft.NextFrame: Boolean;
var
  i, BinIdx: Integer;
  InBuf: PSingle;
  OutBuf: PFftwfComplex;
  Mag, Phase: Single;
  Delta, Offset: Double;
begin
  if FNextFrame >= FFrameCount then
    Exit(False);

  InBuf := PSingle(FInMem);
  OutBuf := PFftwfComplex(FOutMem);

  if FNextFrame = 0 then
  begin
    if ReadChannel(FWindowSize, @FSampleWin[0]) < FWindowSize then
      Exit(False);
  end
  else
  begin
    { slide left by hop, read hop new channel samples into the tail }
    for i := 0 to FWindowSize - FHopSize - 1 do
      FSampleWin[i] := FSampleWin[i + FHopSize];
    if ReadChannel(FHopSize, @FSampleWin[FWindowSize - FHopSize]) < FHopSize then
      Exit(False);
  end;

  for i := 0 to FWindowSize - 1 do
    InBuf[i] := FSampleWin[i] * FWindowLut[i];
  fftwf_execute(FPlan);

  for BinIdx := 0 to FSpectrumSize - 1 do
  begin
    Mag := Sqrt(OutBuf[BinIdx].Re * OutBuf[BinIdx].Re + OutBuf[BinIdx].Im * OutBuf[BinIdx].Im);
    Phase := ArcTan2(OutBuf[BinIdx].Im, OutBuf[BinIdx].Re);
    if (BinIdx = 0) or (BinIdx = FSpectrumSize - 1) then
      FMag[BinIdx] := Mag / FWindowSize
    else
      FMag[BinIdx] := Mag * 2.0 / FWindowSize;
    FPhase[BinIdx] := Phase;
    FUnwrapped[BinIdx] := Phase;
  end;

  { frequency-axis phase unwrap (within the frame) }
  Offset := 0.0;
  for BinIdx := 1 to FSpectrumSize - 1 do
  begin
    Delta := FPhase[BinIdx] - FPhase[BinIdx - 1];
    if Delta > Pi then Offset := Offset - (2.0 * Pi)
    else if Delta < -Pi then Offset := Offset + (2.0 * Pi);
    FUnwrapped[BinIdx] := FPhase[BinIdx] + Offset;
  end;

  FCurrentTimeSec := (Int64(FNextFrame) * FHopSize + FWindowSize div 2) / FSampleRate;
  FCurrentIndex := FNextFrame;
  Inc(FNextFrame);
  Result := True;
end;

function TStreamingStft.MagnitudeAt(ABin: Integer): Single;
begin
  Result := FMag[ABin];
end;

function TStreamingStft.PhaseAt(ABin: Integer): Single;
begin
  Result := FPhase[ABin];
end;

function TStreamingStft.UnwrappedPhaseAt(ABin: Integer): Single;
begin
  Result := FUnwrapped[ABin];
end;

end.
