# AVTX Value Probe

## Question

Does `FFmpeg/libavutil AVTX` materially improve `SpectrumCore` beyond what an `FFTW`-backed spectral worker already provides, **and** can it do so under the monolithic exe requirement?

This probe is intentionally narrow. It does **not** ask whether AVTX is a good transform library in general. It asks whether its broader transform-family surface changes the shipped product enough to justify a second backend path.

## Phase 0 Identity Gate (2026-06-07)

Resolved scope for this probe:

1. The current in-repo AVTX path is a **project-local subset** under `SpectrumCore\lib\vendor\avtx\tx` plus a local bridge under `SpectrumCore\lib\vendor\avtx\bridge`.
2. This subset is pinned to FFmpeg `n6.1` **semantics and naming** (`tx.h`-aligned) but is **not** a verbatim `libavutil/tx` import.
3. In this document, "technical reuse" means worker-level reuse of this in-repo subset/bridge path, not direct binary-level reuse of upstream FFmpeg objects.
4. If the project switches Candidate C to direct upstream `libavutil/tx` linkage, reopen licensing/provenance and static-link gates as a new decision branch.

Phase 0 verdict for the current path: **CLOSED**.

Entry condition for Phase 1 parity work: compare the in-repo subset outputs against a real FFmpeg `tx` reference implementation using the current upstream pin in `vendor/avtx/tx/UPSTREAM.md` (default `n6.1` unless that pin is intentionally updated).

## Phase 1 Correctness Snapshot (2026-06-07)

Current parity harness entrypoints:

- `SpectrumCore/lib/run_avtx_ffmpeg_tx_parity_win64.bat`
- `SpectrumCore/lib/run_avtx_ffmpeg_tx_parity_win64.ps1`

Current result on this workspace build:

1. Full parity now passes on the complete `len=4/8/16` grid for all transform cases (`dct-forward`, `dst-forward`, `dst-inverse`, `mdct-forward`, `imdct-half`, `imdct-full`).
2. Current strict summary is `PASS (18/18 vectors, global max delta 4.77e-7, tolerance 1e-5)`.
3. No case-specific tolerance was introduced; parity remains on the single global tolerance (`1e-5`).
4. `imdct-half` mismatch was closed after fixing the AVTX inverse-half indexing semantics in the bridge source and rebuilding `libavtx_bridge.a`.
5. `imdct-full len=4` was restored (no longer excluded). In this environment, FFmpeg SIMD path can segfault there; the reference dumper now forces scalar tx dispatch via `av_force_cpu_flags(0)` for stable deterministic comparison runs.
6. Debugger availability is confirmed and documented for this branch: `C:\bin\msys64\usr\bin\gdb.exe`.
7. Captured `gdb` backtrace for the prior `imdct-full len=4` crash points to FFmpeg SIMD route (`ff_tx_fft2_float_sse3 -> ff_tx_mdct_inv_float_c -> ff_tx_mdct_inv_full_float_c`).

Saved runner outputs live under:

- `SpectrumCore/lib/build/avtx-ffmpeg-tx-parity-win64/ffmpeg_tx_vectors.tsv`
- `SpectrumCore/lib/build/avtx-ffmpeg-tx-parity-win64/avtx_bridge_vectors.tsv`

Phase 1 gate verdict for the current build: **CLOSED** (strict parity achieved on the full planned case grid without tolerance relaxation).

## Phase 2 Performance Snapshot (2026-06-08)

Current performance harness entrypoints:

- `SpectrumCore/lib/run_avtx_phase2_perf_win64.bat`
- `SpectrumCore/lib/run_avtx_phase2_perf_win64.ps1`

Current result on this workspace build:

1. `MDCT/IMDCT`, `DCT`, and `DST` kernels use FFT-based fast paths with fallback to the previous naive implementations.
2. `DST` fast path remains based on a non-power-of-two DFT route, now with an additional even-length decomposition before Bluestein plus chirp reuse in the local DFT helper, reducing constant-factor cost while preserving strict parity.
3. Correctness stayed green after optimization: parity remains `PASS (18/18 vectors, global max delta 4.77e-7, tolerance 1e-5)`.
4. Current growth classification is now uniform for both APIs:
	- `dct-forward`, `dst-forward`, `dst-inverse`, `mdct-forward`, `imdct-half`, `imdct-full`: **O(N log N)-like** for both `direct` and `execute`.
5. At `len=2048`, direct-call timing is now approximately:
	- `dct-forward`: `609197.66 ns/call`
	- `dst-forward`: `7304718.75 ns/call`
	- `dst-inverse`: `7249043.75 ns/call`
	- `mdct-forward`: `677811.72 ns/call`
	- `imdct-half`: `664795.31 ns/call`
	- `imdct-full`: `635073.44 ns/call`
6. Execute-vs-direct overhead at `len=2048` remains close to `1.0x` (`0.99x..1.07x`), so bridge dispatch is still not the dominant cost.

Saved runner outputs live under:

- `SpectrumCore/lib/build/avtx-phase2-perf-win64/avtx_bridge_perf.tsv`
- `SpectrumCore/lib/build/avtx-phase2-perf-win64/avtx_bridge_perf_summary.json`

Phase 2 gate status: **CLOSED** (all planned transform families now show `O(N log N)-like` growth with strict parity preserved).

## What Counts As Value

AVTX passes this probe only if both conditions are met:

1. static/object linkage into the final exe is plausible for the required FFmpeg subset;
2. at least one of these product-value cases is demonstrated with a concrete product-level use case:

1. `MDCT` support enables a planned feature that cannot be closed cleanly with the FFTW-first spectral worker.
2. `DCT` or `DST` support materially simplifies a planned feature, not just a hypothetical one.
3. A mixed backend (`FFTW` for spectral core, `AVTX` for other transform families) remains compatible with the same worker/query contract and does not force a second canonical data model.

## What Does Not Count

These are not enough on their own:

1. AVTX supports more transform families on paper.
2. AVTX could theoretically be useful later.
3. AVTX avoids depending on FFTW in some future build profile.

## Minimum Evidence

1. One concrete planned feature mapped to `MDCT`, `DCT`, or `DST`.
2. One minimal integration sketch showing how that transform family fits into the same worker architecture.
3. One explicit statement of what extra product capability is unlocked.
4. One explicit statement that point/area query and editing feedback for the spectral path stay unchanged.
5. One static-link sketch identifying the minimal FFmpeg objects/libs needed for the monolithic exe.

## Pass / Fail Rule

- **PASS**: AVTX broadens the shipped feature set without weakening the queryable spectral worker model and without breaking the monolithic exe requirement.
- **FAIL**: AVTX is only broader in theory, or requires a linkage/deployment shape that violates the monolithic exe requirement.

## Current Bias

Until this probe passes, `FFTW` remains the preferred primary spectral core and `AVTX` remains auxiliary.

## Current Status Snapshot

As of `2026-06-01`, the engineering-side reuse question is already partly answered:

- a project-local FFmpeg `tx` subset is vendored under `SpectrumCore\lib\vendor\avtx`;
- the subset is wrapped by the stable bridge/Pascal layer in `SpectrumCore\lib\src`;
- native library tests already validate routing and numeric execution for `MDCT`, `IMDCT`, `DCT`, and `DST` through the SpectrumCore kernel.

That means the question is **no longer** whether AVTX can be reused technically inside SpectrumCore. It already can.

The still-open question is narrower:

- which concrete shipped feature becomes stronger because those auxiliary transforms exist?

Current answer:

- the worker now exposes a concrete AVTX-facing command, `aux-transform`, on the same JSON process boundary as the FFTW spectral path;
- the first selected feature hook is `MDCT/IMDCT`, with `DCT/DST` available on the same auxiliary request surface;
- the first higher-level product-side capability is now also proven: `mdct-edit-preview` takes PCM samples, performs MDCT forward, applies simple coefficient edits, and returns full IMDCT preview samples plus `peakAbs`/`rms` without changing the FFTW-owned spectral path;
- that same `mdct-edit-preview` path can now source its input window from an active FFTW analysis session by `analysisId` plus `timeSec` or `frameIndex`, which proves the first direct bridge from the canonical worker selection/time mapping into AVTX preview/resynthesis;
- current monolithic-link sketch is concrete in the probe binary: `SpectrumCoreFftwWorkerProbe.exe` links `libfftw3f.a`, `libavtx_bridge.a`, and `libucrt.a`, with AVTX isolated behind the project-local bridge archive built from the vendored tx subset;
- the FFTW worker still remains the only canonical spectral/query path;
- therefore the AVTX value probe is no longer blocked on either “no product hook exists” or “no higher-level capability exists”; the remaining open question is how far this analysis-coupled preview/resynthesis path should be integrated into a larger editing workflow.

Current verdict:

- **technical reuse**: proven
- **initial worker-visible feature hook**: proven
- **first higher-level product-value case**: proven
- **analysis-coupled preview path**: proven
- **broader product-value case**: partially open
- **promotion beyond transform-layer-only status**: justified