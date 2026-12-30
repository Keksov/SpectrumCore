# SpectrumCore

Monolithic Free Pascal spectrogram tooling with an analytics-first worker direction.

## Capabilities (planned)

- Offline STFT spectrogram from WAV/PCM input
- Queryable spectral worker over JSON lines on `stdin`/`stdout`
- FFTW-backed analysis probe with canonical frame/bin ownership
- AVTX-backed auxiliary transform hook on the same worker boundary (`MDCT/IMDCT/DCT/DST`)
- MDCT-based edit preview/resynthesis path over the same worker boundary
- Offline STFT JSONL export for comparison and fixture work
- Magnitude + dB normalization
- Overview tile generation and point/area query support

## Repository structure

```
src/
  core/        compute units (config, FFTW analysis, STFT, NumberScale, Pitch-EAC,
               matrix, raster, overview, tile cache, streaming, WAV reader, ...)
  bindings/    FFTW + AVTX bindings/backends/kernel; uos/ decoder bindings (+ win64 DLLs)
  apps/        SpectrumCore.pas (one-shot CLI), SpectrumCoreFftwWorkerProbe.pas, probes
tests/         unit + stream tests, fixtures/, golden/, kernel/ (library tests)
spec/          plans, contracts, parity-matrix/tolerances, au3-reference/
research/      Audacity/ffmpeg parity captures (rasters untracked; docs/manifests kept)
patches/       AVTX + Audacity patches
cli/           CLI product build: build_x64.bat + fpc-x64.cfg  ->  SpectrumCore.exe
scripts/       dev/test scripts: harness (run-parity-tests.ps1), worker/stream/probe
               builds, lib build scripts, extract-*/clean, fpc-x64.cfg
lib/           gitignored build caches (conan b/, build/, vendor/) and, in git, vendor/avtx/
build/         gitignored outputs: win64/, linux-x86_64/, macos-arm64/, parity/, tmp/
```
Source moves are unit-name resolved (FPC `-Fu`), so the build scripts/configs carry the
paths. Build outputs and caches are per-platform.

## Build

```bat
cd cli
build_x64.bat
```

Other builds + the acceptance harness live in `scripts/` (e.g.
`scripts\build_fftw_worker_probe_x64.bat`, `scripts\run-parity-tests.ps1 -Suite all`).
Reclaim build caches with `scripts\clean.ps1` (dry-run; `-Force` to delete).
Requires FPC at `../VendorsCore/fpc/fpc-main` (see VendorsCore/fpc/README.md). The worker is built by
`scripts/build-spectrum.ts`, the `.bat` only starts it: with the Bun of the KKMindWave workspace, else with the `bun` of PATH.

On Linux x86_64 and macOS arm64 one script builds everything, FFTW (downloaded, pinned sha256) and the avtx bridge included:

```sh
bun scripts/build-spectrum.ts [--tests]     # build/<platform>/: the worker, the one-shot CLI, the test programs
bun scripts/run-tests.ts                    # Linux and macOS: builds and runs the test programs and check-golden
bun scripts/check-golden.ts                 # the numbers against the Windows goldens, exactly; runs on Windows too
```

It needs cmake and ninja; MP3, FLAC/OGG and Opus files need libmpg123, libsndfile and opusfile of the system at run time.
The workspace's `./bootstrap.sh` checks for all of them. There is no memory map of WAV files there: an analysis keeps a
private copy of its channel.

## License

GPL-3.0-or-later, see `LICENSE`; the parts of others are listed in `THIRD_PARTY.md`.

## Backend decision

Preferred provisional primary spectral core: **FFTW** through the standalone worker shape, with analytics-first config and query contracts closed before raster parity work.  
See `../GnauralCore/spectrum/research/comparison/backend-research-decision.md`.

## Usage

```
SpectrumCore.exe --input audio.wav --window 2048 --hop 512 --format jsonl
```

Output goes to stdout (JSON-lines, one frame per hop).

## Audacity Runtime Path Policy

- Always use the workspace-relative executable path `lib/build/audacity-win64/install/bin/Audacity4.exe` (from the `SpectrumCore` root).
- Do not hardcode absolute machine-local paths such as `C:\...` in scripts or docs.

Worker probe contract:

- `src/apps/SpectrumCoreFftwWorkerProbe.pas`
- `spec/fftw-worker-probe-contract.md`

Current backend shape:

- FFTW owns the canonical spectral/query path.
- AVTX is now exposed through the worker as both an auxiliary transform command family and a higher-level `mdct-edit-preview` capability.
- Audacity currently contributes donor semantics and selective ports, not a linked backend.

