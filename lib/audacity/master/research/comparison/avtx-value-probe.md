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

## Phase 3 Link Gate Snapshot (2026-06-08)

Current link/ABI result on this workspace build:

1. `SpectrumCore/cli/build_fftw_worker_probe_x64.bat` now rebuilds `SpectrumCoreFftwWorkerProbe.exe` successfully with product-local native static bindings enabled.
2. The AVTX static include path now links `avtx_bridge`, `m`, `ucrt`, and `msvcrt`; in this FPC+MinGW environment, adding `msvcrt` closes unresolved `calloc`/`sincos` from `libavtx_bridge.a` during final link.
3. Import-table inspection (`objdump -p`) on the rebuilt exe reports only system runtime DLLs and no `libfftw3f.dll` or `avtx_bridge.dll` dependency.
4. Runtime smoke checks on the rebuilt probe are green: both `cmd="aux-transform"` and `cmd="mdct-edit-preview"` return `binding:"native-static"` with valid outputs.

Phase 3 gate status: **CLOSED** for the current baseline static-link and ABI proof.

## Phase 4 Coverage Snapshot (2026-06-08)

Current coverage result on this workspace build:

1. A single worker run exercised canonical spectral commands (`open-analysis`, `point-query`, `area-query`, `get-tile`, `close-analysis`) and AVTX auxiliary commands in one session.
2. `aux-transform` operation coverage is complete for the current worker-exposed set: `dct-forward`, `dct-inverse`, `dst-forward`, `dst-inverse`, `mdct-forward`, `mdct-inverse`, `mdct-inverse-full`.
3. `mdct-edit-preview` and `mdct-edit-preview-range` both executed successfully with `backend="avtx"`, `role="auxiliary"`, and `binding="native-static"`.
4. Flag coverage includes `full-output` on `mdct-inverse` (`effectiveFlags` confirms the path).
5. Summary verdict from the saved run is `gateVerdict: PASS` with `allResponsesOk: true`.

Saved coverage artifacts live under:

- `SpectrumCore/lib/build/avtx-phase4-coverage-win64/20260608-104845/phase4_payload.jsonl`
- `SpectrumCore/lib/build/avtx-phase4-coverage-win64/20260608-104845/phase4_worker_output.jsonl`
- `SpectrumCore/lib/build/avtx-phase4-coverage-win64/20260608-104845/phase4_summary.json`

Phase 4 gate status: **CLOSED** for the current scoped worker coverage baseline.

## Phase 6 Compliance Snapshot (2026-06-08)

Current compliance result on this workspace build:

1. License/provenance hashes match pinned expected values for:
	- `SpectrumCore/lib/vendor/FFmpeg/{LICENSE.md, README.md, RELEASE}`
	- `SpectrumCore/lib/vendor/avtx/{README.md, tx/UPSTREAM.md}`
	- `SpectrumCore/lib/vendor/audacity/3.7.8/LICENSE.txt`
2. Vendored source pins are confirmed and clean:
	- `SpectrumCore/lib/vendor/FFmpeg` at `bf608f16fd6772b1977a2637e8ab49644f6b5eb5` (`clean`)
	- `SpectrumCore/lib/vendor/audacity/3.7.8` at `522b48fcaeb86d78d0e1f944f80c060af3527728` (`clean`)
3. AVTX subset upstream marker remains pinned to `FFmpeg n6.1` in `tx/UPSTREAM.md`.
4. Pristine-manifest integrity flow is validated through the canonical bridge build script (`build_avtx_bridge_win64.bat`): baseline verification message is present and build exit code is `0`.
5. Product boundary marker (`standalone GPL CLI utility`) remains present in the decision document, keeping the process-boundary compliance model explicit.

Saved compliance artifacts live under:

- `SpectrumCore/lib/build/avtx-phase6-compliance-win64/20260608-102028/phase6_compliance_summary.json`
- `SpectrumCore/lib/build/avtx-phase6-compliance-win64/20260608-102028/phase6_build_status.json`
- `SpectrumCore/lib/build/avtx-phase6-compliance-win64/20260608-102028/phase6_build_avtx_bridge_log.txt`

Phase 6 gate status: **CLOSED** for the current scoped compliance baseline.

### Cross-phase consistency (Phase 6 window)

The Phase 4 (`20260608-104845`) and Phase 5 (`20260608-104906`) snapshots were refreshed after this Phase 6 capture (`20260608-102028`). The earlier Phase 6 window stays authoritative without a re-shoot because every compliance input is unchanged since that capture: the FFmpeg and Audacity git pins (and their clean status), the pinned license/provenance hashes, the AVTX subset upstream marker (`FFmpeg n6.1`), and the pristine-manifest bridge build flow. Phase 6 is re-shot only when one of those compliance inputs changes; the later Phase 4/5 refresh did not touch any of them. The consolidated gate ledger is recorded in `gate-consolidation-status-2026-06-08.md`.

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

## Phase 5 Closure Criteria (Editing Workflow)

The value gate is considered closed only when all required checks below are explicitly satisfied with saved artifacts.

Required checks:

1. **Feature contract freeze**
	- Choose one promoted workflow as the AVTX value anchor (currently expected: analysis-coupled `mdct-edit-preview` / `mdct-edit-preview-range`).
	- Freeze request/response fields used by that workflow and record the canonical payload examples in this document.
2. **User-visible capability delta**
	- Document one concrete shipped capability unlocked by AVTX in worker terms (not library terms), with a short before/after statement.
	- The statement must explain why the same capability is not already closed by the FFTW-only spectral path without adding a second transform route.
3. **Worker-model compatibility proof**
	- Show that canonical spectral commands (`open-analysis`, `get-tile`, `point-query`, `area-query`) remain unchanged in ownership and semantics.
	- Show that AVTX editing preview remains auxiliary and does not create a second canonical analysis store.
4. **Determinism and stability proof**
	- Repeated identical requests for the promoted AVTX workflow must stay numerically stable in the saved run log.
	- Any tolerance used for this proof must be declared once and applied uniformly.
5. **Operational budget declaration**
	- Declare one baseline runtime budget for the promoted workflow (request size and expected latency class) and save one measured run under the current toolchain.
	- The gate can close only if the measured run is recorded together with environment/toolchain notes.

Required closure artifacts:

1. One dated evidence block in this file containing: command payload(s), output excerpt(s), and verdict per required check.
2. One saved runtime artifact path under `SpectrumCore/lib/build/...` for the promoted workflow run.
3. One cross-reference update in `backend-research-decision.md` stating whether the AVTX value gate is closed or still open.

Until the above package is complete, status remains: **value gate open**.

## Phase 5 Evidence Block Template (Fill-In)

Copy the template below into this document for each closure attempt.

### Evidence Block - YYYY-MM-DD

Run metadata:

1. Promoted AVTX workflow anchor: `mdct-edit-preview` / `mdct-edit-preview-range`
2. Worker binary: `<path to SpectrumCoreFftwWorkerProbe.exe>`
3. Build command used: `<exact command>`
4. Runtime command used: `<exact command>`
5. Runtime artifact path: `SpectrumCore/lib/build/avtx-phase5-value-win64/<timestamp>/...`
6. Toolchain note: `<FPC version, MinGW path, notable env flags>`

Capability delta statement (required):

1. Before (FFTW-only path): `<what user-visible workflow could not be closed cleanly>`
2. After (with AVTX auxiliary path): `<what now works and how it appears on the worker boundary>`
3. Why FFTW-only is insufficient for this exact workflow: `<short technical reason>`

Canonical payload examples (freeze this contract):

```json
{"cmd":"open-analysis","input":"cli/build/x64/test_sine440.wav","analysisId":"phase5-mdct"}
{"cmd":"mdct-edit-preview","analysisId":"phase5-mdct","frameIndex":64,"sampleCount":2048,"gain":0.8,"muteStart":32,"muteCount":16}
{"cmd":"mdct-edit-preview-range","analysisId":"phase5-mdct","frameStart":64,"frameEnd":96,"frameStep":8,"sampleCount":2048,"gain":0.8,"muteStart":32,"muteCount":16}
{"cmd":"close-analysis","analysisId":"phase5-mdct"}
{"cmd":"quit"}
```

Output excerpt checklist (required):

1. `binding` reports `native-static` for AVTX workflow calls.
2. `backend` and `role` remain AVTX auxiliary values for AVTX workflow calls.
3. `analysisId` handling is stable across open/edit-preview/range/close sequence.
4. At least one repeated identical request pair is included for determinism comparison.

Worker-model invariants statement (required):

1. `open-analysis`, `get-tile`, `point-query`, and `area-query` semantics remain canonical FFTW-worker semantics.
2. AVTX preview flow does not create or persist an alternative canonical spectral store.
3. Any changed field is listed explicitly; if none changed, state `no contract changes`.

Required-check verdict table:

| Required check | Evidence reference | Verdict (PASS/FAIL) | Notes |
| --- | --- | --- | --- |
| Feature contract freeze | `<payload section + output excerpt>` | `<PASS/FAIL>` | `<note>` |
| User-visible capability delta | `<before/after statement>` | `<PASS/FAIL>` | `<note>` |
| Worker-model compatibility proof | `<invariants statement + command outputs>` | `<PASS/FAIL>` | `<note>` |
| Determinism and stability proof | `<repeated request diff or metric>` | `<PASS/FAIL>` | `<tolerance + result>` |
| Operational budget declaration | `<timed run artifact + environment note>` | `<PASS/FAIL>` | `<latency class>` |

Closure decision line:

`Phase 5 value gate verdict: <OPEN/CLOSED> - <one-sentence reason>.`

### Evidence Block - 2026-06-08 (run 20260608-104906)

Run metadata:

1. Promoted AVTX workflow anchor: `mdct-edit-preview` / `mdct-edit-preview-range`.
2. Worker binary: `SpectrumCore/cli/build/x64/SpectrumCoreFftwWorkerProbe.exe`.
3. Build command used: `SpectrumCore/cli/build_fftw_worker_probe_x64.bat`.
4. Runtime command used: JSONL payload piped to `SpectrumCoreFftwWorkerProbe.exe` from `SpectrumCore/cli`.
5. Runtime artifact path: `SpectrumCore/lib/build/avtx-phase5-value-win64/20260608-104906/`.
6. Toolchain note: FPC `3.3.1` (`VendorsCore/fpc/fpc-main/bin/x86_64-win64/fpc.exe`), MinGW root `c:\bin\msys64\mingw64`.

Capability delta statement:

1. Before (FFTW-only path): the worker had no dedicated MDCT coefficient-domain preview/resynthesis contract on top of analysis-window selection.
2. After (with AVTX auxiliary path): the worker can run analysis-coupled `mdct-edit-preview` and `mdct-edit-preview-range` requests, returning edited coefficient previews plus resynthesized sample windows (`previewSamples`), `peakAbs`, and `rms` on the same JSON worker boundary.
3. Why FFTW-only is insufficient for this exact workflow: FFTW covers FFT/STFT primitives for canonical spectral queries, but does not itself provide the MDCT/IMDCT auxiliary route used here for coefficient-domain preview/resynthesis.

Canonical payload snapshot used in this run:

```json
{"cmd":"open-analysis","input":"build/x64/test_sine440.wav","analysisId":"phase5-mdct"}
{"cmd":"point-query","analysisId":"phase5-mdct","timeSec":0.10,"frequencyHz":440.0}
{"cmd":"area-query","analysisId":"phase5-mdct","timeStartSec":0.09,"timeEndSec":0.11,"freqStartHz":420.0,"freqEndHz":460.0}
{"cmd":"get-tile","analysisId":"phase5-mdct","frameStart":0,"frameCount":2}
{"cmd":"mdct-edit-preview","analysisId":"phase5-mdct","frameIndex":64,"sampleCount":2048,"gain":0.8,"muteStart":32,"muteCount":16}
{"cmd":"mdct-edit-preview","analysisId":"phase5-mdct","frameIndex":64,"sampleCount":2048,"gain":0.8,"muteStart":32,"muteCount":16}
{"cmd":"mdct-edit-preview-range","analysisId":"phase5-mdct","frameStart":64,"frameEnd":96,"frameStep":8,"sampleCount":2048,"gain":0.8,"muteStart":32,"muteCount":16}
{"cmd":"close-analysis","analysisId":"phase5-mdct"}
{"cmd":"quit"}
```

Output excerpts (selected fields):

```json
{"ok":true,"cmd":"open-analysis","analysisId":"phase5-mdct","binding":"native-static","windowSize":2048,"hopSize":512}
{"ok":true,"cmd":"point-query","analysisId":"phase5-mdct","frameIndex":7,"binIndex":20,"value":0.442242}
{"ok":true,"cmd":"area-query","analysisId":"phase5-mdct","cellCount":4,"peakFrameIndex":7,"peakBinIndex":20,"peakValue":0.442242}
{"ok":true,"cmd":"get-tile","analysisId":"phase5-mdct","frameStart":0,"frameCount":2,"binCount":1025}
{"ok":true,"cmd":"mdct-edit-preview","analysisId":"phase5-mdct","backend":"avtx","role":"auxiliary","binding":"native-static","sourceLength":2048,"logicalCoeffCount":1024,"previewLength":2048}
{"ok":true,"cmd":"mdct-edit-preview-range","analysisId":"phase5-mdct","backend":"avtx","role":"auxiliary","binding":"native-static","itemCount":3}
{"ok":true,"cmd":"close-analysis","analysisId":"phase5-mdct"}
```

Determinism and runtime summary from `phase5_summary.json`:

1. Repeated identical `mdct-edit-preview` requests: `exactMatch=true`, `maxPreviewDelta=0.0`, tolerance `1e-9`, `withinTolerance=true`.
2. Runtime baseline (`open-analysis + mdct-edit-preview-range + close-analysis + quit`, 5 iterations): avg `56.939 ms`, min `48.256 ms`, max `69.414 ms`.

Worker-model invariants statement:

1. Canonical spectral commands (`open-analysis`, `get-tile`, `point-query`, `area-query`) returned normal FFTW-worker responses in the same run.
2. AVTX preview calls remained auxiliary (`backend":"avtx","role":"auxiliary"`) and did not replace or duplicate the canonical spectral store.
3. Contract change statement: `no contract changes` for canonical spectral query commands in this scope.

Required-check verdict table:

| Required check | Evidence reference | Verdict (PASS/FAIL) | Notes |
| --- | --- | --- | --- |
| Feature contract freeze | `phase5_payload.jsonl` + selected output excerpts | PASS | Canonical request/response fields recorded for promoted workflow |
| User-visible capability delta | capability delta statement above | PASS | Adds analysis-coupled MDCT preview/resynthesis workflow |
| Worker-model compatibility proof | same run includes `open-analysis/get-tile/point-query/area-query` outputs | PASS | Canonical spectral semantics unchanged in scope |
| Determinism and stability proof | `phase5_summary.json` deterministic section | PASS | exact match on repeated request pair; max delta `0.0` |
| Operational budget declaration | `phase5_runtime_ms.tsv` + `phase5_summary.json` runtime section | PASS | measured upper-bound class: sub-100 ms sequence on this host |

Closure decision:

`Phase 5 value gate verdict: CLOSED (scoped) - analysis-coupled mdct-edit-preview workflow meets all required checks with saved artifacts on 2026-06-08.`

## Current Bias

After the scoped Phase 5 pass, `FFTW` remains the preferred primary spectral core, and `AVTX` is accepted as an auxiliary editing-preview path within the same worker model.

## Current Status Snapshot

As of `2026-06-01`, the engineering-side reuse question is already partly answered:

- a project-local FFmpeg `tx` subset is vendored under `SpectrumCore\lib\vendor\avtx`;
- the subset is wrapped by the stable bridge/Pascal layer in `SpectrumCore\lib\src`;
- native library tests already validate routing and numeric execution for `MDCT`, `IMDCT`, `DCT`, and `DST` through the SpectrumCore kernel.

That means the question is **no longer** whether AVTX can be reused technically inside SpectrumCore. It already can.

The remaining open question is narrower:

- how far this accepted analysis-coupled preview/resynthesis path should be expanded beyond the current scoped workflow?

Current answer:

- the worker now exposes a concrete AVTX-facing command, `aux-transform`, on the same JSON process boundary as the FFTW spectral path;
- the first selected feature hook is `MDCT/IMDCT`, with `DCT/DST` available on the same auxiliary request surface;
- the first higher-level product-side capability is now also proven: `mdct-edit-preview` takes PCM samples, performs MDCT forward, applies simple coefficient edits, and returns full IMDCT preview samples plus `peakAbs`/`rms` without changing the FFTW-owned spectral path;
- that same `mdct-edit-preview` path can now source its input window from an active FFTW analysis session by `analysisId` plus `timeSec` or `frameIndex`, which proves the first direct bridge from the canonical worker selection/time mapping into AVTX preview/resynthesis;
- current monolithic-link path is now validated in a live rebuild of the probe binary: `SpectrumCoreFftwWorkerProbe.exe` links `libfftw3f.a` and `libavtx_bridge.a` through MinGW CRT libs (`libucrt.a`, `libmsvcrt.a`) and runs without `libfftw3f.dll` or `avtx_bridge.dll` runtime dependencies;
- the FFTW worker still remains the only canonical spectral/query path;
- therefore the AVTX value probe is no longer blocked on either “no product hook exists” or “no higher-level capability exists”; the remaining open question is how far this analysis-coupled preview/resynthesis path should be integrated into a larger editing workflow.

Current verdict:

- **technical reuse**: proven
- **static-link and ABI proof (current baseline)**: proven
- **initial worker-visible feature hook**: proven
- **coverage gate status (scoped worker command/operation coverage)**: closed
- **first higher-level product-value case**: proven
- **analysis-coupled preview path**: proven
- **value gate status (scoped mdct-edit-preview workflow)**: closed
- **compliance gate status (scoped vendor/pin/boundary baseline)**: closed
- **broader workflow expansion beyond current scope**: open
- **promotion beyond transform-layer-only status**: justified

Note: the above verdict is necessary but not sufficient for value-gate closure; closure is governed by the explicit Phase 5 criteria in this document.