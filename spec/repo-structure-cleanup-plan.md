# SpectrumCore Repo Structure Cleanup + Restructure

Status: **complete** (all phases done; new layout green)
Created: 2026-06-26
Authoritative progress ledger: [repo-structure-cleanup-progress.json](repo-structure-cleanup-progress.json)

Goal: tidy the SpectrumCore working tree and move to a clearer, unified layout — before
the Spectrogram UI work begins. Study the tree, agree a target structure, then move
incrementally, keeping the build + acceptance suite green at every step.

## 1. Audit (2026-06-26)

Working tree ≈ **19 GB**, almost all of it gitignored build caches; the tracked project is
small.

| Path | Size | git | Kind |
|---|---|---|---|
| `lib/b` (conan home cache) | 9.5 GB | ignored | generated cache |
| `lib/build` (ffmpeg/fftw/audacity build trees) | 6.8 GB | ignored | generated |
| `lib/vendor` (full Audacity 3.7.8 + FFmpeg source) | 2.0 GB | ignored | third-party source |
| `lib/audacity/master/build` (Audacity build tree) | 223 MB | ignored | generated |
| `lib/audacity` research **tracked** subset | ~21 MB | tracked | research baseline (~20.6M ffmpeg BMP + ~0.6M Audacity PNG + ~0.8M docs) |
| `cli/tmp` | 207 MB | ignored | generated |
| `cli/build` | 13 MB | partly ignored | generated |
| `lib/uos` (our binding subset) | 2 MB | tracked | source |
| `cli/{core,spec,tests,scripts}` + apps, `lib/{src,tests,patches}` | small | tracked | source |

Issues:
1. ~16 GB regenerable caches in the tree, no single `clean` entry point.
2. Tracked junk: `lib/tmp_dumpbin_*.bat`, `lib/build_audacity.bat_` (malformed name),
   `lib/a.exe` (ignored).
3. Scattered build/run scripts in `lib/` root (cli keeps them in `scripts/`).
4. Blurry `cli` vs `lib` split: the real compute core lives in `cli/core`, bindings in
   `lib/src` + `lib/uos`, research in `lib/audacity`, build infra + caches also in `lib/`.
5. Duplicate `fpc-x64.cfg` (cli + lib); partial `.gitignore` for `cli/build`.

## 2. Decisions (owner, locked)

- **DC1 — Full restructure.** Move/rename source into a unified layout (separating our
  source from third-party/research/generated). Concrete target + old→new map is produced
  and **approved in C2.1 before any move**.
- **DC2 — Caches stay** (gitignored); add `clean.ps1` (lists + on-request removes ~16 GB).
- **DC3 — Aggressive research trim.** (Corrected premise: only ~21 MB is *tracked*; the
  223 MB `master/build` is already ignored.) Research rasters are **not consumed by any
  automated gate**: untrack them going forward — `git rm --cached` + `.gitignore` the
  ffmpeg reference BMPs (regenerable via `generate-ffmpeg-reference-packs.ps1`) and the
  Audacity PNG captures (manual/not regenerable → **archive externally first**; keep local
  copies, do not delete). Keep tracked the small comparison docs (gate-consolidation,
  backend-research-decision, R5A baseline), manifests/jsonl/sha, and the generate scripts.
  *Untracking stops future growth but does not shrink existing history; a true history
  purge (filter-repo/BFG + force-push) is a separate destructive step needing explicit
  consent — out of scope here.*
- **DC4 — Safety:** `-Suite all` (+ uos smoke + worker build) green **after every move**;
  small batches; per-step atomic commits (step-id prefixed); no push; phase-boundary pauses.
- **DC5 — Reproducible imports** (`extract-au3-reference.ps1` → `au3-reference`,
  `extract-uos-bindings.ps1` → `lib/uos`) move together and keep working.
- **DC6 — Runs before the UI plan (Plan B).**
- **DC7 — Cross-platform-ready layout** (macOS/Linux later): platform-specific binaries
  under per-platform subdirs (`win64`/`linux-x86_64`/`macos-arm64`/…); `scripts/` leaves
  room for `.sh`/`fpmake`/`lazbuild` next to the current `.bat`/`.ps1`; OS-neutral dir
  names; OS toolchain paths come from config/env, not the layout. Cross-platform **build
  implementation is out of scope** (dev stays Windows x64) — only the **structure**
  anticipates other OSes so adding them later isn't disruptive.

## 3. Draft target layout (starting point for C2.1 — not final)

```
SpectrumCore/
  src/
    core/        compute units (config, fftw analysis, stft, numberscale, pitcheac,
                 matrix, raster, overview, tilecache, sha256, streaming, viewportcache)
    bindings/    FFTW (SpectrumCoreFftw3f), AVTX bridge, uos decoder bindings
      uos/win64/        uos runtime DLLs  (+ later linux-x86_64/, macos-arm64/)
    apps/        SpectrumCore.pas (one-shot), SpectrumCoreFftwWorkerProbe.pas, probes
  tests/         unit + stream tests, fixtures/, golden/
  spec/          plans, contracts, parity-matrix/tolerances, au3-reference/
  scripts/       build + harness + extract + clean entry points (per-OS or neutral);
                 fpc config (single, with platform conditionals)
  research/      lib/audacity parity captures (renamed, content unchanged)
  third_party/   full vendored source (was lib/vendor) + build caches (was lib/b, lib/build)  [ignored]
  build/
    win64/       compiled outputs (+ later linux-x86_64/, macos-arm64/)  [ignored]
  README.md  .gitignore
```
This collapses the `cli`/`lib` split into `src` + `tests` + `spec` + `scripts` +
`research` + ignored `third_party`/`build`. Cross-platform-ready (DC7): native binaries
and build outputs are **per-platform subdirs** (`win64` now; `linux-x86_64`/`macos-arm64`
later), OS-neutral names, `scripts/` open to `.sh`/`fpmake`/`lazbuild`. C2.1 finalizes
names + the exact move map + the build-script/`-Fu`/`-Fl`/`{$I}` path edits each move needs.

## 4. Acceptance

Each move step: `pwsh -NoProfile <scripts>/run-parity-tests.ps1 -Suite all` exit 0, plus
the uos smoke + worker build. Final: tree clean (except the known non-plan items
`project_status_probe.py`, `current_plan.md`); plan status complete.

## 5. Risks

- **Path churn** — full restructure rewrites many relative `-Fu`/`-Fl`/`{$I}` paths in the
  `.bat`/`.cfg` and harness; mitigated by small verified batches + per-step commits.
- **Moving `cli/spec`** (this plan lives there) — the plan/ledger move with it; references
  are relative descriptions.
- **Caches reference absolute paths** (conan/build) — left untouched (DC2), so unaffected.

## 6. Steps (checklist mirrors the ledger)

**Phase 0**
- [x] **C0.1 — Plan & ledger.**

**Phase 1 — Study**
- [x] **C1.1 — Full inventory.** Classify every entry (source/generated/research/script/junk)
  with size + tracked status → `cli/spec/repo-inventory.md`.

**Phase 2 — Decide (approval gate)**
- [x] **C2.1 — Target structure proposal + move map.** Finalize the layout (§3 draft),
  the complete old→new map, `.gitignore` consolidation, and `clean.ps1` design →
  `repo-structure-target.md`. **Pause for approval before C3.** ← awaiting approval

**Phase 3 — Execute (each step: -Suite all green)**
- [x] **C3.1 — Hygiene.** Remove tracked junk; untrack research rasters per DC3 (archive
  manual PNGs first); add `clean.ps1`; consolidate `.gitignore`. (build_audacity.bat_
  renamed, not deleted — real script.)
- [x] **C3.2 — Move source** (core/bindings/uos/apps → `src/`) + fix cfg/build-script `-Fu`
  / targets. (Reordered source-first so each step stays green; outputs stay in
  `cli/build/x64`, harness untouched.)
- [x] **C3.3 — Move tests + spec + research + patches**; fix harness + extract-au3 paths.
  (Also fixed a latent absolute-`inputFile` fragility: golden compare now ignores it.)
- [x] **C3.4 — Move scripts → `scripts/`** (CLI product build → `cli/`: `build_x64.bat` +
  `fpc-x64.cfg`, owner refinement); outputs → `build/win64`; harness refs fixed.
- [x] **C3.5 — Fix manual lib-build scripts' paths** (`build_ffmpeg`/`fftw_static`/
  `avtx_bridge`/`audacity`, `run_kernel_tests`, `run_avtx_*`): refs→`..\lib`,
  patches→`..\patches`, C sources→`..\tests\kernel`, run_kernel output→`build/win64`.
  Ungated; `-Suite all` still green.

**Phase 4 — Finalize**
- [x] **C4.1 — Finalize.** README structure section; `-Suite all` green; plan status
  complete. (fpc cfg kept two-by-purpose — `cli/` product build vs `scripts/` dev — per
  the owner refinement, not merged to one.)

## 7. References

- Backend plans (must keep building through the moves):
  [showspectrum-cli-plan.md](showspectrum-cli-plan.md),
  [audacity-parity-plan.md](audacity-parity-plan.md),
  [audio-input-formats-plan.md](audio-input-formats-plan.md),
  [worker-integration-plan.md](worker-integration-plan.md).
- Reproducible imports: [extract-au3-reference.ps1](../scripts/extract-au3-reference.ps1),
  [extract-uos-bindings.ps1](../scripts/extract-uos-bindings.ps1).
