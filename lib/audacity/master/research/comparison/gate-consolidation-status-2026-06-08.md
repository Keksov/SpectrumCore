# Backend-Reuse Gate Consolidation Status

Date: 2026-06-08
Status: consolidated ledger - all current gates CLOSED (scoped); two tracks intentionally open
Purpose: single roll-up point for the backend-reuse gate ledger so gate state does not have to be reassembled from multiple phase snapshots. This note is a roll-up only; the authoritative per-gate evidence stays in the linked source documents.

## Source Documents

- Decision / governance: `backend-research-decision.md`
- AVTX phase ledger + closure criteria: `avtx-value-probe.md`
- Cross-donor reuse status: `source-reuse-status-2026-06-01.md`
- R5A strict parity baseline: `r5a-final-parity-baseline-2026-06-04.md`
- Reference source provenance: `reference-source-provenance-2026-06-04.md`

## Gate Ledger (as of 2026-06-08)

| Gate | Status | Evidence anchor | Last verified window |
| --- | --- | --- | --- |
| Identity (Candidate C scope) | CLOSED (scoped) | `avtx-value-probe.md` Phase 0 | 2026-06-07 |
| Correctness / parity (AVTX vs FFmpeg `n6.1`) | CLOSED | `avtx-value-probe.md` Phase 1 (18/18, max delta 4.77e-7) | 2026-06-07 |
| Performance | CLOSED | `avtx-value-probe.md` Phase 2 | 2026-06-08 |
| FFTW static-link / ABI | CLOSED | `avtx-value-probe.md` Phase 3 | 2026-06-08 |
| AVTX static-link / ABI | CLOSED | `avtx-value-probe.md` Phase 3 | 2026-06-08 |
| AVTX coverage | CLOSED (scoped) | `avtx-phase4-coverage-win64/20260608-104845` | 2026-06-08 |
| AVTX value (`mdct-edit-preview`) | CLOSED (scoped) | `avtx-phase5-value-win64/20260608-104906` | 2026-06-08 |
| AVTX compliance | CLOSED (scoped) | `avtx-phase6-compliance-win64/20260608-102028` | 2026-06-08 (*) |
| Worker-contract baseline | CLOSED | `backend-research-decision.md` Remaining Gates | 2026-06-08 |
| R5A parity | CLOSED | `r5a-final-parity-baseline-2026-06-04.md` | 2026-06-04 |
| R5A naming | CLOSED | `backend-research-decision.md` Remaining Gates | 2026-06-08 |
| Reproducibility / provenance | CLOSED | `reference-source-provenance-2026-06-04.md` | 2026-06-07 |

(*) See the cross-phase consistency note below for why the earlier Phase 6 window stays authoritative.

## Scoped-Closure Rule

Every `CLOSED (scoped)` gate is closed only for the current worker surface, vendor pins, and declared scope. Any of the following reopens the affected gate with fresh artifacts:

- a change to the AVTX worker-exposed command/operation set,
- a vendor pin change (FFmpeg, the in-repo AVTX `tx` subset, or Audacity),
- a license / provenance hash change,
- an expansion of the editing workflow beyond the currently anchored scope.

## Cross-Phase Consistency Note (Phase 6)

The Phase 4 (`20260608-104845`) and Phase 5 (`20260608-104906`) artifacts were refreshed after the Phase 6 compliance artifact (`20260608-102028`). The earlier Phase 6 window remains authoritative without a re-shoot because every Phase 6 input is unchanged since that capture:

- FFmpeg pin `bf608f16fd6772b1977a2637e8ab49644f6b5eb5` (clean),
- Audacity `3.7.8` pin `522b48fcaeb86d78d0e1f944f80c060af3527728` (clean),
- pinned FFmpeg / AVTX / Audacity license + provenance hashes,
- AVTX subset upstream marker `FFmpeg n6.1`,
- the pristine-manifest bridge build flow (`build_avtx_bridge_win64.bat`).

Phase 6 is re-shot only when one of the Scoped-Closure triggers above changes a compliance input. The later Phase 4/5 refresh did not touch any compliance input, so no Phase 6 re-shoot was required.

## Intentionally Open Tracks

These are open by decision, not by omission:

1. Broader AVTX editing-workflow expansion beyond the scoped `mdct-edit-preview` / `mdct-edit-preview-range` anchor (Phase 5 follow-on value decision).
2. Audacity headless extraction boundary: still vendored and analyzed only, with no proven narrow headless wrapper. Tracked in `source-reuse-status-2026-06-01.md` and `audacity-spectrumcache-extraction-audit-2026-06-01.md`.
3. Editing-feedback worker commands (`mark-dirty-range`, `recompute-range`): deferred unless editing feedback re-enters scope.

## Verified Snapshot

- Working tree clean at branch tip; vendor pins match the Phase 6 expected values above and report clean status.
- FFTW remains the canonical primary spectral / query core; AVTX is the accepted auxiliary transform and editing-preview path; Audacity remains reference-only.

## showspectrumpic Compute-Core Gate — CLOSED (2026-06-24)

The CLI compute-core parity plan ([cli/spec/showspectrum-cli-plan.md](../../../../cli/spec/showspectrum-cli-plan.md),
ledger [showspectrum-cli-progress.json](../../../../cli/spec/showspectrum-cli-progress.json))
is complete: all 20 steps `done`. The compute core mirrors ffmpeg `showspectrumpic`
*computation* (no UI chrome) on one shared FFTW kernel used by both the one-shot CLI
and the JSON worker.

- **Acceptance harness** `cli/scripts/run-parity-tests.ps1` -- `-Suite all` green:
  ledger (DAG), unit (closed-form numeric), golden (deterministic regression),
  structural (non-blocking), contract (worker JSON regression).
- **Parameters** (ported from vendored ffmpeg `avf_showspectrum.c` / `window_func.h`):
  intensity scale family, 21-window set, gain/drange/limit/start/stop/saturation,
  data magnitude/phase/uphase/reassign, fscale lin/log, mode combined/separate.
- **Outputs**: JSONL + binary float32 matrix + JSON manifest (SHA-256) + optional
  parity BMP raster.
- **Long-file**: streaming bounded-memory STFT, overview pyramid, budgeted LRU cache.
- **Golden corpus**: compact binary manifests (sha256-locked) over a sampled
  cross-product of the 7 R5A fixtures; structural tolerances + reference policy in
  `cli/spec/parity-tolerances.json`.
- **Worker contract** unchanged except additive echoes (scoped-closure preserved).
- **Deferred (additive, tracked)**: worker get-tile by time/zoom + pyramid, budgeted
  cache in the worker, worker export-matrix -- see
  [cli/spec/worker-integration-plan.md](../../../../cli/spec/worker-integration-plan.md).

## Audacity Full-Parity Gate — CLOSED (2026-06-25)

Follow-on plan ([cli/spec/audacity-parity-plan.md](../../../../cli/spec/audacity-parity-plan.md),
ledger [audacity-parity-progress.json](../../../../cli/spec/audacity-parity-progress.json))
is complete: all steps `done`. Extends the compute core to **full Audacity spectrogram
parity** on the single FFT (FFTW) -- ported the algorithm/formulas from Audacity 3.7.8
rather than linking AU3's FFT (decision DA1), with reproducible provenance in
`cli/spec/au3-reference/` (SHA-256 manifest, DA2).

- **Frequency scales** `mel`/`bark`/`erb`/`period` (ported from AU3 `NumberScale.h`).
- **Pitch (EAC)** data mode (enhanced autocorrelation, ported from AU3 `Spectrum.cpp`
  onto FFTW; Tolonen & Karjalainen 2000).
- **Zero-padding factor** (FFT length = window x factor; forced to 1 for EAC).
- **Gaussian windows** `gauss25`/`gauss35`/`gauss45` (ported from AU3 `FFT.cpp`); all 10
  Audacity spectrogram windows are now reachable -- no window gap.
- **Acceptance** `run-parity-tests.ps1 -Suite all` green: ledger, unit (115 closed-form +
  13 FFTW stream incl. EAC synthetic + zero-padding), golden 55, structural non-blocking,
  contract (worker additive: `fscale` mel/bark/erb/period, `data=pitch`,
  `zeroPaddingFactor`, response `fftLength`).
- **Gates**: golden regression + closed-form/synthetic unit are primary; structural vs
  Audacity captures stays non-blocking (D6; no new captures generated). Worker/CLI
  contracts updated additively (scoped-closure preserved).
- This closes the backend prerequisite for the Spectrogram UI plan (Plan B).
