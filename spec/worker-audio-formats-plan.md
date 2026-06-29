# SpectrumCore Worker Audio Formats Plan (flac / ogg / mp3 / opus in the worker)

Status: **active**
Created: 2026-06-29
Authoritative progress ledger: [worker-audio-formats-progress.json](worker-audio-formats-progress.json)

Goal: make the **`SpectrumCoreFftwWorkerProbe`** accept **every audio format SpectrumCore can
decode** — flac, ogg, mp3, opus (via the in-repo **uos** bindings) in addition to WAV — so
`open-analysis` (and the worker's `mdct-edit-preview` source re-read) work directly on those
files. This removes the worker's WAV-only limitation and **unblocks the Spectrogram UI plan's
U1.2** (the bun server can hand the worker a `.flac` path instead of erroring / converting).

## 1. Where things stand (today)

- The worker reads **WAV only**: both input sites go through `WavLoadChannel(path, ch, out
  TWavInfo, out count): TArFloat` —
  [src/core/SpectrumCoreFftwAnalysis.pas:374](../src/core/SpectrumCoreFftwAnalysis.pas#L374)
  (analysis open) and the worker's `LoadChannelSegment`
  [src/apps/SpectrumCoreFftwWorkerProbe.pas:857](../src/apps/SpectrumCoreFftwWorkerProbe.pas#L857)
  (mdct re-read). Both use `SpectrumCoreWavReader` / `TWavInfo`.
- **uos decoder bindings are already vendored in-repo** at
  [src/bindings/uos](../src/bindings/uos) (`uos_libsndfile` = flac/ogg/wav, `uos_mpg123` =
  mp3, `uos_opusfile`/`uos_opus` = opus) with the three **win64 DLLs**
  (`LibSndFile-64.dll`, `LibMpg123-64.dll`, `LibOpusFile-64.dll`) + `MANIFEST.json`.
- The **decode-only smoke already works**: `SpectrumCoreUosSmoke.pas` +
  `scripts/build_uos_smoke_x64.bat` decode a real FLAC via the vendored DLL (no portaudio /
  uos engine). The worker build does **not** yet link uos.

## 2. Relationship to the existing plan (reconcile, no duplication)

[audio-input-formats-plan.md](audio-input-formats-plan.md) (2026-06-25) introduced the uos
approach (F0.1/F0.2 done) and listed worker support inside a broad CLI+analysis+worker scope
(F1.1/F1.2/F2.x, **stalled**, and partly stale — it still points uos at
`GnauralCore/cli/vendor/uos`; uos has since been vendored into `SpectrumCore/src/bindings/uos`).

This plan is the **worker-focused execution** of that intent and **owns the shared decoder +
input dispatch**. Because the one-shot CLI and the worker share the analysis input path,
finishing this also gives the **CLI** format support as a byproduct (verified, not the
acceptance target). On completion, the worker scope of `audio-input-formats-plan.md`
(F1.1/F1.2/F2.x) is **superseded** by this plan (WA3.2 records that).

## 3. Locked decisions (WA-D1 … WA-D7)

- **WA-D1 — Decode via the in-repo uos bindings** ([src/bindings/uos](../src/bindings/uos)):
  libsndfile (flac/ogg/wav), mpg123 (mp3), opusfile (opus). WAV **stays** on the
  dependency-free `SpectrumCoreWavReader` (fast, exact, no DLL).
- **WA-D2 — One unified reader.** A new `SpectrumCoreAudioReader` exposes
  `AudioLoadChannel(path, channelIdx, out TWavInfo, out count): TArFloat` mirroring
  `WavLoadChannel`; **both** the analysis core and the worker call it (single input path).
  Decode bindings are used directly (no portaudio/engine), as F0.2 proved.
- **WA-D3 — Lossless vs lossy.** **flac** (lossless) → **exact** match vs the equivalent WAV
  (unit-checkable). **ogg/mp3/opus** (lossy, decoder-version-dependent) → **smoke +
  structural only** (sane rate/length, dominant peak), never bit-locked. The **existing WAV
  goldens stay byte-identical** (the WAV path is untouched).
- **WA-D4 — Worker build links uos + bundles DLLs.** `build_fftw_worker_probe_x64.bat` adds
  `-Fu ..\src\bindings\uos` and copies the three win64 DLLs next to the worker exe in
  `build/win64` (dev runtime); `uos_loadlib` points at the bundled DLLs.
- **WA-D5 — Licensing.** uos (modified LGPL) + libsndfile/mpg123/opusfile (LGPL) are
  GPL-compatible; loaded as dynamic libraries. (Carries `audio-input-formats` DF4.)
- **WA-D6 — Dev-only runtime; cross-platform-ready.** win64 DLLs beside the exe for now;
  packaging deferred. Dispatch + `AudioLoadChannel` are OS-neutral; per-OS shared-lib names
  resolve through `uos_loadlib`, and the build copies platform DLLs/.so under the per-platform
  `build/<plat>` later (DC7 spirit; win64 today).
- **WA-D7 — Process.** Plan + ledger; per-step atomic commits (step-id prefixed); **no push**;
  phase-boundary review pauses; `-Suite all` (+ worker contract) green at every step.

## 4. Acceptance / gates

`PASS = unit (flac == wav, exact) AND smoke (ogg/mp3/opus decode; sane rate/length) AND
structural (dominant peak ~ source tone) AND worker contract (open-analysis on a .flac and a
lossy file -> ok + sane frameCount/binCount; mdct-edit-preview re-read works on a decoded
source) AND existing WAV goldens byte-identical`. Final: `scripts/run-parity-tests.ps1 -Suite
all` exit 0 + the uos/worker smoke.

## 5. Risks

- **Lossy nondeterminism** — ogg/mp3/opus PCM depends on the decoder build → never golden-
  locked (structural/smoke only). flac/wav are exact.
- **Runtime DLLs** — the worker now needs 3 DLLs at runtime (dev: beside the exe). The WAV
  path stays dependency-free, so WAV analysis still runs with no DLLs present.
- **Channel/rate handling** — `uos` decodes to **interleaved float**; mono-channel extraction +
  `TWavInfo` (rate/channels/count) must match the `WavLoadChannel` contract exactly so the
  STFT/analysis is identical to the WAV path for the same audio (WA1.1).
- **Two read sites** — analysis open *and* the worker mdct re-read must both route through
  `AudioLoadChannel`, or mdct-edit-preview breaks on non-WAV sources (WA1.2).
- **Fixture generation** — encoded fixtures need an encoder (vendored ffmpeg); lossy fixtures
  are committed once (regeneration is encoder-version-dependent).

## 6. Steps (checklist mirrors the ledger)

**Phase 0 — Plan**
- [ ] **WA0.1 — Plan & ledger.** This document + [worker-audio-formats-progress.json](worker-audio-formats-progress.json).

> **Empirical (WA1.1 probe):** the vendored `LibSndFile-64.dll` decodes **flac** (0x17xxxx)
> and **ogg/vorbis** (0x20xxxx) via one `sf_open` path, but **not mp3 and not ogg/opus**.
> So the split is: flac/ogg → **libsndfile**; mp3 → **mpg123**; opus → **opusfile** — matching
> the binding map. WA1.1 lands the libsndfile path (covers the flac unblocker); WA1.3 adds
> mp3/opus.

**Phase 1 — Unified decoder + dispatch** (each step: `-Suite all` green)
- [x] **WA1.1 — `SpectrumCoreAudioReader` (wav + libsndfile flac/ogg).** `AudioLoadChannel`
  mirroring `WavLoadChannel`: `.wav` → `SpectrumCoreWavReader`; flac/ogg(vorbis) → libsndfile
  → mono float, filling `TWavInfo` + count. Magic-byte detection (RIFF/fLaC/OggS+OpusHead/ID3/
  MPEG-sync) with extension fallback; mp3/opus dispatch raises until WA1.3. Test
  ([SpectrumCoreAudioReaderTests.pas](../tests/SpectrumCoreAudioReaderTests.pas)): **flac == wav
  bit-exact (max diff 0)**, ogg decodes sane, detection, mp3 raises — 11/11.
- [x] **WA1.2 — Route both input sites through it.** Analysis open + worker
  `LoadChannelSegment` (non-WAV → decode-whole-then-slice) now call `AudioLoadChannel`. WAV
  byte-identical (`-Suite all` green); **flac proven end-to-end** via the one-shot CLI.
- [x] **WA1.3 — mp3 (mpg123) + opus (opusfile) in the reader.** Both wired behind
  `AudioLoadChannel` (mp3 forced to float32; opus always 48 kHz). Fixes: `-Fu fcl-process`
  (uos_opusfile uses `pipes`) in both cfgs; vendored `libogg.dll`+`libopus.dll` (LibOpusFile's
  imports) + bundled by the builds; `SetExceptionMask` in the reader (C decoders need masked
  FP). Tests 16/16 (mp3 44100/rms 0.086, opus 48000/rms 0.088); worker opens all 5 formats;
  `-Suite all` 55/55. **Phase 1 complete.**

**Phase 2 — Worker build + runtime**
- [x] **WA2.1 — Link uos into the worker + bundle DLLs.** uos resolves via the cfg
  (`-Fu ..\src\bindings\uos`); `build_fftw_worker_probe_x64.bat` now copies the three win64
  DLLs into `build/win64`. **Proven:** deleted DLLs reappear on rebuild; worker
  `open-analysis` on a `.flac` → `ok:true` (44100, 83 frames). `-Suite all` green.

**Phase 3 — Fixtures, coverage, contract, finalize**
- [ ] **WA3.1 — Format fixtures + coverage tests.** Generate flac/ogg/mp3/opus from an
  existing WAV fixture via a reproducible script (vendored ffmpeg); commit them under
  `tests/fixtures/`. Tests: flac == wav (exact); ogg/mp3/opus decode smoke + structural
  (dominant peak ~ tone); worker contract: `open-analysis` on `.flac` + one lossy → ok +
  sane shape; mdct-edit-preview on a decoded source.
- [ ] **WA3.2 — Contracts/docs + gate + complete.** `fftw-worker-probe-contract.md` (and
  `cli-contract.md`, byproduct) list accepted input formats (additive); update
  `parity-matrix.json` / gate-ledger; reconcile `audio-input-formats-plan.md` (mark
  F1.x/F2.x superseded here); update the **UI plan U1.2** note + `SpectrogramAudioSource` so
  `.flac` is passed through to the worker (no error / no server convert);
  `run-parity-tests.ps1 -Suite all` green; set plan status = complete.

## 7. References

- uos manifest/bindings — [src/bindings/uos/MANIFEST.json](../src/bindings/uos/MANIFEST.json),
  reproducible import [scripts/extract-uos-bindings.ps1](../scripts/extract-uos-bindings.ps1)
- Decode smoke — `tests/SpectrumCoreUosSmoke.pas` + `scripts/build_uos_smoke_x64.bat`
- WAV reader (contract to mirror) — [src/core/SpectrumCoreWavReader.pas](../src/core/SpectrumCoreWavReader.pas)
- Worker contract — [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
- Broader (superseded for the worker) — [audio-input-formats-plan.md](audio-input-formats-plan.md)
- UI consumer (U1.2) — [GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md](../../GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md)
