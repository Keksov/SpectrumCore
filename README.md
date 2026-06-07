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

## Build

```bat
cd cli
build_x64.bat
```

Requires FPC at `../VendorsCore/fpc/fpc-main` (see VendorsCore/fpc/README.md).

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

- `cli\SpectrumCoreFftwWorkerProbe.pas`
- `cli\spec\fftw-worker-probe-contract.md`

Current backend shape:

- FFTW owns the canonical spectral/query path.
- AVTX is now exposed through the worker as both an auxiliary transform command family and a higher-level `mdct-edit-preview` capability.
- Audacity currently contributes donor semantics and selective ports, not a linked backend.

