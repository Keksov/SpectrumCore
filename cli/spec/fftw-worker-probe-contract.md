# FFTW Worker Probe Contract

Purpose: validate the `standalone GPL CLI worker` shape against an FFTW-backed spectral-analysis core.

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
{"cmd":"open-analysis","analysisId":"a1","input":"input.wav","window":2048,"hop":512,"channel":0,"overlap":0.75,"win_func":"hann","data":"magnitude","fscale":"log","start":80.0,"stop":4000.0,"gain":1.0,"frequencyGain":0.0,"drange":120.0,"limit":0.0}
```

Response:

```json
{"ok":true,"cmd":"open-analysis","analysisId":"a1","sampleRate":44100,"windowSize":2048,"hopSize":512,"overlap":0.75,"windowFunc":"hann","data":"magnitude","fscale":"log","startHz":80.0,"stopHz":4000.0,"gain":1.0,"frequencyGain":0.0,"drange":120.0,"limit":0.0,"binding":"native-static","frameCount":83,"binCount":1025,"durationS":1.0}
```

### `point-query`

Request:

```json
{"cmd":"point-query","analysisId":"a1","timeSec":0.50,"frequencyHz":440.0}
```

Response:

```json
{"ok":true,"cmd":"point-query","analysisId":"a1","frameIndex":41,"binIndex":20,"frameTimeSec":0.499,"binHz":430.664,"value":0.182,"magnitude":0.182,"db":-29.6,"displayDb":-29.6,"normalized":0.753,"phase":1.047,"unwrappedPhase":1.047}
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
{"ok":true,"cmd":"get-tile","analysisId":"a1","frameStart":40,"frameCount":2,"binStart":4,"binCount":16,"sourceBinCount":182,"data":"magnitude","fscale":"log","viewStartHz":80.0,"viewStopHz":4000.0,"binFrequenciesHz":[80.0,97.2,...,4000.0],"frames":[{"frameIndex":40,"timeSec":0.487,"bins":[...]},{"frameIndex":41,"timeSec":0.499,"bins":[...]}]}
```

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
- `point-query` and `area-query` keep magnitude-derived fields (`magnitude`, `db`) stable; `displayDb` and `normalized` apply view transforms such as `gain`, `frequencyGain`, `drange`, and `limit`, while `value` / `meanValue` / `peakValue` follow the selected `data` mode.
- `start` and `stop` affect the default tile view range; they do not crop the canonical FFT data store.
- `get-tile` now returns `binFrequenciesHz` for the emitted `bins`; with `fscale=log`, tile magnitudes are interpolated from canonical linear FFT bins onto a log-spaced display frequency map.
- With `data=reassign`, tile values and `value` / `meanValue` / `peakValue` fields come from a worker-owned reassigned-magnitude buffer populated by time/frequency correction math; `magnitude`, `db`, `displayDb`, and `normalized` remain anchored to the canonical magnitude store.
- With `data=phase`, tile values and `value` fields use wrapped radians in `[-pi, pi]`; with `data=uphase`, values use frequency-axis unwrapped radians for the same underlying frames.
- `frequencyGain` follows the Audacity-style frequency-dependent dB shaping idea: lower-than-1kHz bins are attenuated and higher-than-1kHz bins are boosted in display-oriented fields, without changing canonical magnitudes.
- Supported analysis-affecting options in this probe: `window`, `hop`, `overlap`, `channel`, `win_func`, `data`, `fscale`, `start`, `stop`, `gain`, `frequencyGain`, `drange`, `limit`.
- Raster-only `showspectrumpic` options such as `size`, `slide`, `color`, `rotation`, `legend`, `opacity`, and `fps` are intentionally out of scope for this contract.
- This is a proof-of-shape artifact, not the final shipping worker protocol.