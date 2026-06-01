# SpectrumCore

Monolithic Free Pascal spectrogram tooling with an analytics-first worker direction.

## Capabilities (planned)

- Offline STFT spectrogram from WAV/PCM input
- Queryable spectral worker over JSON lines on `stdin`/`stdout`
- FFTW-backed analysis probe with canonical frame/bin ownership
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

Worker probe contract:

- `cli\SpectrumCoreFftwWorkerProbe.pas`
- `cli\spec\fftw-worker-probe-contract.md`

