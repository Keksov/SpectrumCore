# SpectrumCore Repo Inventory (C1.1)

Date: 2026-06-26 · Plan: [repo-structure-cleanup-plan.md](repo-structure-cleanup-plan.md)

Classification of every notable entry: **source** (ours), **binding** (3rd-party API in
Pascal, ours-maintained), **research**, **script/cfg**, **generated** (ignored,
regenerable), **junk**.

## Top level
| Entry | Kind | git | Notes |
|---|---|---|---|
| `README.md`, `.gitignore`, `.vscode/`, `.venv/` | misc | mixed | `.venv` ignored |
| `cli/` | mixed | — | the app + tests + spec + scripts (224 MB tree) |
| `lib/` | mixed | — | bindings + research + build infra + caches (19 GB tree) |

## `cli/` (the compute core app)
| Path | Kind | Notes |
|---|---|---|
| `cli/core/*.pas` (14) | **source** | compute units: AnalysisConfig, Fft, FftwAnalysis, MatrixWriter, NumberScale, Overview, PitchEac, Raster, Sha256, Stft, StreamingStft, TileCache, ViewportCache, WavReader |
| `cli/SpectrumCore.pas` | **source/app** | one-shot CLI |
| `cli/SpectrumCoreFftwWorkerProbe.pas` | **source/app** | JSON worker |
| `cli/SpectrumCoreViewportCacheProbe.pas` | **source/app** | probe |
| `cli/tests/` (59) | **source/test** | unit/stream test `.pas` + `fixtures/` (7 wav) + `golden/` (jsonl + binary manifests) |
| `cli/spec/` (26) | **source/spec** | plans, contracts, parity-matrix/tolerances, `au3-reference/` (AU3 provenance) |
| `cli/scripts/run-parity-tests.ps1` | **script** | acceptance harness |
| `cli/scripts/extract-au3-reference.ps1`, `extract-uos-bindings.ps1` | **script** | reproducible imports |
| `cli/scripts/project_status_probe.py`, `copilot_session_digest.py`, `__pycache__/*` | **script/junk** | py utilities; `__pycache__` is junk (should be ignored) |
| `cli/*.bat` (5) | **script** | build_x64, build_fftw_worker_probe_x64, build_stream_tests_x64, build_uos_smoke_x64, build_viewport_cache_probe_x64 |
| `cli/fpc-x64.cfg` | **cfg** | has **stale** `-Fucommon` (no such dir) + `-Fuvendor\uos` (uos now in lib/uos) |
| `cli/build/` | generated | exes/dcu (partly ignored) |
| `cli/tmp/` (207 MB) | generated | ignored |

## `lib/` (bindings + research + build infra)
| Path | Kind | Notes |
|---|---|---|
| `lib/src/*.pas + *.inc` (11) | **binding/source** | FFTW (`SpectrumCoreFftw3f` + `.inc`), AVTX (`SpectrumCoreAvtx*` + `.inc`), backends, transform kernel, aux transforms |
| `lib/uos/*.pas` (4) + `lib/uos/win64/*.dll` (3) + MANIFEST/README | **binding** | uos decoder bindings (our subset) |
| `lib/tests/` (4) | **source/test** | `SpectrumCoreKernelTests.pas` + C benches/dumps |
| `lib/patches/` (6) | **source** | AVTX + Audacity patches + pristine sha |
| `lib/audacity/` (349 MB tree; **~21 MB tracked**) | **research** | `3.7.8/research/{ffmpeg,audacity}` rasters (~20.6M BMP + ~0.6M PNG, DC3: untrack), `master/research/comparison/*` docs (**keep**: gate-consolidation, backend-research-decision, R5A baseline, manifests/jsonl), `3.7.8/scripts/generate-*.ps1` (**keep**); `master/build` 223 MB **ignored** |
| `lib/build/` (6.8 GB) | generated | ignored (ffmpeg/fftw/audacity build trees) |
| `lib/b/` (9.5 GB) | generated | ignored (conan home cache) |
| `lib/vendor/` (2.0 GB) | 3rd-party | ignored (full Audacity 3.7.8 + FFmpeg source; the import scripts read from here / GnauralCore) |
| `lib/*.bat` (build_audacity.bat_, build_avtx_bridge_win64, build_ffmpeg, build_fftw_static_win64, run_kernel_tests_x64, run_avtx_*) | **script** | scattered in lib root |
| `lib/run_avtx_*.ps1` (2) | **script** | scattered |
| `lib/fpc-x64.cfg` | **cfg** | duplicate of cli cfg (`-Fusrc -Futests`) |
| `lib/tmp_dumpbin_audacity.bat`, `lib/tmp_dumpbin_runtime_dlls.bat` | **junk** | one-off dumpbin helpers |
| `lib/build_audacity.bat_` | **junk** | malformed name (trailing `_`) |
| `lib/a.exe` | **junk** | stray exe (ignored via `*.exe`) |

## Summary
- **Source/binding/test/spec/script (the real project):** small — `cli/{core,tests,spec,scripts}` + 3 apps + `lib/{src,uos,tests,patches}` + scripts/cfgs.
- **Research tracked:** ~21 MB (rasters → untrack per DC3; small docs/manifests/scripts → keep).
- **Generated/ignored (~18 GB):** `lib/b`, `lib/build`, `lib/vendor`, `lib/audacity/master/build`, `cli/tmp`, `cli/build/*` → `clean.ps1` (DC2).
- **Junk to remove:** `lib/tmp_dumpbin_*.bat`, `lib/build_audacity.bat_`; `cli/scripts/__pycache__` (ignore).
- **Cfg debt:** two `fpc-x64.cfg`; stale `-Fu` entries in `cli/fpc-x64.cfg`.
