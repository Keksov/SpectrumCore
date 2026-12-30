program SpectrumCoreFftTests;
{
  Regression tests for the TSpecFft real FFT (SpectrumCoreFft.pas).

  Guards the "spurious mirror peak at bin N/2-k" bug (TSPECFFT-MIRROR-BUG.md): the
  massage/center-bin/inverse steps read the cos twiddle from SinTable[FBitReversed[i]+1]
  (adjacent slot), which had been mistranslated from Audacity as SinTable[FBitReversed[i+1]]
  (the next bin's twiddle), folding the magnitude spectrum about N/4.

  Dependency-free: only SpectrumCoreFft + RTL (no FFTW/AVTX). Exit code != 0 on any failure.
}
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Math, SpectrumCoreFft;

const
  CLEAN = 0.001; // non-signal bins must be < 0.1% of the true peak
var
  Failures: Integer = 0;

procedure Fail(const AMsg: string);
begin
  Inc(Failures);
  if Failures <= 20 then
    WriteLn('  FAIL: ', AMsg);
end;

procedure Mags(fft: TSpecFft; const x: array of Single; out mag: array of Single);
var
  buf, re, im: array of Single;
  i, N: Integer;
begin
  N := fft.WindowSize;
  SetLength(buf, N); SetLength(re, fft.SpectrumSize); SetLength(im, fft.SpectrumSize);
  for i := 0 to N - 1 do buf[i] := x[i];
  fft.RealFFTf(@buf[0]);
  fft.ReorderToFreq(@buf[0], @re[0], @im[0]);
  for i := 0 to fft.SpectrumSize - 1 do
    mag[i] := Sqrt(re[i]*re[i] + im[i]*im[i]);
end;

{ A single tone at bin b must yield exactly one peak (at b) with every other bin below
  the clean threshold — in particular the N/2-b mirror bin. }
procedure SweepTone(N: Integer; UseSine: Boolean);
var
  fft: TSpecFft;
  x, mag: array of Single;
  b, k, peakK: Integer;
  peakMag, maxSpur: Single;
  label_: string;
begin
  fft := TSpecFft.Create(N);
  SetLength(x, N); SetLength(mag, fft.SpectrumSize);
  if UseSine then label_ := 'sine' else label_ := 'cosine';
  for b := 1 to (N div 2) - 1 do
  begin
    for k := 0 to N - 1 do
      if UseSine then x[k] := Sin(2 * Pi * b * k / N)
      else            x[k] := Cos(2 * Pi * b * k / N);
    Mags(fft, x, mag);
    peakK := 0; peakMag := -1;
    for k := 0 to fft.SpectrumSize - 1 do
      if mag[k] > peakMag then begin peakMag := mag[k]; peakK := k; end;
    maxSpur := 0;
    for k := 0 to fft.SpectrumSize - 1 do
      if (Abs(k - b) > 2) and (mag[k] > maxSpur) then maxSpur := mag[k];
    if peakK <> b then
      Fail(Format('N=%d %s b=%d: peak at bin %d, expected %d', [N, label_, b, peakK, b]));
    if (peakMag <= 0) or (maxSpur / peakMag >= CLEAN) then
      Fail(Format('N=%d %s b=%d: spurious %.3f%% of peak (mirror bin %d)',
        [N, label_, b, 100 * maxSpur / Max(peakMag, 1e-30), (N div 2) - b]));
  end;
  fft.Free;
end;

procedure TestImpulse(N: Integer);
var
  fft: TSpecFft;
  x, mag: array of Single;
  k: Integer;
  m0: Single;
begin
  fft := TSpecFft.Create(N);
  SetLength(x, N); SetLength(mag, fft.SpectrumSize);
  for k := 0 to N - 1 do x[k] := 0;
  x[0] := 1;
  Mags(fft, x, mag);
  m0 := mag[0];
  for k := 0 to fft.SpectrumSize - 1 do
    if Abs(mag[k] - m0) > CLEAN * Max(m0, 1e-30) then
      Fail(Format('N=%d impulse: bin %d = %.6g, expected flat %.6g', [N, k, mag[k], m0]));
  fft.Free;
end;

procedure TestDC(N: Integer);
var
  fft: TSpecFft;
  x, mag: array of Single;
  k: Integer;
begin
  fft := TSpecFft.Create(N);
  SetLength(x, N); SetLength(mag, fft.SpectrumSize);
  for k := 0 to N - 1 do x[k] := 1;
  Mags(fft, x, mag);
  if mag[0] <= 0 then Fail(Format('N=%d DC: bin 0 empty', [N]));
  for k := 1 to fft.SpectrumSize - 1 do
    if mag[k] / mag[0] >= CLEAN then
      Fail(Format('N=%d DC: bin %d = %.3f%% of DC', [N, k, 100 * mag[k] / mag[0]]));
  fft.Free;
end;

procedure TestNyquist(N: Integer);
var
  fft: TSpecFft;
  x, mag: array of Single;
  k, ny: Integer;
begin
  fft := TSpecFft.Create(N);
  SetLength(x, N); SetLength(mag, fft.SpectrumSize);
  for k := 0 to N - 1 do x[k] := 1 - 2 * (k and 1); // (-1)^k
  Mags(fft, x, mag);
  ny := N div 2;
  if mag[ny] <= 0 then Fail(Format('N=%d Nyquist: bin N/2 empty', [N]));
  for k := 0 to fft.SpectrumSize - 1 do
    if (k <> ny) and (mag[k] / mag[ny] >= CLEAN) then
      Fail(Format('N=%d Nyquist: bin %d = %.3f%% of peak', [N, k, 100 * mag[k] / mag[ny]]));
  fft.Free;
end;

procedure TestTwoTone;
const N = 1024; b1 = 64; b2 = 200;
var
  fft: TSpecFft;
  x, mag: array of Single;
  k: Integer;
  peakMag, maxOther: Single;
begin
  fft := TSpecFft.Create(N);
  SetLength(x, N); SetLength(mag, fft.SpectrumSize);
  for k := 0 to N - 1 do
    x[k] := Cos(2 * Pi * b1 * k / N) + Cos(2 * Pi * b2 * k / N);
  Mags(fft, x, mag);
  peakMag := Max(mag[b1], mag[b2]);
  maxOther := 0;
  for k := 0 to fft.SpectrumSize - 1 do
    if (Abs(k - b1) > 2) and (Abs(k - b2) > 2) and (mag[k] > maxOther) then maxOther := mag[k];
  if (mag[b1] <= 0) or (mag[b2] <= 0) then
    Fail('two-tone: missing a peak');
  if maxOther / Max(peakMag, 1e-30) >= CLEAN then
    Fail(Format('two-tone: spurious %.3f%% (ghosts expected at %d/%d)',
      [100 * maxOther / peakMag, (N div 2) - b1, (N div 2) - b2]));
  fft.Free;
end;

var
  sizes: array[0..4] of Integer = (256, 512, 1024, 2048, 4096);
  i: Integer;
begin
  WriteLn('SpectrumCoreFft regression (TSPECFFT-MIRROR-BUG):');
  { NOTE: the reported bug is in the FORWARD path (RealFFTf massage/center-bin +
    ReorderToFreq); these closed-form single-tone/impulse/DC/Nyquist/two-tone asserts
    catch the N/2-k mirror definitively. The InverseRealFFTf massage got the same
    cos-twiddle fix (SinTable[*br1+1], faithful to the Audacity original); a direct
    RealFFTf->InverseRealFFTf round-trip is NOT tested here because the two use different
    buffer orderings (bit-reversed vs normal), so composing them needs an explicit
    reorder protocol outside this regression's scope. }
  for i := 0 to High(sizes) do
  begin
    SweepTone(sizes[i], False); // cosine
    SweepTone(sizes[i], True);  // sine
    TestImpulse(sizes[i]);
    TestDC(sizes[i]);
    TestNyquist(sizes[i]);
  end;
  TestTwoTone;

  if Failures = 0 then
    WriteLn('OK: all FFT cases clean (no N/2-k mirror; cosine/sine sweep + impulse/DC/Nyquist/two-tone).')
  else
    WriteLn(Format('FAILED: %d assertion(s).', [Failures]));
  Halt(Ord(Failures <> 0));
end.
