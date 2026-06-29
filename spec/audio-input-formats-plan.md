# SpectrumCore Audio Input Formats Plan (flac / ogg / mp3 / opus via uos)

Status: **superseded (worker scope)** — F1.x/F2.x are delivered by
[worker-audio-formats-plan.md](worker-audio-formats-plan.md) (the unified
`SpectrumCoreAudioReader` decodes flac/ogg/mp3/opus through the analysis core, the worker,
and the one-shot CLI; gated in `-Suite all`). F0.1/F0.2 here remain the historical record;
the uos-path note below is stale (uos now lives in `SpectrumCore/src/bindings/uos`).
Created: 2026-06-25
Authoritative progress ledger: [audio-input-formats-progress.json](audio-input-formats-progress.json)

Goal: let the compute core read **flac, ogg, mp3, opus** (in addition to WAV) by decoding
to PCM with **uos** (United Openlib of Sound), so the one-shot CLI and the worker accept
those formats directly. This is a backend prerequisite that simplifies the Spectrogram UI
plan's audio-source step (U1.2 — no server-side WAV conversion needed).

## 1. Why uos / what it provides

uos is vendored at [GnauralCore/cli/vendor/uos](../../../GnauralCore/cli/vendor/uos). It
decodes:
- **flac / ogg / wav** via **libsndfile** (`uos_libsndfile`),
- **mp3** via **libmpg123** (`uos_mpg123`),
- **opus** via **libopusfile** (`uos_opus`/`uos_opusfile`).

Offline entry point: **`uos_flat.uos_File2Buffer(filename, …): TDArFloat`** — decodes a file
straight to a float PCM buffer (no playback engine), with format auto-detection
(`TypeAudio = -1` → flac/ogg/wav=0, mp3=1, opus=2).

All required **Windows-64 DLLs are already in the repo** — no external download:
`LibSndFile-64.dll`, `LibMpg123-64.dll`, `LibOpusFile-64.dll` under
[uos examples/lib/Windows/64bit](../../../GnauralCore/cli/vendor/uos/examples/lib/Windows/64bit),
plus clean win64 `sndfile.dll`/`mpg123.dll`/`opus.dll` in SpectrumCore's Audacity build
install. `uos_loadlib` is pointed at the vendored DLLs.

## 2. Locked decisions (DF1–DF7)

See ledger `decisions`. Highlights: decode in the backend via uos `uos_File2Buffer` (DF1);
WAV stays on the existing dependency-free reader; dispatch by extension. Formats flac/ogg/
mp3/opus; all win64 DLLs already vendored (DF2). **flac is lossless → exact test vs WAV;
ogg/mp3/opus are lossy → smoke + structural only; parity goldens stay WAV** (DF3). LGPL/
modifiedLGPL, GPL-compatible (DF4). Dev-only runtime DLLs, packaging deferred (DF5). Plan +
ledger, per-step atomic commits, no push, phase pauses (DF6). Simplifies UI plan U1.2 (DF7).

## 3. Acceptance / gates

`PASS = unit (flac == wav exact) AND smoke (ogg/mp3/opus decode; sane rate/length) AND
structural (dominant peak ~ source tone) AND contract (worker opens a .flac) AND existing
WAV goldens unchanged (byte-identical)`. Final: `run-parity-tests.ps1 -Suite all` green.

## 4. Risks

- **Lossy determinism**: ogg/mp3/opus PCM is decoder-version-dependent → never golden-locked
  bit-exactly (structural/smoke only). flac/wav are exact.
- **Build/runtime deps**: linking uos source + loading 3 DLLs at runtime; WAV path stays
  dependency-free. Dev-only for now (DF5).
- **Cross-repo uos access**: reference GnauralCore's vendored uos via the FPC unit path, or
  vendor a copy into SpectrumCore — decided in F0.2.
- **Channel/rate handling**: `uos_File2Buffer` returns interleaved float; mono-channel
  extraction + sample-rate must match the `WavLoadChannel` contract (F1.1).

## 5. Steps (checklist mirrors the ledger)

**Phase 0 — Foundation**
- [x] **F0.1 — Plan & ledger.** This document + [audio-input-formats-progress.json](audio-input-formats-progress.json).
- [x] **F0.2 — uos build access + runtime DLLs + decode smoke.** Done: use uos decoder
  *bindings* directly (`uos_libsndfile`/`uos_mpg123`/`uos_opus`) — standalone, no portaudio/
  engine. Smoke (`SpectrumCoreUosSmoke.pas` + `build_uos_smoke_x64.bat`) decoded a real FLAC
  via the vendored `LibSndFile-64.dll` (44100/2ch/52992 frames). uos referenced cross-repo
  via `-Fu` (dev).

**Phase 1 — Decode + dispatch**
- [ ] **F1.1 — `SpectrumCoreUosDecoder`.** file → mono-channel float PCM + rate/channels/
  count (matches `WavLoadChannel`); format auto-detect; unit: flac == wav (exact).
- [ ] **F1.2 — Input dispatch.** `.wav` → own reader; flac/ogg/mp3/opus → uos, in the
  analysis + one-shot + worker; existing WAV goldens unchanged; contract: worker opens flac.

**Phase 2 — Coverage + finalize**
- [ ] **F2.1 — Fixtures + coverage tests.** flac/ogg/mp3/opus fixtures from a WAV fixture;
  flac == wav exact; ogg/mp3/opus smoke + structural (dominant peak).
- [ ] **F2.2 — Contracts/docs + gate + complete.** cli + worker contracts list accepted
  input formats (additive); gate-ledger entry; `-Suite all` green; plan status = complete.

## 6. References

- uos — <https://github.com/fredvs/uos> (vendored: GnauralCore/cli/vendor/uos)
- libsndfile / libmpg123 / libopus (LGPL)
- Spectrogram UI plan (consumer) — [GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md](../../../GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md)
- One-shot contract — [cli-contract.md](cli-contract.md) · Worker contract — [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
