# Worker Integration Plan (follow-on to showspectrum-cli)

Status: **complete** — W2, W3, W1 all done (2026-06-24)
Created: 2026-06-23
Parent plan: [showspectrum-cli-plan.md](showspectrum-cli-plan.md)
Authoritative parent ledger: [showspectrum-cli-progress.json](showspectrum-cli-progress.json)

## Purpose

Expose the Phase 2–4 capabilities through the **long-lived JSON worker**
([SpectrumCoreFftwWorkerProbe.pas](../SpectrumCoreFftwWorkerProbe.pas)) — the process
the eventual Audacity-style UI drives over stdin/stdout. The compute kernel is
already unified (both the one-shot CLI and the worker compute via `TFftwAnalysis` +
the single config projection), and these capabilities exist and are unit/golden-tested
in the **core units** and the **one-shot CLI**. The items below are the *additive,
higher-level* worker features that were deliberately deferred during Phases 3–4 to
keep the worker contract maximally stable while the core matured.

All work here is **additive** to the worker contract
([fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)) — existing commands
and response keys stay unchanged, so the scoped-closure gate
([gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md))
remains green. No change to canonical numeric values.

## Why deferred (provenance)

Recorded in the parent ledger `log[]`:
- S3.1 — worker `export-matrix` deferred (one-shot `--format binary` delivered the
  binary matrix; the plan allowed the `/` alternative).
- S4.2 — worker `get-tile` by `(timeStart,timeEnd,zoom)` + pyramid deferred.
- S4.3 — wiring the budgeted cache into the worker deferred.

## Reusable pieces (already built + tested)

- [SpectrumCoreMatrixWriter.pas](../core/SpectrumCoreMatrixWriter.pas) — binary blob +
  JSON manifest + SHA-256 (spec: [matrix-output-contract.md](matrix-output-contract.md)).
- [SpectrumCoreOverview.pas](../core/SpectrumCoreOverview.pas) — `TOverviewPyramid`
  (max-pool time tiers + `TileForTimeRange(fullRange, zoom)`).
- [SpectrumCoreTileCache.pas](../core/SpectrumCoreTileCache.pas) — budgeted LRU cache.
- One-shot `--format binary` / `--emit-raster` and `EmitAnalysisFrames` in
  [SpectrumCore.pas](../SpectrumCore.pas) as reference implementations.

## Work items

### W2 — worker `get-tile` by `(timeStart, timeEnd, zoom)` + overview pyramid  (UI-critical: time slider) — DONE 2026-06-24
- Delivered: `HandleGetTile` accepts `timeStartSec`/`timeEndSec` (mapped via the new public
  `TFftwAnalysis.FrameIndexAtTime`) and an optional `zoom`; `WriteTileResponse` max-pools the
  full-resolution tile via the tested `TOverviewPyramid` and emits tier `zoom`, echoing
  `zoom` + `emittedFrameCount`. Additive (existing `frameStart`/`frameCount` path unchanged;
  `zoom = 0` byte-identical to the legacy response). Contract doc updated.
- Verified (contract suite): get-tile by time @zoom0 == frame-range tile (max diff 0);
  get-tile @zoom1 == max-pool of adjacent frame pairs (4 frames; frame0 = max of full 0,1).
  Implementation note: the pyramid is built per request over the requested range (W3 will add
  the byte-budgeted result cache).

### W3 — budgeted tile cache in the worker — DONE 2026-06-24
- Delivered: a module-level `TTileCache` caches whole **full-resolution** tiles (keyed by
  an FNV-1a hash of range/display-bins/data/fscale/frequency-gain/analysis-identity; zoom is
  applied afterwards from the cached full-res tile) in front of the Audacity-derived
  row-reuse `TViewportCache` (the two coexist). Budget set per analysis via the optional
  `open-analysis` field `tileCacheBudgetBytes` (default 8 MiB); reset on open/close. Each
  `get-tile` echoes `tileCacheHit` + `tileCacheBytes`/`tileCacheCount`/`tileCacheEvictions`.
- Verified (contract suite, 1024-byte budget): repeat request -> `tileCacheHit:true`; churn
  forces evictions with bytes <= budget; an evicted tile is recomputed bit-identically
  (max diff 0).

### W1 — worker `export-matrix` command — DONE 2026-06-24
- Delivered: `export-matrix` writes `<out>.bin` + `<out>.json` for the current analysis via
  `SpectrumCoreMatrixWriter` (combined -> `channels:1`; linear magnitude / phase radians,
  display-bin map resolved exactly like the one-shot binary path), returning
  `{ok, blob, manifest, channels, frames, bins, valueSemantics, sha256}`.
- Verified (contract suite): the worker blob sha256 equals the one-shot
  `--format binary --scale linear` blob for the same fixture/window/hop (83 x 1025,
  sha256 match) -- byte-identical because both share `TFftwAnalysis` + the matrix writer.
- Note: per-channel `separate` planes still go through the one-shot (the probe analysis is
  single-channel); revisit if the UI needs multi-channel export through the worker.

## Acceptance

`contract` suite green against the extended worker (existing keys/commands unchanged)
+ a new harness check per item + the worker-tile-vs-one-shot cross-check still
bit-exact. Update [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
additively for each new command/field.

## Suggested order & resume

W2 (UI-critical) → W3 (rides on W2) → W1. Each item: implement, update the worker
contract doc, add a harness check, run `run-parity-tests.ps1 -Suite contract` (+ the
new check), commit with a `W#` id. When all three are done, note completion in the
parent ledger `log[]`.
