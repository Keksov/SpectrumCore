program SpectrumCoreStreamTests;
{
  S4.1 integration test (FFTW-linked): the streaming STFT must produce exactly the
  same frames as the batch TFftwAnalysis.

  Usage: SpectrumCoreStreamTests.exe <fixture.wav>
  Exit 0 = all pass; 1 = failure; 2 = bad usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Math,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreFftwAnalysis,
  SpectrumCoreStreamingStft,
  SpectrumCorePitchEac;

var
  Failures: Integer = 0;
  Total: Integer = 0;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  Inc(Total);
  if ACondition then
    WriteLn('  ok:   ', AMessage)
  else
  begin
    WriteLn('  FAIL: ', AMessage);
    Inc(Failures);
  end;
end;

{ EAC peak: build a windowSize frame from the given tones, run the EAC core, and
  return the mapped frequency of the dominant peak within a sane pitch band. Index
  j maps to lag L = half-1-j, frequency = sampleRate / L. }
function PeakMagFreqHz(A: TFftwAnalysis; AFrame: Integer): Double;
var
  i, bestI: Integer;
  bestV, m: Double;
begin
  { F-0054: the analysis is lazy — the frame must be ensured before MagnitudeAt. }
  A.EnsureRange(AFrame, 1);
  bestI := 0; bestV := -1.0;
  for i := 0 to A.SpectrumSize - 1 do
  begin
    m := A.MagnitudeAt(AFrame, i);
    if m > bestV then begin bestV := m; bestI := i; end;
  end;
  Result := A.BinHz(bestI);
end;

{ EAC peak: build a windowSize frame from the given tones, run the EAC core, and
  return the mapped frequency of the dominant peak within a sane pitch band. Index
  j maps to lag L = half-1-j, frequency = sampleRate / L. }
function EacPeakFreqHz(const AFreqs: array of Double; AWindowSize: Integer;
  ASampleRate: Double): Double;
var
  Eac: TPitchEac;
  Sig, OutV: array of Single;
  i, t, half, L, bestJ: Integer;
  s, bestV, f: Double;
begin
  SetLength(Sig, AWindowSize);
  for i := 0 to AWindowSize - 1 do
  begin
    s := 0.0;
    for t := 0 to High(AFreqs) do
      s := s + Sin(2 * Pi * AFreqs[t] * i / ASampleRate);
    Sig[i] := s / (High(AFreqs) + 1);
  end;

  Eac := TPitchEac.Create(AWindowSize, awfHann);
  try
    half := Eac.HalfBins;
    SetLength(OutV, half);
    Eac.ComputeFrame(@Sig[0], @OutV[0]);
    bestJ := -1; bestV := -1e30;
    for i := 0 to half - 1 do
    begin
      L := half - 1 - i;
      if L < 1 then Continue;
      f := ASampleRate / L;
      if (f < 50.0) or (f > 5000.0) then Continue;
      if OutV[i] > bestV then begin bestV := OutV[i]; bestJ := i; end;
    end;
    if bestJ < 0 then Exit(0.0);
    Result := ASampleRate / (half - 1 - bestJ);
  finally
    Eac.Free;
  end;
end;

var
  Path: string;
  Cfg: TSpectrumAnalysisConfig;
  Batch: TFftwAnalysis;
  Stream: TStreamingStft;
  k, b: Integer;
  d, MaxMag, MaxPhase, MaxUph, MaxTime: Double;
  EacSine, EacMulti: Double;
  ZpCfg: TSpectrumAnalysisConfig;
  ZpA1, ZpA2: TFftwAnalysis;
  ZpHz1, ZpHz2: Double;
begin
  if ParamCount < 1 then
  begin
    WriteLn(StdErr, 'usage: SpectrumCoreStreamTests <fixture.wav> [streamonly]');
    Halt(2);
  end;
  Path := ParamStr(1);

  Cfg := DefaultSpectrumAnalysisConfig;
  Cfg.InputPath := Path;
  Cfg.WindowSize := 1024;
  Cfg.HopSize := 512;
  Cfg.ChannelIdx := 0;
  { F-0054: the batch analysis is lazy (Opt C) and allocates phase buffers only for
    the phase display modes, while this test compares magnitude AND both phase views
    against the streaming path (which always computes them). Ask for phases here;
    magnitudes are computed identically in every data mode. }
  Cfg.DataMode := admPhase;

  { streamonly: process a (possibly very long) file with the streaming path alone,
    holding only O(window+bins) regardless of duration. Used for the memory probe. }
  if (ParamCount >= 2) and (ParamStr(2) = 'streamonly') then
  begin
    Stream := TStreamingStft.Create(Cfg);
    try
      k := 0;
      while Stream.NextFrame do Inc(k);
      WriteLn(Format('streamonly: %d frames, %.1f s, %d bins (bounded memory)',
        [k, Stream.DurationSec, Stream.SpectrumSize]));
    finally
      Stream.Free;
    end;
    ExitCode := 0;
    Halt(ExitCode);
  end;

  WriteLn('SpectrumCore streaming-vs-batch tests: ', Path);

  Batch := nil;
  Stream := nil;
  try
    Batch := TFftwAnalysis.Create(Cfg);
    Stream := TStreamingStft.Create(Cfg);

    { F-0054: MagnitudeAt/PhaseAt read the lazily-computed range buffer, which is
      valid only after an explicit EnsureRange (and PointQuery/AreaQuery clear it
      on exit). The loop below reads every frame, so ensure the whole file. }
    Batch.EnsureRange(0, Batch.FrameCount);

    Check(Stream.FrameCount = Batch.FrameCount, 'frame count match');
    Check(Stream.SpectrumSize = Batch.SpectrumSize, 'spectrum size match');

    MaxMag := 0.0; MaxPhase := 0.0; MaxUph := 0.0; MaxTime := 0.0;
    k := 0;
    while Stream.NextFrame do
    begin
      if k >= Batch.FrameCount then Break;
      d := Abs(Stream.CurrentTimeSec - Batch.FrameTime(k)); if d > MaxTime then MaxTime := d;
      for b := 0 to Batch.SpectrumSize - 1 do
      begin
        d := Abs(Stream.MagnitudeAt(b) - Batch.MagnitudeAt(k, b)); if d > MaxMag then MaxMag := d;
        d := Abs(Stream.PhaseAt(b) - Batch.PhaseAt(k, b)); if d > MaxPhase then MaxPhase := d;
        d := Abs(Stream.UnwrappedPhaseAt(b) - Batch.UnwrappedPhaseAt(k, b)); if d > MaxUph then MaxUph := d;
      end;
      Inc(k);
    end;

    Check(k = Batch.FrameCount, 'streamed all frames');
    Check(MaxTime <= 1e-6, Format('streamed frame time == batch (max diff %.3e)', [MaxTime]));
    Check(MaxMag <= 1e-6, Format('streamed magnitude == batch (max diff %.3e)', [MaxMag]));
    Check(MaxPhase <= 1e-6, Format('streamed phase == batch (max diff %.3e)', [MaxPhase]));
    Check(MaxUph <= 1e-6, Format('streamed unwrapped phase == batch (max diff %.3e)', [MaxUph]));
  finally
    Stream.Free;
    Batch.Free;
  end;

  { B2.1 Pitch (EAC) synthetic ground-truth: a known fundamental must yield a
    dominant EAC peak whose mapped frequency ~ f0 (period peak). }
  EacSine := EacPeakFreqHz([440.0], 2048, 44100.0);
  Check(Abs(EacSine - 440.0) <= 20.0,
    Format('eac sine 440 Hz -> pitch peak %.1f Hz (~440)', [EacSine]));
  EacMulti := EacPeakFreqHz([440.0, 880.0, 1760.0], 2048, 44100.0);
  Check(Abs(EacMulti - 440.0) <= 20.0,
    Format('eac multitone 440/880/1760 -> fundamental %.1f Hz (~440)', [EacMulti]));

  { B3.1 zero-padding: factor 2 doubles the FFT length and (almost) the bin count,
    halving bin spacing, while the dominant peak frequency is preserved (the spectrum
    is interpolated, not moved). }
  ZpCfg := DefaultSpectrumAnalysisConfig;
  ZpCfg.InputPath := Path;
  ZpCfg.WindowSize := 1024;
  ZpCfg.HopSize := 512;
  ZpCfg.ChannelIdx := 0;
  ZpCfg.ZeroPaddingFactor := 1;
  ZpA1 := TFftwAnalysis.Create(ZpCfg);
  ZpCfg.ZeroPaddingFactor := 2;
  ZpA2 := TFftwAnalysis.Create(ZpCfg);
  try
    Check(ZpA2.FftLength = 2 * ZpA1.FftLength,
      Format('zero-pad x2 doubles FFT length (%d -> %d)', [ZpA1.FftLength, ZpA2.FftLength]));
    Check(ZpA2.SpectrumSize = (2 * ZpA1.SpectrumSize) - 1,
      Format('zero-pad x2 bin count = 2N-1 (%d -> %d)', [ZpA1.SpectrumSize, ZpA2.SpectrumSize]));
    ZpHz1 := PeakMagFreqHz(ZpA1, ZpA1.FrameCount div 2);
    ZpHz2 := PeakMagFreqHz(ZpA2, ZpA2.FrameCount div 2);
    Check(Abs(ZpHz1 - 440.0) <= 25.0, Format('zero-pad x1 peak %.1f Hz (~440)', [ZpHz1]));
    Check(Abs(ZpHz2 - 440.0) <= 25.0, Format('zero-pad x2 peak %.1f Hz (~440, preserved)', [ZpHz2]));
  finally
    ZpA2.Free;
    ZpA1.Free;
  end;

  WriteLn('');
  WriteLn(Format('streaming tests: %d/%d passed', [Total - Failures, Total]));
  if Failures = 0 then ExitCode := 0 else ExitCode := 1;
end.
