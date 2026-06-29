# CLI Contract — SpectrumCore

## Invocation

```
SpectrumCore.exe [options]
```

## Options

| Option | Type | Default | Description |
|---|---|---|---|
| `--input <path>` | string | required | Input audio file: WAV (PCM 16/32-bit) or flac/ogg/mp3/opus (decoded via the bundled uos DLLs; format auto-detected). flac is lossless; ogg/mp3/opus are lossy; opus decodes at 48 kHz |
| `--window <n>` | integer | 2048 | FFT window size (must be power of 2; range: 256–16384) |
| `--zero-padding <n>` | integer | 1 | Zero-padding factor; FFT length = `window * n` (Audacity parity; finer bin spacing) |
| `--hop <n>` | integer | 512 | Hop size in samples (must be ≤ window) |
| `--channel <n>` | integer | 0 | Channel index (0 = first) |
| `--win_func <w>` | enum | hann | Window: `hann`/`hamming`/`blackman` (periodic) or the ffmpeg set `rect`/`bartlett`/`welch`/`flattop`/`bharris`/`bnuttall`/`bhann`/`sine`/`nuttall`/`lanczos`/`gauss`/`tukey`/`dolph`/`cauchy`/`parzen`/`poisson`/`bohman`/`kaiser`, plus the Audacity Gaussian windows `gauss25`/`gauss35`/`gauss45` |
| `--data <d>` | enum | magnitude | Data mode: `magnitude`, `phase`, `uphase`, `reassign`, `pitch` (Audacity enhanced-autocorrelation EAC) |
| `--fscale <f>` | enum | lin | Frequency axis projection: `lin`, `log`, `mel`, `bark`, `erb`, `period` |
| `--mode <m>` | enum | combined | `combined` = one plane from `--channel`; `separate` = every channel emitted (each frame tagged with `channel`) |
| `--format <fmt>` | enum | jsonl | Output format: `jsonl` (stdout) or `binary` (matrix blob + manifest, requires `--out`) |
| `--out <base>` | string | — | Output base path for `--format binary` / `--emit-raster` |
| `--emit-raster` | flag | off | Also write `<base>.bmp` (parity-only palette stage; requires `--out`) |
| `--palette <p>` | enum | intensity | Raster palette: `intensity` (grayscale) or `rainbow` |
| `--scale <s>` | enum | db | Magnitude scale: `db`, `linear` (legacy), or the intensity family `lin`/`sqrt`/`cbrt`/`log`/`4thrt`/`5thrt` |
| `--db-floor <n>` | float | -120.0 | dB floor for normalization |
| `--db-ceil <n>` | float | 0.0 | dB ceiling for normalization |
| `--gain <n>` | float | 1.0 | Linear magnitude gain applied before dB/scale |
| `--start <hz>` | float | 0.0 | Low frequency bound (0 = DC); crops the emitted bins |
| `--stop <hz>` | float | 0.0 | High frequency bound (0 = Nyquist); crops the emitted bins |
| `--saturation <n>` | float | 1.0 | Color saturation for the optional palette stage; no effect on the numeric matrix |

## Output (jsonl)

One UTF-8 JSON line per time frame, written to stdout.

### Header line (first)

```json
{"type":"header","sampleRate":44100,"windowSize":2048,"hopSize":512,"binCount":1025,"channels":1,"channelIdx":0,"inputFile":"audio.wav","scale":"db","fscale":"lin","binFrequenciesHz":[0.0,21.533203,43.066406,"..."]}
```

`binFrequenciesHz` lists the resolved display frequency of each emitted bin (linear
or log per `--fscale`, over `[--start, --stop]`). `binCount` matches its length and
the per-frame `bins` length.

With `--mode separate`, every channel is emitted: each frame line carries a
`"channel":N` field, and the channel-0 frames precede channel-1, etc. With
`--mode combined` (default) frames have no `channel` field (one plane from `--channel`).

### Frame lines

```json
{"type":"frame","frameIndex":0,"timeS":0.0,"bins":[...]}
```

`bins` is an array of `binCount` floats.  
With `--scale db`: values are dB, clipped to `[db-floor, db-ceil]`, then normalized to `[0.0, 1.0]` (identical to `--scale log`).  
With `--scale linear`: raw magnitude values (not normalized; legacy behaviour).  
With the intensity family `lin`/`sqrt`/`cbrt`/`log`/`4thrt`/`5thrt`: values in `[0.0, 1.0]` per ffmpeg `showspectrum` `get_iscale` (the dynamic-range window is `[db-floor, db-ceil]`; `log` equals `db`).  
With `--data phase` or `--data uphase`: `bins` carry radians (wrapped to `[-pi, pi]` for `phase`, frequency-axis unwrapped for `uphase`); the magnitude scale does not apply.

### Footer line (last)

```json
{"type":"footer","frameCount":1234,"durationS":14.02}
```

## Binary output (`--format binary`)

Writes `<base>.bin` (little-endian `float32`, channel-major `[channel][frame][bin]`)
and `<base>.json` (manifest with dims, all active parameters, `binFrequenciesHz`,
`frameTimesSec`, `valueSemantics`, and the SHA-256 of the blob). Full byte-level spec:
[matrix-output-contract.md](matrix-output-contract.md). The blob values equal the
`--format jsonl` `bins[]` for the same configuration.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Bad arguments |
| 2 | Input file not found or unreadable |
| 3 | Unsupported audio format |
| 4 | Internal error |
