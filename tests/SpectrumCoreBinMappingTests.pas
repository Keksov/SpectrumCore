program SpectrumCoreBinMappingTests;
{
  BM1.2 (docs/spectrum-bin-mapping, F-0052): frequency-axis mapping lock.

  Invariant: the single source of truth for bin spacing is FftLength
  (= WindowSize * ZeroPaddingFactor), i.e. every Hz->bin mapping must be the
  inverse of BinHz (bin -> bin * SampleRate/FftLength). The defect divided by
  WindowSize instead, so with zeroPaddingFactor > 1 every consumer read energy
  from f/zeroPad while labelling it f.

  The mappers are private; they are locked through their public consumers:
    - PointQuery.BinIndex               = BinIndexFromFrequency(f)
    - InterpolatedMagnitudeAtFrequency  uses ClampedBinPositionFromFrequency(f)
    - AreaQuery.BinStart/BinEnd         = BinIndexFromFrequency at the bounds
    - GetTileBounds (binCount<=0)       = DefaultViewBins -> ApplyConfiguredFrequencyBounds

  All expectations are DERIVED from FftLength inside the test (no hand-written
  bin numbers), so the same run is red on the broken mapping and green after
  the fix for every zeroPaddingFactor.

  Usage: SpectrumCoreBinMappingTests.exe <sine440_1s_mono_44k.wav>
  Exit 0 = all pass; 1 = at least one failure; 2 = bad usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Math,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreFftwAnalysis;

const
  TONE_HZ = 440.0;
  STOP_HZ = 4000.0;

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

procedure CheckNear(AExpected, AActual, AEpsilon: Double; const AMessage: string);
begin
  Inc(Total);
  if Abs(AExpected - AActual) <= AEpsilon then
    WriteLn(Format('  ok:   %s (expected=%.3f actual=%.3f)', [AMessage, AExpected, AActual]))
  else
  begin
    WriteLn(Format('  FAIL: %s expected=%.3f actual=%.3f delta=%.3f',
      [AMessage, AExpected, AActual, Abs(AExpected - AActual)]));
    Inc(Failures);
  end;
end;

function ClampI(AValue, AMin, AMax: Integer): Integer;
begin
  if AValue < AMin then Exit(AMin);
  if AValue > AMax then Exit(AMax);
  Result := AValue;
end;

procedure RunForZeroPad(const APath: string; AZeroPad: Integer);
var
  Cfg: TSpectrumAnalysisConfig;
  A: TFftwAnalysis;
  HzPerBin: Double;
  Mid, TrueBin: Integer;
  PQ: TFftwPointQuery;
  AQ: TFftwAreaQuery;
  PeakMag, InterpMag: Single;
  FrameStart, FrameCount, BinStart, BinCount: Integer;
  ExpEnd, ExpCount: Integer;
begin
  WriteLn(Format('-- zeroPaddingFactor=%d window=2048 hop=512 stop=%.0f --',
    [AZeroPad, STOP_HZ]));

  Cfg := DefaultSpectrumAnalysisConfig;
  Cfg.InputPath := APath;
  Cfg.WindowSize := 2048;
  Cfg.HopSize := 512;
  Cfg.ChannelIdx := 0;
  Cfg.ZeroPaddingFactor := AZeroPad;
  Cfg.StopFrequencyHz := STOP_HZ;

  A := TFftwAnalysis.Create(Cfg);
  try
    Check(A.FftLength = 2048 * AZeroPad,
      Format('zp=%d: FftLength = window*zp (%d)', [AZeroPad, A.FftLength]));
    HzPerBin := A.SampleRate / A.FftLength;
    Mid := A.FrameCount div 2;

    { 1. Round-trip: BinHz(BinIndexFromFrequency(f)) ~= f, via PointQuery.BinIndex.
      With a Round()-based mapper the error is at most half a bin. }
    PQ := A.PointQuery(0.5, TONE_HZ);
    CheckNear(TONE_HZ, PQ.BinHz, 0.51 * HzPerBin,
      Format('zp=%d: round-trip BinHz(BinIndexFromFrequency(%.0f)) within half a bin',
        [AZeroPad, TONE_HZ]));
    Check(PQ.Db > -40.0,
      Format('zp=%d: point-query lands on the tone (db=%.2f > -40)', [AZeroPad, PQ.Db]));

    { 2. ClampedBinPositionFromFrequency via the tile hot path: the interpolated
      magnitude at the tone frequency must read the true bin's neighbourhood
      (inside the Hann main lobe), not the floor-noise zeroPad-fold below.
      PointQuery/AreaQuery ClearRange on exit, so the lazy range is re-ensured
      here explicitly; the tone-present check keeps this from passing vacuously
      on a stale/empty buffer. }
    A.EnsureRange(Mid, 1);
    TrueBin := ClampI(Round(TONE_HZ / HzPerBin), 0, A.SpectrumSize - 1);
    PeakMag := A.MagnitudeAt(Mid, TrueBin);
    InterpMag := A.InterpolatedMagnitudeAtFrequency(Mid, TONE_HZ);
    A.ClearRange;
    Check(PeakMag > 1e-3,
      Format('zp=%d: the tone is present at the true bin %d (mag=%.3e)',
        [AZeroPad, TrueBin, PeakMag]));
    Check(InterpMag >= 0.5 * PeakMag,
      Format('zp=%d: interpolated magnitude at %.0f Hz reads the true bin (%.3e vs peak %.3e)',
        [AZeroPad, TONE_HZ, InterpMag, PeakMag]));

    { 3. AreaQuery bounds are BinIndexFromFrequency at the range edges. }
    AQ := A.AreaQuery(0.45, 0.55, 0.0, STOP_HZ);
    ExpEnd := ClampI(Round(STOP_HZ / HzPerBin), 0, A.SpectrumSize - 1);
    Check(AQ.BinEnd = ExpEnd,
      Format('zp=%d: area-query binEnd = Round(stop/HzPerBin) (%d, got %d)',
        [AZeroPad, ExpEnd, AQ.BinEnd]));

    { 4. Default view (DefaultViewBins -> ApplyConfiguredFrequencyBounds must be
      fed the FFT length): binCount derived by the Floor/Ceil rule over HzPerBin. }
    FrameStart := 0; FrameCount := 1; BinStart := -1; BinCount := 0;
    A.GetTileBounds(FrameStart, FrameCount, BinStart, BinCount);
    ExpEnd := ClampI(Ceil(STOP_HZ / HzPerBin), 0, A.SpectrumSize - 1);
    ExpCount := ExpEnd + 1; { start bound is 0 -> binStart 0 }
    Check((BinStart = 0) and (BinCount = ExpCount),
      Format('zp=%d: default view bins = Ceil(stop/HzPerBin)+1 (%d, got start=%d count=%d)',
        [AZeroPad, ExpCount, BinStart, BinCount]));
  finally
    A.Free;
  end;
end;

var
  Path: string;
  Zp: Integer;
begin
  if ParamCount < 1 then
  begin
    WriteLn(StdErr, 'usage: SpectrumCoreBinMappingTests <sine440 fixture.wav>');
    Halt(2);
  end;
  Path := ParamStr(1);
  if not FileExists(Path) then
  begin
    WriteLn(StdErr, 'fixture not found: ', Path);
    Halt(2);
  end;

  WriteLn('SpectrumCore bin-mapping lock (F-0052): ', Path);
  for Zp in [1, 2, 4] do
    RunForZeroPad(Path, Zp);

  WriteLn(Format('bin-mapping tests: %d/%d passed', [Total - Failures, Total]));
  if Failures > 0 then
    ExitCode := 1
  else
    ExitCode := 0;
end.
