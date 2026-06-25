# SpectrumCore — Audacity Full-Parity: Final Status

Status: **complete** · Date: 2026-06-25
Plan: [audacity-parity-plan.md](audacity-parity-plan.md) · Ledger: [audacity-parity-progress.json](audacity-parity-progress.json)

All steps (B0.1–B4.3) are `done`. The compute core now reaches **full Audacity
spectrogram parity**, on the project's **single FFT (FFTW)** — the Audacity 3.7.8
algorithm/formulas were *ported* (not linked) with reproducible provenance.

## Acceptance (final gate)

`pwsh -NoProfile cli/scripts/run-parity-tests.ps1 -Suite all` → exit 0:

| Suite | Result |
|---|---|
| ledger | acyclic DAG, all steps done |
| unit | 115 closed-form asserts + 13 FFTW stream (streamed==batch, EAC synthetic, zero-padding) |
| golden | 55/55 (binary manifests, sha256-locked) + jsonl↔binary equivalence |
| structural | non-blocking (dominant-peak, raster, 120 s memory probe) |
| contract | worker JSON regression incl. mel/pitch/zero-padding (additive) |

## What shipped (vs the showspectrumpic baseline)

- **Frequency scales mel / bark / erb / period** (B1) — `SpectrumCoreNumberScale.pas`,
  ported verbatim from AU3 `NumberScale.h`; wired into `ProjectedFrequencyHz` (lin/log
  branches left byte-identical). `--fscale` / worker `fscale`.
- **Pitch (EAC) data mode** (B2) — `SpectrumCorePitchEac.pas`, the enhanced-autocorrelation
  algorithm from AU3 `Spectrum.cpp` evaluated on **FFTW** (no second FFT). `--data pitch` /
  worker `data=pitch`.
- **Zero-padding factor** (B3) — FFT length = `window × factor` (forced to 1 for EAC);
  centered windowed frame; `--zero-padding` / worker `zeroPaddingFactor`; worker
  `open-analysis` echoes `fftLength` + `zeroPaddingFactor`.
- **Gaussian windows gauss25 / gauss35 / gauss45** (B4.2) — ported from AU3 `FFT.cpp`; all
  10 Audacity spectrogram windows are now reachable (no window gap).

## Key decisions (locked)

- **DA1 — one FFT (FFTW).** Borrowed from AU3 by porting the algorithm/formulas, not by
  linking AU3's FFT. No second FFT, no static AU3 bridge.
- **DA2 — reproducible provenance.** `cli/scripts/extract-au3-reference.ps1` copies the
  exact AU3 sources (`NumberScale.h`, `Spectrum.cpp`, `FFT.cpp`, …) into
  `cli/spec/au3-reference/` with a SHA-256 manifest; the ports cite them. GPL→GPL.
- **DA4 — gates.** Golden regression + closed-form/synthetic unit are primary; structural
  vs Audacity captures is non-blocking (no new captures were generated — correctness comes
  from formula/synthetic ground truth, e.g. known-f0 → EAC period peak).
- **DA5 — worker contract additive only** (scoped-closure preserved).

## Notable deviations (logged)

1. **EAC display axis** mirrors Audacity exactly (output reversed onto the bin axis); the
   synthetic test maps the dominant peak back through lag → frequency to verify the period.
2. **EAC bit-exactness vs AU3** not required (FFTW vs AU3 FFT differ at ~1e-6, below all
   tolerances); EAC verified by synthetic ground truth + golden.
3. **Streaming STFT path** keeps zero-padding off (it serves the memory probe + default-pad
   equivalence); the batch analysis used by the one-shot + worker carries the padding.
4. **Structural vs Audacity captures** deferred/non-blocking (D6), as with ffmpeg.

## Next

This was the backend prerequisite for the **Spectrogram UI plan (Plan B)** — the UI
settings panel must surface this full capability set (scales lin/log/mel/bark/erb/period,
data magnitude/phase/uphase/reassign/pitch, gain/range/frequencyGain, window size +
zero-padding, the full window list incl. Gaussians, start/stop, mode).
