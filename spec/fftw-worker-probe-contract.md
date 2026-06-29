# FFTW Worker Probe Contract

Purpose: validate the `standalone GPL CLI worker` shape against an FFTW-backed spectral-analysis core plus an AVTX-backed auxiliary transform hook.

## Transport

- One JSON object per line on `stdin`
- One JSON object per line on `stdout`
- Long-lived process

## Commands

### `ping`

Request:

```json
{"cmd":"ping"}
```

Response:

```json
{"ok":true,"cmd":"ping"}
```

### `open-analysis`

Request:

```json
{"cmd":"open-analysis","analysisId":"a1","input":"input.wav","window":2048,"hop":512,"channel":0,"overlap":0.75,"win_func":"hann","data":"magnitude","fscale":"log","scale":"sqrt","start":80.0,"stop":4000.0,"gain":1.0,"frequencyGain":0.0,"drange":120.0,"limit":0.0,"saturation":1.0,"mode":"combined"}
```

Response:

```json
{"ok":true,"cmd":"open-analysis","analysisId":"a1","sampleRate":44100,"windowSize":2048,"hopSize":512,"overlap":0.75,"windowFunc":"hann","data":"magnitude","fscale":"log","scale":"sqrt","startHz":80.0,"stopHz":4000.0,"gain":1.0,"frequencyGain":0.0,"drange":120.0,"limit":0.0,"saturation":1.0,"mode":"combined","binding":"native-static","frameCount":83,"binCount":1025,"durationS":1.0}
```

### `point-query`

Request:

```json
{"cmd":"point-query","analysisId":"a1","timeSec":0.50,"frequencyHz":440.0}
```

Response:

```json
{"ok":true,"cmd":"point-query","analysisId":"a1","frameIndex":41,"binIndex":20,"frameTimeSec":0.499,"binHz":430.664,"value":0.182,"magnitude":0.182,"db":-29.6,"displayDb":-29.6,"normalized":0.753,"scaled":0.521,"phase":1.047,"unwrappedPhase":1.047}
```

### `area-query`

Request:

```json
{"cmd":"area-query","analysisId":"a1","timeStartSec":0.45,"timeEndSec":0.55,"freqStartHz":400.0,"freqEndHz":500.0}
```

Response:

```json
{"ok":true,"cmd":"area-query","analysisId":"a1","frameStart":37,"frameEnd":45,"binStart":19,"binEnd":23,"cellCount":45,"meanValue":0.071,"meanMagnitude":0.071,"peakValue":0.183,"maxMagnitude":0.183,"maxDb":-29.4,"peakDisplayDb":-29.4,"peakNormalized":0.755,"peakPhase":1.047,"peakUnwrappedPhase":1.047,"peakFrameIndex":41,"peakBinIndex":20,"peakTimeSec":0.499,"peakFreqHz":430.664}
```

### `get-tile`

Request:

```json
{"cmd":"get-tile","analysisId":"a1","frameStart":40,"frameCount":2,"viewBinCount":16}
```

Response:

```json
{"ok":true,"cmd":"get-tile","analysisId":"a1","frameStart":40,"frameCount":2,"zoom":0,"emittedFrameCount":2,"binStart":4,"binCount":16,"sourceBinCount":182,"data":"magnitude","fscale":"log","viewStartHz":80.0,"viewStopHz":4000.0,"binFrequenciesHz":[80.0,97.2,...,4000.0],"frames":[{"frameIndex":40,"timeSec":0.487,"bins":[...]},{"frameIndex":41,"timeSec":0.499,"bins":[...]}]}
```

Additive time/zoom addressing (W2): instead of `frameStart`/`frameCount` the request may
give `timeStartSec`/`timeEndSec` (mapped to full-resolution frames via the analysis frame
times), and an optional `zoom` (default `0`). `zoom = z` returns the overview-pyramid tier
`z`: the requested full-resolution frame span is max-pooled in time by `2^z` (a coarse cell
is `>=` each fine cell it covers, so peaks survive zoom-out). The response echoes the
requested span in `frameCount` (full-resolution frames), the actual emitted count in
`emittedFrameCount` (== number of `frames`), and the clamped `zoom`; each emitted frame's
`frameIndex`/`timeSec` is its first covered full-resolution frame. `zoom = 0` is identical to
the legacy full-resolution response. Example: `{"cmd":"get-tile","analysisId":"a1",
"timeStartSec":0.40,"timeEndSec":0.55,"zoom":2,"viewBinCount":16}`.

Budgeted tile cache (W3): computed full-resolution tiles are cached in a budgeted LRU in
front of the row-reuse cache, so repeated/zoom-varying requests over a range avoid the
per-frame interpolation and total tile memory stays bounded for long-file browsing. The
budget (bytes) is set per analysis via the optional `open-analysis` field
`tileCacheBudgetBytes` (default 8 MiB). Each `get-tile` response echoes `tileCacheHit`
(bool) and the cache state `tileCacheBytes` / `tileCacheCount` / `tileCacheEvictions`. The
cache is keyed by the full-resolution signature (range, display bins, data/fscale,
frequency gain, analysis identity) — zoom is applied from the cached full-res tile — so an
evicted tile is recomputed bit-identically on the next request. All additive.

### `export-matrix`

Writes the current analysis as a binary float32 matrix + JSON manifest via the shared
`SpectrumCoreMatrixWriter` (layout/manifest per [matrix-output-contract.md](matrix-output-contract.md)).
Combined mode exports a single channel; values are linear magnitude (phase modes carry
radians), so the blob is byte-identical to the one-shot `--format binary --scale linear`
for the same fixture/window/hop (verified by sha256 in the contract suite).

Request:

```json
{"cmd":"export-matrix","analysisId":"a1","out":"C:/tmp/spec_a1"}
```

Response:

```json
{"ok":true,"cmd":"export-matrix","analysisId":"a1","blob":"C:/tmp/spec_a1.bin","manifest":"C:/tmp/spec_a1.json","channels":1,"frames":83,"bins":1025,"valueSemantics":"linear","sha256":"cc19f469..."}
```

### `aux-transform`

Request:

```json
{"cmd":"aux-transform","operation":"mdct-forward","input":[0.25,-1.0,0.5,2.0,-0.75,1.5,-0.5,0.125]}
```

Response:

```json
{"ok":true,"cmd":"aux-transform","operation":"mdct-forward","backend":"avtx","role":"auxiliary","bridgeVersion":"avtx-bridge-tx-subset-3","apiLevel":5,"binding":"native-static","logicalOutputLength":4,"outputStrideBytes":4,"effectiveFlags":[],"output":[-1.726000,1.596328,-2.757174,-0.526216]}
```

Additional request fields:

- `operation`: `mdct-forward`, `mdct-inverse`, `mdct-inverse-full`, `dct-forward`, `dct-inverse`, `dst-forward`, `dst-inverse`
- `input`: dense float array
- optional `logicalLength`, `inputStrideBytes`, `outputStrideBytes`
- optional flags via `flags:["unaligned","full-output"]` or booleans `unaligned`, `fullOutput`

### `mdct-edit-preview`

Request:

```json
{"cmd":"mdct-edit-preview","analysisId":"sine","timeSec":0.50,"sampleCount":8}
```

Response:

```json
{"ok":true,"cmd":"mdct-edit-preview","sourceMode":"analysis-window","analysisId":"sine","frameIndex":41,"frameTimeSec":0.499229,"sampleStart":22012,"backend":"avtx","role":"auxiliary","bridgeVersion":"avtx-bridge-tx-subset-3","apiLevel":5,"binding":"native-static","sourceLength":8,"logicalCoeffCount":4,"previewLength":8,"gain":1.0,"muteStart":0,"muteCount":0,"coefficients":[3.306162,0.993523,-0.693905,-0.577425],"editedCoefficients":[3.306162,0.993523,-0.693905,-0.577425],"previewSamples":[0.123444,0.041199,-0.041199,-0.123444,-1.778259,-1.785278,-1.785278,-1.778259],"peakAbs":1.785278,"rms":1.261582}
```

Additional request fields:

- either `samples` or `analysisId` must be provided
- `samples`: even-length dense PCM block for direct preview mode
- `analysisId`: active analysis session whose source WAV/channel should provide the preview window
- optional `frameIndex` or `timeSec`: choose the source analysis frame; if both are omitted, frame `0` is used
- optional `sampleCount`: even-length window centered on the selected analysis frame; defaults to the active analysis `window`
- optional `gain`: scalar applied to all MDCT coefficients before inverse preview
- optional `muteStart`, `muteCount`: zero a coefficient range before inverse preview

### `mdct-edit-preview-range`

Request:

```json
{"cmd":"mdct-edit-preview-range","analysisId":"sine","timeStartSec":0.49,"timeEndSec":0.51,"sampleCount":8}
```

Response:

```json
{"ok":true,"cmd":"mdct-edit-preview-range","sourceMode":"analysis-range","analysisId":"sine","frameStart":40,"frameEnd":42,"frameStep":1,"sampleCount":8,"itemCount":3,"backend":"avtx","role":"auxiliary","bridgeVersion":"avtx-bridge-tx-subset-3","apiLevel":5,"binding":"native-static","gain":1.0,"muteStart":0,"muteCount":0,"maxPeakAbs":1.953156,"meanRms":1.075802,"items":[{"frameIndex":40,"frameTimeSec":0.487619,"sampleStart":21500,"sourceLength":8,"logicalCoeffCount":4,"previewLength":8,"coefficients":[1.599715,0.307243,-0.258463,-0.200844],"editedCoefficients":[1.599715,0.307243,-0.258463,-0.200844],"previewSamples":[...],"peakAbs":0.820831,"rms":0.587434},{"frameIndex":41,"frameTimeSec":0.499229,"sampleStart":22012,"sourceLength":8,"logicalCoeffCount":4,"previewLength":8,"coefficients":[3.306162,0.993523,-0.693905,-0.577425],"editedCoefficients":[3.306162,0.993523,-0.693905,-0.577425],"previewSamples":[...],"peakAbs":1.785278,"rms":1.261582},{"frameIndex":42,"frameTimeSec":0.510839,"sampleStart":22524,"sourceLength":8,"logicalCoeffCount":4,"previewLength":8,"coefficients":[3.537474,1.236496,-0.819768,-0.696404],"editedCoefficients":[3.537474,1.236496,-0.819768,-0.696404],"previewSamples":[...],"peakAbs":1.953156,"rms":1.378389}]}
```

Additional request fields:

- `analysisId`: active analysis session that owns the frame/time mapping for the selected range
- optional `frameStart` or `timeStartSec`: first source analysis frame; if both are omitted, frame `0` is used
- optional `frameEnd` or `timeEndSec`: last source analysis frame; if both are omitted, the range collapses to one frame
- optional `frameStep`: stride between emitted frames; defaults to `1`
- optional `sampleCount`: even-length window centered on each selected analysis frame; defaults to the active analysis `window`
- optional `gain`: scalar applied to all MDCT coefficients before inverse preview
- optional `muteStart`, `muteCount`: zero a coefficient range before inverse preview for every selected frame
- the current probe rejects more than `32` emitted items in one request

### `close-analysis`

Request:

```json
{"cmd":"close-analysis","analysisId":"a1"}
```

Response:

```json
{"ok":true,"cmd":"close-analysis","analysisId":"a1"}
```

## Error shape

Request:

```json
{"cmd":"point-query","analysisId":"a1","timeSec":0.50,"frequencyHz":440.0}
```

Response:

```json
{"ok":false,"cmd":"point-query","error":"no active analysis; call open-analysis first"}
```

## Notes

- The probe stores **linear magnitudes** as its canonical frame payload.
- The probe stores magnitude plus wrapped and unwrapped phase views for the same FFT frames inside one worker-owned analysis store.
- `aux-transform` exposes the first worker-visible AVTX feature hook on the same JSON boundary; this does not change the FFTW-owned canonical spectral store.
- `mdct-edit-preview` is the first higher-level AVTX capability on that boundary: it performs MDCT forward, applies simple coefficient-domain edits, and returns full IMDCT preview samples plus summary stats.
- `mdct-edit-preview` can either consume direct PCM samples or source an even-length PCM window from the active analysis session by `analysisId` plus `frameIndex` or `timeSec`; this keeps the preview path aligned with the same frame/time mapping used by the FFTW worker.
- `mdct-edit-preview-range` reuses the same AVTX preview/resynthesis core over a selected analysis-frame range and returns one per-frame preview item plus range-level summary stats; this keeps the auxiliary edit-preview path tied to the FFTW-owned canonical analysis timeline rather than introducing a second store.
- `point-query` and `area-query` keep magnitude-derived fields (`magnitude`, `db`) stable; `displayDb` and `normalized` apply view transforms such as `gain`, `frequencyGain`, `drange`, and `limit`, while `value` / `meanValue` / `peakValue` follow the selected `data` mode.
- `start` and `stop` affect the default tile view range; they do not crop the canonical FFT data store.
- `get-tile` now returns `binFrequenciesHz` for the emitted `bins`; with `fscale=log`, tile magnitudes are interpolated from canonical linear FFT bins onto a log-spaced display frequency map.
- With `data=reassign`, tile values and `value` / `meanValue` / `peakValue` fields come from a worker-owned reassigned-magnitude buffer populated by time/frequency correction math; `area-query` peak selection is mode-aware in this mode, while `magnitude`, `db`, `displayDb`, `normalized`, `meanMagnitude`, `maxMagnitude`, and `maxDb` remain anchored to the canonical magnitude store.
- With `data=phase`, tile values and `value` fields use wrapped radians in `[-pi, pi]`; with `data=uphase`, values use frequency-axis unwrapped radians for the same underlying frames.
- `frequencyGain` follows the Audacity-style frequency-dependent dB shaping idea: lower-than-1kHz bins are attenuated and higher-than-1kHz bins are boosted in display-oriented fields, without changing canonical magnitudes.
- Supported analysis-affecting options in this probe: `window`, `zeroPaddingFactor`, `hop`, `overlap`, `channel`, `win_func`, `data`, `fscale`, `scale`, `start`, `stop`, `gain`, `frequencyGain`, `drange`, `limit`, `saturation`, `mode`.
- Audacity-parity additions (all additive): `fscale` accepts `mel`/`bark`/`erb`/`period`; `data` accepts `pitch` (enhanced-autocorrelation EAC); `win_func` accepts `gauss25`/`gauss35`/`gauss45`; `zeroPaddingFactor` (int, default 1) sets FFT length = `window * factor` (forced to 1 for `data=pitch`). The `open-analysis` response additionally echoes `fftLength` and `zeroPaddingFactor`. `binCount` reflects the FFT length under zero-padding.
- `mode` (combined/separate) is carried through config and echoed by `open-analysis`. The probe analyzes a single channel; per-channel `separate` planes are produced by the one-shot CLI (and the binary matrix in S3.1).
- `saturation` is carried through config and echoed by `open-analysis`; it affects only the optional palette->RGB stage, not the canonical numeric fields.
- `scale` selects the intensity scale family (`lin`/`sqrt`/`cbrt`/`log`/`4thrt`/`5thrt`); `point-query` reports the mapped value as `scaled` (ffmpeg `get_iscale` parity; `log` equals `normalized`). It does not change the canonical `magnitude`/`db` fields.
- Repeated overlapping `get-tile` requests now reuse product-local viewport-cache rules derived from Audacity `SpecCache` (`Matches`, `findCorrection`, `fillWhere`) to avoid recomputing unchanged frame rows.
- The first concrete AVTX product hook is `MDCT/IMDCT` exposure through `aux-transform`, and the first higher-level AVTX product capability is `mdct-edit-preview`; `DCT/DST` ride on the same auxiliary request surface, but FFTW remains the primary spectral/query backend.
- Accepted `open-analysis` `input` formats: **WAV** (RIFF/RF64, PCM16 / float32; dependency-free reader) plus **flac**, **ogg/vorbis**, **mp3**, and **opus**, decoded via the bundled uos DLLs (`SpectrumCoreAudioReader`; worker audio-formats plan). Format is detected by content (magic bytes) with an extension fallback. flac is lossless (bit-exact to the equivalent WAV); ogg/mp3/opus are lossy. The decoder DLLs load lazily, so WAV-only use needs no DLLs. opus is decoded at 48 kHz.
- Raster-only `showspectrumpic` options such as `size`, `slide`, `color`, `rotation`, `legend`, `opacity`, and `fps` are intentionally out of scope for this contract.
- This is a proof-of-shape artifact, not the final shipping worker protocol.