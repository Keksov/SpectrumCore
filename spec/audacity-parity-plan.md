# SpectrumCore — Audacity Full-Parity Plan

Status: **complete** (all steps done; final summary: [audacity-parity-final-status.md](audacity-parity-final-status.md))
Created: 2026-06-25
Authoritative progress ledger: [audacity-parity-progress.json](audacity-parity-progress.json)

Scope: extend the compute core so it reaches **full Audacity spectrogram parity** —
adding the Audacity-only **frequency scales** (mel/bark/erb/period), the **Pitch (EAC)**
algorithm, and the **zero-padding factor**. This is the follow-on the
[showspectrum-cli-plan](showspectrum-cli-plan.md) §7 anticipated ("Audacity-only scales …
get a separate follow-on plan"). It is a **prerequisite for the Spectrogram UI plan**
(Plan B), whose settings panel must expose this full capability set.

## 1. Why / provenance

The showspectrum compute core (complete) covers ffmpeg `showspectrumpic` + `lin/log`
frequency scales + `magnitude/phase/uphase/reassign`. Audacity's spectrogram view adds:

| Audacity feature | Backend today | This plan |
|---|---|---|
| Frequency scales **Mel, Bark, ERB, Period** | only lin/log | **B1** |
| Algorithm **Pitch (EAC)** (enhanced autocorrelation) | magnitude/phase/uphase/reassign | **B2** |
| **Zero-padding factor** (FFTLength = windowSize × pad) | none | **B3** |
| gain/range/frequencyGain, min/max freq, window size/type | present | — |

Authoritative AU3 sources (investigated, in `lib/vendor/audacity/3.7.8`):
- [`libraries/lib-screen-geometry/NumberScale.h`](../../lib/vendor/audacity/3.7.8/libraries/lib-screen-geometry/NumberScale.h)
  — mel/bark/erb/period as **pure closed-form math** (`hzToMel/melToHz/…`,
  `PositionToValue/ValueToPosition`). No FFT dependency.
- [`libraries/lib-fft/Spectrum.cpp`](../../lib/vendor/audacity/3.7.8/libraries/lib-fft/Spectrum.cpp)
  — `ComputeSpectrum(autocorrelation=true)` is exactly the spectrogram EAC
  (`SpectrumCache.cpp` calls it): window → power → cube-root (Tolonen–Karjalainen) →
  2nd FFT → accumulate → peak-pruning.
- `libraries/lib-wave-track-settings/SpectrogramSettings.h` — the authoritative parameter
  model (scaleType, algorithm, zeroPaddingFactor, gain/range/frequencyGain).

## 2. Locked decisions (do not revisit without the owner)

- **DA1 — One FFT (FFTW).** Borrow from AU3 by **porting the algorithm/formulas**, not by
  linking AU3's FFT. No second FFT, no `au3` static bridge, no wx shims. We do **not** need
  bit-exact AU3 FFT parity (FFTW and AU3 compute the same DFT to ~1e-6, far below tolerance).
- **DA2 — Reproducible provenance.** A script copies the exact AU3 reference files
  (`NumberScale.h`, `Spectrum.cpp`) into `cli/spec/au3-reference/` with SHA-256; the Pascal
  ports cite the source + Tolonen–Karjalainen (2000). GPL→GPL with attribution.
- **DA3 — Scope = full parity:** mel/bark/erb/period + Pitch(EAC) + zero-padding. Wavelet
  algorithm is out of scope.
- **DA4 — Gates:** golden regression (**primary**) + closed-form/synthetic unit
  (scales by formula; EAC by known-f0 → period peak) + worker `contract` (additive).
  Structural vs Audacity captures is **non-blocking** (D6, as with ffmpeg).
- **DA5 — Worker contract additive only** (scoped-closure preserved); run `contract` before
  marking a worker-touching step done.
- **DA6 — Per-step atomic commits** prefixed with the step id; **no push**; pause at phase
  boundaries for review.
- **DA7 — Prerequisite for the UI plan (Plan B).**

## 3. Acceptance

`PASS = golden(diff ≤ tol) AND unit(closed-form/synthetic) AND contract-green (if the
worker was touched) AND structural(non-blocking)`. Tolerances in
[parity-tolerances.json](parity-tolerances.json); matrix in
[parity-matrix.json](parity-matrix.json). Final gate: `run-parity-tests.ps1 -Suite all`
exit 0 with all steps `done`.

## 4. Single-FFT EAC note

Audacity's EAC = window → real FFT → power(re²+im²) → cube-root → real FFT → take real part,
accumulated over windows; then peak-pruning (clip≥0, subtract time-doubled interpolated
signal, clip≥0, reverse, scale by windowSize/4). Both FFTs are ordinary real FFTs — we run
them on **FFTW** (we already have the windowed-frame power-spectrum path in
`SpectrumCoreFftwAnalysis`). Only the non-FFT algorithm steps are ported from `Spectrum.cpp`.
Fallback if strict AU3-EAC parity is ever required: an FFTW-backed shim of AU3's
`RealFFT/PowerSpectrum` to compile `Spectrum.cpp` verbatim — still one FFT (FFTW). Not now.

## 5. Risks

- **EAC verification without bit-exact reference.** Mitigated by synthetic ground truth
  (known f0 → autocorrelation/period peak) + golden regression; structural vs Audacity
  captures stays non-blocking.
- **Zero-padding changes bin count** (FFTLength ≠ windowSize) → touches SpectrumSize / tile
  / manifest dims; verify equivalence at pad=1 stays byte-identical to today.
- **Worker contract drift** — keep additive; `contract` suite before each worker `done`.
- **Determinism** — goldens reproducible bit-for-bit at fixed FFTW + fixtures; manifests
  carry SHA-256.

## 6. Steps (checklist mirrors the ledger)

**Phase 0 — Foundation**
- [x] **B0.1 — Plan & ledger.** This document + [audacity-parity-progress.json](audacity-parity-progress.json).
- [x] **B0.2 — AU3 provenance extraction + harness readiness.** `extract-au3-reference.ps1`
  copies `NumberScale.h` + `Spectrum.cpp` → `cli/spec/au3-reference/` with a SHA-256 manifest
  (reproducible re-run); confirm `-Suite all` still green (no behaviour change yet).

**Phase 1 — Frequency scales mel/bark/erb/period**
- [x] **B1.1 — NumberScale Pascal port + closed-form unit.** `SpectrumCoreNumberScale.pas`
  (8 conversions + position↔value, ported verbatim from `NumberScale.h`); unit tests on
  endpoints, monotonicity, hz→scale→hz round-trip.
- [x] **B1.2 — Integrate into the frequency map + goldens.** Extend
  `TAnalysisFrequencyScale` (+ names/parse); `ProjectedFrequencyHz` + inverse via
  NumberScale; `--fscale mel|bark|erb|period` in one-shot and worker `get-tile`; goldens;
  `contract` green (additive).

**Phase 2 — Pitch (EAC)**
- [x] **B2.1 — EAC core on FFTW + synthetic unit.** `SpectrumCorePitchEac.pas` (algorithm
  from `Spectrum.cpp` on FFTW); synthetic: sine440 → period peak ≈ 1/440; multitone →
  fundamental.
- [x] **B2.2 — data=pitch end-to-end + goldens + structural.** New `DataMode admPitchEAC`
  (+ names/parse), `--data pitch` in one-shot and worker; goldens; `contract` green
  (additive); structural vs Audacity pitch captures non-blocking.

**Phase 3 — Zero-padding factor**
- [x] **B3.1 — Core + config + unit.** `FFTLength = windowSize × zeroPaddingFactor`
  (EAC → 1); zero-pad the windowed frame before FFT; unit: pad 2/4 → denser/interpolated
  bins, peak preserved; pad=1 byte-identical to today.
- [x] **B3.2 — one-shot + worker + goldens.** `--zero-padding` / `zeroPaddingFactor`
  (open-analysis); goldens; `contract` green (additive).

**Phase 4 — Finalize parity**
- [x] **B4.1 — Full golden matrix additions.** Extend the sampled cross-product with the new
  scales, data=pitch, and zero-padding (compact binary manifests, sha256-locked).
- [x] **B4.2 — Window-set parity vs Audacity + structural refs.** Reconcile Audacity's
  window set (incl. Gaussian sigmas) against the 21 windows; update structural references.
  (Implemented the 3 Gaussian(a) windows; all 10 Audacity windows now reachable.)
- [x] **B4.3 — Gate ledger + contracts + status=complete.** Update the gate-consolidation
  doc + worker/CLI contracts (additive); `-Suite all` green; set plan `status=complete`.

## 7. References

- Audacity Spectrogram View — <https://manual.audacityteam.org/man/spectrogram_view.html>
- Tolonen & Karjalainen (2000), "A computationally efficient multipitch analysis model".
- AU3 source — `lib/vendor/audacity/3.7.8` (`NumberScale.h`, `lib-fft/Spectrum.cpp`,
  `SpectrogramSettings.h`, `SpectrumCache.cpp`).
- Parent plan — [showspectrum-cli-plan.md](showspectrum-cli-plan.md) · final status —
  [showspectrum-cli-final-status.md](showspectrum-cli-final-status.md).
- Worker contract — [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md) ·
  worker follow-on — [worker-integration-plan.md](worker-integration-plan.md).
