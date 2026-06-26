# SpectrumCore CLI Compute Core — Final Status

Status: **complete** · Date: 2026-06-24
Plan: [showspectrum-cli-plan.md](showspectrum-cli-plan.md) · Ledger: [showspectrum-cli-progress.json](showspectrum-cli-progress.json)

All 20 steps (S0.1–S5.3) are `done`. The CLI compute core mirrors the *computational*
behaviour of ffmpeg `showspectrumpic` (no UI chrome), on **one shared FFTW kernel**
used by both the one-shot CLI and the JSON worker.

## Acceptance (final gate)

`pwsh -NoProfile cli/scripts/run-parity-tests.ps1 -Suite all` → exit 0:

| Suite | Result |
|---|---|
| ledger | shape + acyclic DAG, 4/4 |
| unit | 92 closed-form asserts + streamed==batch (bit-exact) |
| golden | 42/42 (binary-manifest matrix + JSONL + jsonl↔binary equivalence) |
| structural | 4/4 non-blocking (dominant-peak, raster smoke, 120 s memory probe) |
| contract | 11/11 (worker JSON regression; worker↔one-shot cross-check bit-exact) |

## What shipped

- **Unified kernel (D3):** one-shot CLI + worker compute via `TFftwAnalysis` + a single
  projection source (`SpectrumCoreAnalysisConfig`). The one-shot was re-baselined onto
  the validated FFTW backend in S1.2.
- **showspectrumpic parameters (D5),** ported from vendored ffmpeg
  `avf_showspectrum.c` / `window_func.h`: scale `lin/sqrt/cbrt/log/4thrt/5thrt`;
  21-window `win_func` set (incl. Kaiser/Dolph); `gain`/`drange`/`limit`/`start`/`stop`/
  `saturation`; `data` magnitude/phase/uphase/reassign; `fscale` lin/log; `mode`
  combined/separate. Excluded chrome (legend/orientation/rotation/axes) stays in the UI.
- **Outputs (D4):** JSONL frames + binary float32 matrix + JSON manifest with SHA-256
  ([matrix-output-contract.md](matrix-output-contract.md)) + optional parity BMP raster.
- **Long-file (D8):** streaming bounded-memory STFT, overview pyramid (time/zoom tiles),
  budgeted LRU tile cache.
- **Acceptance (D6):** deterministic golden regression primary + closed-form unit tests;
  structural tolerances + ffmpeg/Audacity reference policy in
  [parity-tolerances.json](parity-tolerances.json).

## Notable decisions / deviations (all logged in the ledger)

1. **S1.2 golden re-baseline** — the prior standalone STFT one-shot emitted physically
   impossible upper-bin content; the one-shot was moved onto the canonical FFTW backend
   and goldens re-baselined to it.
2. **Window convention** — existing hann/hamming/blackman keep the project's periodic
   (n/N) form (R5A-validated); the 18 new windows are ffmpeg-symmetric (n/(N-1)).
3. **`mode=combined`** = one plane from the selected channel (ffmpeg's combined is a UI
   overlay composed from `separate` planes).
4. **`saturation`** is color-only (no effect on the numeric matrix).
5. **Worker integration** — done as an additive follow-on
   ([worker-integration-plan.md](worker-integration-plan.md), 2026-06-24): worker
   get-tile by time/zoom over the overview pyramid (W2), budgeted whole-tile cache (W3),
   and export-matrix == one-shot binary by sha256 (W1). Contract additive throughout
   (18/18).
6. **ffmpeg-BMP pixel/peak-track cross-parse** left non-blocking (D6); the structural
   suite verifies our canonical output's dominant peak instead.

## Next

The eventual UI work (Audacity-style spectrogram tab + time slider) consumes this
compute core; the worker-integration follow-on wires the long-file tiling/cache into
the long-lived worker that the UI drives.
