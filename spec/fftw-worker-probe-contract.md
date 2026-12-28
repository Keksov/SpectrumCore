# FFTW Worker Probe Contract

Purpose: validate the `standalone GPL CLI worker` shape against an FFTW-backed spectral-analysis core plus an AVTX-backed auxiliary transform hook.

## Transport

- One JSON object per line on `stdin`
- One JSON object per line on `stdout`
- Long-lived process
- Every line gets one reply. A command that cannot be carried out answers `ok:false` with `error`, and the process goes on to the next one
- JSON nested deeper than 64 levels is refused before it is parsed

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
{"ok":true,"cmd":"open-analysis","analysisId":"a1","sampleRate":44100,"windowSize":2048,"fftLength":2048,"zeroPaddingFactor":1,"hopSize":512,"overlap":0.750000,"windowFunc":"hann","data":"magnitude","fscale":"log","scale":"sqrt","startHz":80.000000,"stopHz":4000.000000,"gain":1.000000,"frequencyGain":0.000000,"drange":120.000000,"limit":0.000000,"saturation":1.000000,"mode":"combined","binding":"native-static","frameCount":83,"binCount":1025,"channelCount":1,"durationS":1.000000,"samplesKey":"c:h1#0","decodedBytes":176400,"mapped":false,"mappedBytes":0}
```

Memory-mapped input (wav-memory-map WMM1.1, F-0138): the optional request field `mapInput: true` — set
by the host for the WAVs it owns (renders, chunks; WMM-D4) — reads a PCM16/float32 WAV through a
read-only memory map (`FILE_SHARE_READ | FILE_SHARE_DELETE`: the host may still delete the file) instead
of decoding the channel into private memory. The samples are bit-for-bit those of the decoded copy; one
mapping serves both channels and every analysis of the file. A file that does not map (another format,
padded frames) is decoded as before. `mapped` says whether THIS analysis reads a mapped file;
`decodedBytes` counts private memory only (decoded copies, patched copies), and `mappedBytes` is the
audio data of the files mapped right now, each file once. Off by default (a user's file is decoded).

Shared samples (F-0107): the decoded channel does not depend on the analysis params, so every
analysis of one content and channel reads ONE refcounted copy. The optional request field
`tileContentHash` names the content; with it the copy is `samplesKey = "c:<tileContentHash>#<channel>"`
and a second `open-analysis` of the same content decodes nothing; without it the analysis gets a copy of
its own (`"u:<n>"`). `decodedBytes` is what all copies held by the worker cost right now, each shared
copy counted once — the host's memory budget counts by `samplesKey`. A `windowOverride` sibling
(`get-tile`) reads its base's current copy.

Reopen by copy (F-0108, SRE-D3): the optional request field `samplesKey` — a key some analysis echoed —
joins that copy as it is NOW (patched samples included, `"p:…"`) and does not decode `input`; it wins
over `tileContentHash`, which then only addresses the tile disk cache. A key the worker does not hold
(a restarted worker, a released copy) is an error, `{"ok":false,"cmd":"open-analysis","error":"unknown
samplesKey <key>"}`, and no copy is added. The host reopens with new params by opening the new analysis
on the old one's `samplesKey` BEFORE closing the old one — closing first would release the copy.

`fftLength`, `zeroPaddingFactor` and `channelCount` are part of the response: with
`zeroPaddingFactor = z`, `fftLength = windowSize * z` and `binCount = fftLength / 2 + 1`,
and the frequency axis is `sampleRate / fftLength` per bin — **not** `sampleRate / windowSize`
(the F-0052 defect class; the contract suite locks the tile path at `z = 2` in block Z2).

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
{"ok":true,"cmd":"get-tile","analysisId":"a1","frameStart":40,"frameCount":2,"zoom":0,"emittedFrameCount":2,"tileCacheHit":false,"diskTileCacheHit":false,"tileCacheBytes":128,"tileCacheCount":1,"tileCacheEvictions":0,"binStart":3,"binCount":16,"sourceBinCount":184,"data":"magnitude","fscale":"log","viewStartHz":80.000000,"viewStopHz":4000.000000,"binFrequenciesHz":[80.000000,103.837603,134.778097,174.937932,227.064194,294.722520,382.541000,496.526756,644.476851,836.511642,1085.767047,1409.293093,1829.220208,2374.273020,3081.735238,4000.000000],"binsB64":"jaxYNkXhjTYhT9I2CkwjNyDfqDdDh4o4PQizOhESqzo62cI3YZNXNhzRODWe9Ok0fN1RNM03/DRDACo1uFzfNNJJqTZdbME2fEP6NmnSMjebfK83buKLOHQfszphAas67aS/NxglUTYIj0o1g8O3NK6nlTSNcxU1DDEPNTAe1jQ="}
```

(That response is verbatim from the probe on `tests/fixtures/sine440_1s_mono_44k.wav` with
the `open-analysis` request shown above.)

**Bin payload (SF11.6).** The tile matrix is one base64 field, `binsB64`: little-endian
Float32, **row-major `[emittedFrameCount][binCount]`**, so the value of display bin `b` in
emitted row `r` is float `r * binCount + b`. There is no per-frame JSON array — the field
`frames` was dropped from the response (CT-D9); a reader that still indexes `frames[0].bins`
compares nothing (F-0053). `binFrequenciesHz` labels the `binCount` display bins.

**Frame identity and time.** The response does not carry per-row `frameIndex`/`timeSec`.
Emitted row `r` is the full-resolution frame `frameStart + r * 2^zoom` (the first frame of
the pooled bucket), and the analysis frame time is
`frameTime(i) = (i * hopSize + windowSize div 2) / sampleRate` — all three parameters are
echoed by `open-analysis`. `point-query` returns `frameIndex` and `frameTimeSec` for a given
`timeSec`, so a caller can check its own mapping against the worker's.

Additive time/zoom addressing (W2): instead of `frameStart`/`frameCount` the request may
give `timeStartSec`/`timeEndSec` (mapped to full-resolution frames via the analysis frame
times), and an optional `zoom` (default `0`). `zoom = z` returns the overview-pyramid tier
`z`: the requested full-resolution frame span is max-pooled in time by `2^z` (a coarse cell
is `>=` each fine cell it covers, so peaks survive zoom-out). The response echoes the
requested span in `frameCount` (full-resolution frames), the actual emitted count in
`emittedFrameCount` (== the number of rows in `binsB64`), and the clamped `zoom`.
`zoom = 0` is identical to the legacy full-resolution response. Example:
`{"cmd":"get-tile","analysisId":"a1","timeStartSec":0.40,"timeEndSec":0.55,"zoom":2,"viewBinCount":16}`.

Budgeted tile cache (W3): computed full-resolution tiles are cached in a budgeted LRU in
front of the row-reuse cache, so repeated/zoom-varying requests over a range avoid the
per-frame interpolation and total tile memory stays bounded for long-file browsing. The
cache and its budget are one per worker; the budget (bytes) is changed by the optional
`open-analysis` field `tileCacheBudgetBytes` (default 8 MiB). Opening or closing an analysis
leaves the tiles of the others alone; `patch-analysis` retires the tiles of the patched
analysis and of its `windowOverride` siblings only. Each `get-tile` response echoes `tileCacheHit`
(bool) and the cache state `tileCacheBytes` / `tileCacheCount` / `tileCacheEvictions`. The
cache is keyed by the full-resolution signature (range, display bins, data/fscale,
frequency gain, analysis identity) — zoom is applied from the cached full-res tile — so an
evicted tile is recomputed bit-identically on the next request. All additive.

### `get-peaks`

Waveform envelope for a time range, computed from the raw decoded channel samples (SF24.1):
min / max / RMS per bucket, the same in every `data` mode, `reassign` included (F-0171).
This is the backend-computed waveform — the caller never reads
the audio itself.

Request:

```json
{"cmd":"get-peaks","analysisId":"a1","timeStartSec":0.0,"timeEndSec":1.0,"buckets":4}
```

Response:

```json
{"ok":true,"cmd":"get-peaks","buckets":4,"sampleRate":44100,"durationSec":1.000000,"peaksB64":"APD/vQDw/z3h+rQ9APD/vQDw/z3h+rQ9APD/vQDw/z3h+rQ9APD/vQDw/z3h+rQ9"}
```

(Verbatim from the probe on `tests/fixtures/sine440_1s_mono_44k.wav`; the blob decodes to
`[-0.124969, 0.124969, 0.088369]` repeated for each of the 4 buckets — a steady 440 Hz tone.)

- `peaksB64`: little-endian Float32, **interleaved `[min, max, rms]` per bucket**
  (`3 * buckets` floats).
- `timeStartSec` defaults to `0`, `timeEndSec` to the analysis duration.
- `buckets` is clamped to `[1, 100000]`; the response echoes the count actually emitted.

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
- optional `logicalLength`, `inputStrideBytes`, `outputStrideBytes`. `logicalLength` counts the values to transform (coefficients for `mdct-forward`, which reads two samples per coefficient). Fewer than `input` holds: the first ones are transformed. More than it holds at the given stride, or an output buffer whose length does not fit a 32-bit index: `ok:false`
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
- `get-tile` returns `binFrequenciesHz` for the emitted display bins; with `fscale=log`, tile magnitudes are interpolated from canonical linear FFT bins onto a log-spaced display frequency map.
- Bulk numeric payloads are base64 little-endian Float32 blobs, never JSON number arrays: `binsB64` for `get-tile` (row-major `[emittedFrameCount][binCount]`, SF11.6) and `peaksB64` for `get-peaks` (interleaved `[min,max,rms]` per bucket, SF24.1). This is a deliberate performance decision — `FloatToStrF` over the bulk data was the cost — and it is the reason `get-tile` no longer carries a `frames` array at all.
- With `data=reassign`, tile values and `value` / `meanValue` / `peakValue` fields come from a worker-owned reassigned-magnitude buffer populated by time/frequency correction math; `area-query` peak selection is mode-aware in this mode, while `magnitude`, `db`, `displayDb`, `normalized`, `meanMagnitude`, `maxMagnitude`, and `maxDb` remain the plain magnitudes, computed for the queried frames on demand (SSC1.2). The analysis keeps the reassigned buffer only and holds its samples like every other mode: they are shared by `samplesKey`, counted in `decodedBytes` or `mappedBytes`, and released on close. `patch-analysis` still refuses it: the reassigned buffer is computed for the whole file at open.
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
- `patch-analysis` (incremental-resynth IR8.1: `analysisId`, `input` — the rendered stretch, `startSample`, `tileContentHash` — the NEW version) overwrites a stretch of an open analysis's samples and of its `windowOverride` siblings. The samples are shared, so the write is copy-on-write by version (F-0107, SWR-D13): the patched copy is `samplesKey = "p:<tileContentHash>#<channel>"`; an analysis already there writes in place; one whose version's copy already exists joins it; the sole holder of a copy writes in place and renames it; otherwise the copy is duplicated first. Analyses of the old version keep their samples. The response echoes `samplesKey` and `decodedBytes` next to `startSample`, `sampleCount`, `analysesPatched`, plus `mapped` and `mappedBytes` (WMM1.1). The patched version of a MAPPED channel is an overlay (WMM1.2, WMM-D3): the same mapping plus the patched stretches in buffers of their own, so the analysis stays `mapped:true` and `decodedBytes` grows by the patched length, not by the channel; a shared overlay is cloned with its patches only. A decoded copy (no `mapInput`) keeps the copy-on-write above.
- Raster-only `showspectrumpic` options such as `size`, `slide`, `color`, `rotation`, `legend`, `opacity`, and `fps` are intentionally out of scope for this contract.
- This is a proof-of-shape artifact, not the final shipping worker protocol.