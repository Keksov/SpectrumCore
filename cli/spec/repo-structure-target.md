# SpectrumCore Target Structure + Move Map (C2.1 — APPROVAL GATE)

Date: 2026-06-26 · Plan: [repo-structure-cleanup-plan.md](repo-structure-cleanup-plan.md)
Status: **proposal — awaiting owner approval before any move (C3)**

## Key insight (low source risk)
FPC resolves units by **unit name** via `-Fu` search paths, not by file path. So moving
`.pas` files needs **`-Fu`/script/cfg path edits only — no edits to the source units**
(uses clauses are unchanged). `{$I *.inc}` includes move *with* their unit (same dir), so
they keep resolving. The churn is concentrated in **build scripts + fpc cfg + the harness**,
each verified by `-Suite all` after the move.

## Target layout
```
SpectrumCore/
  src/
    core/          <- cli/core            (14 compute units)
    bindings/      <- lib/src             (FFTW + AVTX + backends + kernel + .inc)
      uos/         <- lib/uos             (decoder bindings)
        win64/     <- lib/uos/win64       (per-platform DLLs; later linux-x86_64/, macos-arm64/)
    apps/          <- cli/SpectrumCore.pas, *FftwWorkerProbe.pas, *ViewportCacheProbe.pas
  tests/           <- cli/tests (fixtures/, golden/, *.pas)
    kernel/        <- lib/tests           (kernel tests + C benches)
  spec/            <- cli/spec            (plans, contracts, parity-*, au3-reference/)
  scripts/         <- cli/scripts + cli/*.bat + lib/*.bat + lib/*.ps1 + fpc-x64.cfg (single)
  research/        <- lib/audacity        (rasters untracked per DC3; docs/manifests/scripts kept)
  patches/         <- lib/patches
  lib/             <- UNCHANGED: only the gitignored caches stay here (DC2):
                       b/ (conan), build/ (ffmpeg/fftw/audacity), vendor/ (full source)
  build/
    win64/         <- compiled outputs (was cli/build, lib build outputs)   [ignored]
    tmp/           <- was cli/tmp                                            [ignored]
  README.md  .gitignore
```
Rationale: collapses the blurry `cli`/`lib` split into intent-named top dirs
(`src`/`tests`/`spec`/`scripts`/`research`/`patches`); **`lib/` is repurposed as the
ignored cache root** so the build/conan scripts that write into `lib/b`,`lib/build` are
**untouched** (DC2). Cross-platform-ready (DC7): per-platform `win64/` subdirs, OS-neutral
names, `scripts/` open to `.sh`/`fpmake`/`lazbuild`.

## Move map
| Old | New | Notes |
|---|---|---|
| `cli/core/` | `src/core/` | unit-name resolution; update `-Fu` |
| `cli/SpectrumCore*.pas` (3) | `src/apps/` | update build .bat target paths |
| `lib/src/` | `src/bindings/` | + `.inc` move with units |
| `lib/uos/` | `src/bindings/uos/` (+ `win64/`) | update `extract-uos-bindings.ps1` DestRoot + smoke/worker `-Fu` |
| `cli/tests/` | `tests/` | update harness fixture/golden paths |
| `lib/tests/` | `tests/kernel/` | update `run_kernel_tests` |
| `cli/spec/` | `spec/` | these plan docs move too (refs are relative prose) |
| `cli/scripts/` | `scripts/` | harness + extract scripts |
| `cli/*.bat`, `lib/*.bat`, `lib/*.ps1` | `scripts/` | fix all relative `-Fu`/`-Fl`/`-FE`/`-FU` |
| `cli/fpc-x64.cfg` + `lib/fpc-x64.cfg` | `scripts/fpc-x64.cfg` | **merge to one**; drop stale `-Fucommon`,`-Fuvendor\uos`; set `-Fu` to `..\src\core`,`..\src\bindings`,`..\src\bindings\uos` |
| `lib/audacity/` | `research/audacity/` | rasters untracked (DC3); keep docs/manifests/`generate-*.ps1` |
| `lib/patches/` | `patches/` | |
| `cli/build/`, `cli/tmp/` | `build/win64/`, `build/tmp/` | ignored |
| `lib/b`,`lib/build`,`lib/vendor`,`lib/.gitignore` | **stay in `lib/`** | ignored caches, untouched (DC2) |
| `lib/tmp_dumpbin_*.bat`, `lib/build_audacity.bat_` | **removed** | junk |
| `cli/scripts/__pycache__/` | **removed + ignored** | junk |

## Scripts/configs needing path edits (the real work, done in C3)
- 5 `cli/*.bat` + 5 `lib/*.bat` + 2 `lib/*.ps1`: `-Fu`/`-Fl`/`-FE`/`-FU` + cfg path + targets.
- `cli/scripts/run-parity-tests.ps1`: dirs (`CliDir`→repo-rel), build-bat names/locations,
  fixtures/golden/build/worker-exe paths.
- `extract-au3-reference.ps1` (dest `cli/spec/au3-reference`→`spec/au3-reference`),
  `extract-uos-bindings.ps1` (dest `lib/uos`→`src/bindings/uos`), `build_uos_smoke_x64.bat`.
- Merge two `fpc-x64.cfg` → one (de-dupe toolchain block; fix project `-Fu`).
- References to `lib/audacity/...` in `spec/*` docs (gate doc path) — relative, mostly fine.

## .gitignore consolidation (proposed root `.gitignore`)
```
*.exe *.ppu *.o *.a *.or
build/                      # all compiled outputs + tmp
lib/                        # the cache root (conan b/, build/, vendor/)
__pycache__/ *.pyc
.venv/
# research rasters (DC3): regenerable / archived, not tracked
research/**/*.bmp
research/**/*.png
```
(The current `lib/.gitignore` is absorbed; if `lib/` is fully ignored, ensure nothing
source remains under it after the move.)

## clean.ps1 design (DC2)
`scripts/clean.ps1` — default **dry-run**: lists regenerable caches + sizes
(`lib/b`, `lib/build`, `lib/vendor`, `lib/audacity/master/build` if present, `build/`).
`-Force` removes them (reclaims ~16–18 GB). Never touches `src/`, `spec/`, `research/`
docs, or `lib/.gitkeep`-style markers.

## Execution batching (C3, each step -> `-Suite all` green)
- **C3.1** hygiene: remove junk; untrack rasters (DC3); add `clean.ps1`; consolidate `.gitignore`.
- **C3.2** move scripts → `scripts/` + merge cfg; fix references; rebuild via moved scripts.
- **C3.3** move `src/` (core+bindings+uos+apps); fix `-Fu`/cfg; `-Suite all` + uos smoke + worker.
- **C3.4** move `tests/`, `spec/`, `research/`, `patches/`; fix harness paths; `-Suite all`.

## Open questions for approval
1. Top-dir names OK (`src/bindings` vs `src/lib`; `research/` vs `reference/`)?
2. Keep repurposing `lib/` as the ignored cache root, or rename it (e.g. `.cache/`) — rename
   costs editing the ffmpeg/conan build scripts that write there (more risk). Default: keep `lib/`.
3. `build/` as the single ignored output root (outputs + tmp) — OK?
