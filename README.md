# SpectrumCore

Monolithic Free Pascal CLI for offline spectrogram computation.

## Capabilities (planned)

- Offline STFT spectrogram from WAV/PCM input
- Hann-windowed real FFT (uos TFFT, pure Pascal, no DLL)
- Magnitude + dB normalization
- Overview tile generation
- JSON-lines output protocol (one frame per line)

## Build

```bat
cd cli
build_x64.bat
```

Requires FPC at `../VendorsCore/fpc/fpc-main` (see VendorsCore/fpc/README.md).

## Backend decision

FFT primitive: **uos TFFT** (pure Pascal, extracted from GnauralCore vendor uos_dsp_noiseremoval).  
See `../GnauralCore/spectrum/research/comparison/backend-research-decision.md`.

## Usage

```
SpectrumCore.exe --input audio.wav --window 2048 --hop 512 --format jsonl
```

Output goes to stdout (JSON-lines, one frame per hop).
