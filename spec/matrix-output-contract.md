# Binary Matrix Output Contract — SpectrumCore

Produced by `SpectrumCore.exe ... --format binary --out <base>`, which writes two
files: `<base>.bin` (the raw matrix) and `<base>.json` (the manifest sidecar).
Shared writer: [SpectrumCoreMatrixWriter.pas](../core/SpectrumCoreMatrixWriter.pas).

## `<base>.bin` — raw matrix blob

- Element type: IEEE‑754 `float32`, **little‑endian**.
- No header, no padding, no separators — just `channels × frames × bins` floats.
- Layout: **channel‑major, then row‑major per channel** (frame‑major within a channel):

  ```
  offset(channel, frame, bin) = ((channel * frames) + frame) * bins + bin
  ```

- `channels = 1` for `--mode combined`; `channels = N` for `--mode separate`
  (plane order = channel 0, 1, …).
- Each value is the **emitted bin value** for that (channel, frame, bin) — identical
  to what `--format jsonl` would put in `bins[]` for the same configuration
  (see `valueSemantics`).

## `<base>.json` — manifest

A single JSON object. Fields:

| Field | Type | Meaning |
|---|---|---|
| `schemaVersion` | int | Manifest schema version (currently `1`). |
| `blob` | string | File name of the matrix blob (`<base>.bin`). |
| `valueType` | string | `"float32"`. |
| `byteOrder` | string | `"little-endian"`. |
| `layout` | string | `"channel-major"` (see offset formula above). |
| `channels`, `frames`, `bins` | int | Matrix dimensions. |
| `sampleRate` | int | Source sample rate (Hz). |
| `windowSize`, `hopSize` | int | STFT window / hop (samples). |
| `overlap` | float | Resolved overlap fraction. |
| `winFunc` | string | Window function token. |
| `data` | string | Data mode (`magnitude`/`reassign`/`phase`/`uphase`). |
| `scale` | string | Intensity scale family token (`lin`/`sqrt`/`cbrt`/`log`/`4thrt`/`5thrt`). |
| `fscale` | string | Frequency axis (`lin`/`log`). |
| `mode` | string | `combined`/`separate`. |
| `channelIdx` | int | Selected channel (combined). |
| `startHz`, `stopHz` | float | Resolved frequency window. |
| `gain`, `frequencyGain`, `drange`, `limit`, `saturation` | float | Projection parameters. |
| `valueSemantics` | string | What the floats mean: `normalized` (dB→[0,1]), `linear` (raw magnitude), `scaled` (ffmpeg root scales→[0,1]), `phase-radians`, or `unwrapped-phase-radians`. |
| `inputFile` | string | Input path as given. |
| `binFrequenciesHz` | float[] | Resolved display frequency of each bin (length = `bins`). |
| `frameTimesSec` | float[] | Center time of each frame (length = `frames`). |
| `sha256` | string | Lowercase hex SHA‑256 of the entire `.bin` blob. |

## Determinism

For fixed FFTW/AVTX builds and the same input + parameters the blob is
reproducible bit‑for‑bit, so `sha256` is stable. The acceptance harness golden‑checks
the **manifest** (the embedded `sha256` locks the blob) — see `parity-matrix.json`
cases with `"target": "binary"`.

## Reading

`SpectrumCoreMatrixWriter.ReadSpectrumMatrixBlob` reads the blob back into a
`float32` buffer; combined with the manifest dims it reconstructs the matrix.
