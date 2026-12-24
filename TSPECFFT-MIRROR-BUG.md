# BUG: TSpecFft produces a spurious mirror peak at bin N/2−k

**Component:** `src/core/SpectrumCoreFft.pas` — `TSpecFft.RealFFTf` + `TSpecFft.ReorderToFreq`
**Also affected:** `src/core/SpectrumCoreStft.pas` (unused, removed 2026-12-24, SSC1.3; it used the identical `RealFFTf` +
`ReorderToFreq` + `Sqrt(re²+im²)` pattern at lines ~125–139), and therefore any
spectrogram/analysis magnitude built on `TSpecFft`.
**Severity:** High — the forward real FFT magnitude spectrum is wrong for narrowband
content; a single tone at bin `k` also shows a spurious peak at bin `N/2−k`, up to ~80% of
the true peak. Broadband spectra are folded about `N/4`.
**Status:** ✅ **FIXED (2026-07-04).** Root cause: a pointer-deref mistranslation from the
Audacity original — C `SinTable[*br1 + 1]` (the cos twiddle at the *adjacent* slot
`FBitReversed[i]+1`) was ported as Pascal `FSinTable[br1[1]]` (= `FBitReversed[i+1]`, a
*different* bin's twiddle), in the `RealFFTf` massage, the center-bin conjugate
(`buffer + br1[1]` → should be `buffer + *br1 + 1`), and the `InverseRealFFTf` massage.
Fixed all three to `br1[0]+1` / `br1^ + 1`. Regression: `tests/SpectrumCoreFftTests.pas`
(run `scripts/build_fft_tests_x64.bat`) — cosine/sine sweep (every bin, N ∈ {256..4096}),
impulse, DC, Nyquist, two-tone; every non-signal bin now < 0.1 % of the true peak.
*(Original report below.)* Found by a downstream consumer (SoundCore voice engine), which
had worked around it by band-limiting (see "Downstream workaround").

---

## Summary

For a pure real cosine at FFT bin `k`, `ReorderToFreq` returns the correct peak at bin `k`
**and** a spurious peak at bin **`N/2 − k`**. The spurious magnitude is deterministic in
location but strongly **bin-dependent** in size (measured 0.2% … 80% of the true peak).
This means the extracted magnitude spectrum is a fold of the true spectrum about `N/4` for
part of the band.

## Observed data

`N = 1024` (so `SpectrumSize = 513`, bins 0..512), pure cosine `x[n] = cos(2π·k·n/N)`,
**no window** (rectangular), single-precision. Magnitude at the mirror bin `N/2−k` as a
percentage of the true peak magnitude:

| tone bin k | freq @48 kHz | mirror bin (N/2−k) | mirror mag (% of peak) |
|---:|---:|---:|---:|
| 16  |   750 Hz | 496 | **79.80%** |
| 32  |  1500 Hz | 480 | **62.64%** |
| 64  |  3000 Hz | 448 | 35.25% |
| 100 |  4688 Hz | 412 | 13.07% |
| 128 |  6000 Hz | 384 | 0.22% |
| 200 |  9375 Hz | 312 | 26.64% |
| 256 | 12000 Hz | 256 | (self-mirror; largest other spurious 0.00%) |
| 300 | 14063 Hz | 212 | 30.54% |
| 400 | 18750 Hz | 112 | 7.05% |

Notes:
- The **largest** spurious bin (excluding the true main lobe) is **always exactly `N/2−k`** —
  the location is deterministic.
- The magnitude is **not** uniform: bin 128 (= N/8) is nearly clean (0.22%), while bins 16/32
  are catastrophic (80%/63%). This non-monotonic, bit-reversal-flavoured pattern points at an
  **indexing bug** in `ReorderToFreq` (or the packing done by `RealFFTf`), not a windowing
  or leakage effect (there is no window here).
- Bin 256 = `N/4` is its own mirror (`N/2 − 256 = 256`), and then nothing else is spurious.

## Reproduction

Standalone probe (pure Pascal, only depends on `SpectrumCoreFft` + RTL). Compile with the
FPC toolchain and `-Fu` pointing at `src/core`:

```
fpc -Twin64 -Px86_64 -Fu<fpc-units>/rtl -Fu<fpc-units>/rtl-objpas ^
    -Fu<SpectrumCore>/src/core fftprobe.pas
```

```pascal
program fftprobe;
{$mode objfpc}{$H+}
uses SysUtils, Math, SpectrumCoreFft;
const
  N = 1024;
  bins: array[0..8] of Integer = (16, 32, 64, 100, 128, 200, 256, 300, 400);
var
  fft: TSpecFft;
  buf, re, im: array of Single;
  bi, k, b, peakK, mirrorK, maxSpurK: Integer;
  peakMag, mirrorMag, maxSpurMag, mag: Single;
begin
  fft := TSpecFft.Create(N);
  SetLength(buf, N); SetLength(re, fft.SpectrumSize); SetLength(im, fft.SpectrumSize);
  WriteLn('  bin  freq@48k  peak@  |  mag@(N/2-b)     |  largest spurious (excl main lobe)');
  for bi := 0 to High(bins) do
  begin
    b := bins[bi];
    for k := 0 to N - 1 do buf[k] := Cos(2 * Pi * b * k / N);
    fft.RealFFTf(@buf[0]);
    fft.ReorderToFreq(@buf[0], @re[0], @im[0]);
    peakK := 0; peakMag := -1;
    for k := 0 to fft.SpectrumSize - 1 do
    begin
      mag := Sqrt(re[k]*re[k] + im[k]*im[k]);
      if mag > peakMag then begin peakMag := mag; peakK := k; end;
    end;
    mirrorK := (N div 2) - b;
    mirrorMag := 0;
    if (mirrorK >= 0) and (mirrorK < fft.SpectrumSize) then
      mirrorMag := Sqrt(re[mirrorK]*re[mirrorK] + im[mirrorK]*im[mirrorK]);
    maxSpurK := -1; maxSpurMag := -1;
    for k := 0 to fft.SpectrumSize - 1 do
    begin
      if Abs(k - b) <= 2 then Continue;           // skip the true peak + main lobe
      mag := Sqrt(re[k]*re[k] + im[k]*im[k]);
      if mag > maxSpurMag then begin maxSpurMag := mag; maxSpurK := k; end;
    end;
    WriteLn(Format('  %4d  %7.0f   %4d  |  bin %3d = %6.2f%%  |  bin %3d = %6.2f%%',
      [b, b * 48000.0 / N, peakK, mirrorK, 100 * mirrorMag / peakMag,
       maxSpurK, 100 * maxSpurMag / peakMag]));
  end;
  fft.Free;
end.
```

## Impact

- Any **full-spectrum** measure over bins `0..N/2` is wrong: spectral centroid, total energy
  (Parseval), band energies that happen to overlap a mirror, spectrogram rasters. A tone/formant
  at low bins produces a strong ghost in the upper half of the band.
- `SpectrumCoreStft.StftCompute` (removed 2026-12-24, SSC1.3) returned these folded magnitudes
  directly, so any spectrogram or downstream analysis using it inherited the artifact.

## Where to look (root-cause hypotheses)

1. `ReorderToFreq` (lines ~262–278): the per-bin extraction
   `RealOut[i] := buffer[FBitReversed[i]]`, `ImagOut[i] := buffer[FBitReversed[i]+1]`.
   The bit-reversal table `FBitReversed` (built in the constructor, lines ~74–86, scaled by
   `FPoints`) may map bin `i` and bin `N/2−i` to overlapping/adjacent buffer slots so both read
   the same value. The clean-vs-dirty pattern by bin (128 clean, 16 dirty) is consistent with a
   bit-reversal indexing error.
2. The `RealFFTf` "massage output to real-input spectrum form" loop (lines ~152–188), which
   combines conjugate-symmetric halves. If the split-radix pass leaves the negative-frequency
   half in a location `ReorderToFreq` also reads for the positive half, the mirror appears.
3. Suspect single vs double indexing of `FBitReversed[i]` vs `FBitReversed[i]+1` at the
   half-spectrum boundary.

The origin note in the header (`converted from Audacity hfft.cpp`) suggests comparing against
the original Audacity `RealFFTf`/`ReorderToFreq` for a transcription error.

## Test cases to verify a fix

Make each an assertion (fail if the criterion is not met). "Clean" pass criterion:
**every non-signal bin < 0.1% of the true peak** (ideally < 1e-4).

1. **Single cosine sweep.** For every bin `k = 1 .. N/2−1`: `x[n]=cos(2π·k·n/N)` →
   exactly one peak at `k`; magnitude at **all** other bins, and specifically at `N/2−k`,
   below the clean threshold. (This is the primary regression; the probe above, turned into
   asserts, is enough.)
2. **Single sine sweep.** Same with `sin(...)` (checks the imaginary path).
3. **Impulse.** `x = [1,0,0,…]` → magnitude flat and equal across all bins (all-pass).
4. **DC.** `x = [1,1,…,1]` → energy only in bin 0; all other bins ~0.
5. **Nyquist.** `x[n] = (-1)^n` → energy only in bin `N/2`; all other bins ~0.
6. **Two-tone.** `cos(2π·64·n/N)+cos(2π·200·n/N)` → exactly two peaks (64, 200); no peaks at
   448 or 312.
7. **Reference match (definitive).** For a broadband/chirp signal, compare bin-by-bin
   magnitude against a trusted FFT — SpectrumCore already links **FFTW** (`fftwf_*`,
   `src/bindings/SpectrumCoreFftw3f.pas`), or use NumPy `rfft` — and require max relative
   error < 1e-3 across bins `0..N/2`. A folded output fails this immediately.
8. **Parseval / energy conservation.** `Σ|X[k]|²` (with the correct one-sided weighting) ≈
   `Σ x[n]²`. The mirror injects spurious energy, so this fails today.
9. **Inverse round-trip.** `InverseRealFFTf(RealFFTf(x)) ≈ x` within tolerance (sanity for the
   inverse; the forward-extraction mirror is the focus, but check the pair).
10. **Multiple sizes.** Run 1–9 for `N ∈ {256, 512, 1024, 2048, 4096}` — confirm the bug and
    the fix across sizes (the mirror-by-bin pattern likely scales with `N`).

## Downstream workaround (so you know why this wasn't blocking)

The SoundCore voice engine reuses `TSpecFft` for realtime spectral features (centroid,
hf_ratio, sibilant band energies, tilt). Because all voice content is ≤ ~10 kHz, its mirror
(`N/2−k`) always lands ≥ 14 kHz, so SoundCore band-limits **all full-spectrum sums to
≤ 10 kHz** (`VOICE_HI`), which drops the mirror. Band ratios are within the voice band and are
unaffected. This makes the voice features correct **despite** the FFT bug, but the fix belongs
here in `TSpecFft` for any full-spectrum use (spectrogram, formant spectral-envelope, etc.).
