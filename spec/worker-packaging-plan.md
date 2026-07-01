# SpectrumCore Worker Packaging / Distribution Plan

Status: **complete** (closed 2026-07-01) — win64 packaging done (Phases 0–2 + WP4.1 folder-copy); Phase 3 (Linux/macOS) **cancelled/out of scope** (WP-D4); WP4.2 licensing + WP4.3 signing **deferred** to a future release-prep task (prerequisites for external public shipping)
Created: 2026-07-01
Authoritative progress ledger: [worker-packaging-progress.json](worker-packaging-progress.json)

Goal: turn the `SpectrumCoreFftwWorkerProbe` worker from a **dev-only** artifact into a
**bundled, distributable** component of the MindWave app, so end users get a working
spectrogram without a dev SpectrumCore checkout. Supersedes the "packaging deferred" note in
the Spectrogram UI plan (DU3).

## 1. Where things stand (verified 2026-07-01)
- **App runtime:** MindWave is a bun server (`server/ ./bun.exe run server.ts`) + a built
  Quasar UI served statically. **No installer / electron / dist step exists yet** (root
  `package.json` has no build scripts) — the app is run in-place from its folder.
- **Worker resolution:** [GnauralCore/server/spectrogram-bridge.ts](../../GnauralCore/server/spectrogram-bridge.ts)
  `resolveSpectrogramWorkerExe()` = `SPECTRUMCORE_WORKER_EXE` env **or** the dev sibling
  `../../SpectrumCore/build/win64/SpectrumCoreFftwWorkerProbe.exe`. **No prod/bundled path.**
- **Artifact set (win64):** `SpectrumCoreFftwWorkerProbe.exe` + 5 DLLs
  (`LibSndFile-64`, `LibMpg123-64`, `LibOpusFile-64`, `libopus`, `libogg`). DLLs are loaded
  **dynamically** (lazy). WAV-only use needs no DLLs.
- **Build:** SpectrumCore builds **win64 only** (`.bat`/`.ps1` + FPC). No Linux/macOS build.

## 2. Locked decisions (WP-D1 … WP-D8)
- **WP-D1 — Separate native subprocess** (not embedded). The worker stays a spawned process
  over JSON/stdio; packaging = bundling its binaries beside the app.
- **WP-D2 — Bundled location + resolver order.** Bundle under a per-platform dir inside the
  app, e.g. `MindWaveCore/server/vendor/spectrumcore/<platform>/`. Resolver order becomes:
  `SPECTRUMCORE_WORKER_EXE` → **bundled dir** → dev sibling. Per-platform (`win64`,
  later `linux-x86_64`/`macos-arm64`).
- **WP-D3 — Binaries are build artifacts, not committed.** The bundled exe/DLLs are produced
  by a **sync script** from the SpectrumCore build and **gitignored**; a committed
  **manifest** (files + sha256 + source build) gives provenance/integrity. *(Confirm at
  WP0.2: commit-binaries vs sync-only.)*
- **WP-D4 — win64 ONLY (REVISED 2026-07-01, owner).** Linux/macOS worker builds are **out of
  scope** for this plan (Phase 3 / WP3.1 / WP3.2 **cancelled**). If cross-platform is needed
  later it becomes a separate plan. Dev stays Windows. *(Original: win64 first, cross-platform
  as a later toolchain-gated phase.)*
- **WP-D5 — Licensing.** SpectrumCore is GPL; libsndfile/mpg123/opusfile are LGPL; libogg/
  libopus BSD. Keep DLLs **dynamically linked**; ship `NOTICE`/`LICENSE` + a written offer /
  source availability for the GPL/LGPL parts.
- **WP-D6 — Startup robustness.** Clear, actionable error if the worker or a decoder DLL is
  missing; a boot health-check (`ping`) so failures surface early, not on first analysis.
- **WP-D7 — Process.** Plan + ledger; per-step atomic commits (step-id prefixed); **no push**;
  phase-boundary review pauses; each gated step keeps `-Suite all` (SpectrumCore) + `vue-tsc`/
  `bun` (app) green.
- **WP-D8 — OPEN (owner input at WP0.2):** what is the **final distribution mechanism** for
  MindWave (folder-copy build? electron? OS installer)? This shapes Phase 4. Phases 1–2 are
  independent of it and can proceed once WP-D3 is confirmed.

## 3. Acceptance / gates
`PASS = resolver picks the bundled worker in a prod-like layout (no ENV, no dev sibling) AND
the sync script reproduces the bundle with a matching sha256 manifest AND a boot health-check
detects a missing/incompatible worker with a clear message AND existing gates stay green`.
Cross-platform + signing acceptance are per-phase.

## 4. Risks
- **No app installer yet (WP-D8).** Phase 4 can't finalize until the distribution mechanism is
  chosen; mitigated by making Phases 1–2 installer-agnostic (bundle dir + resolver + sync).
- **Cross-platform toolchains.** ~~Building the worker + native decoders on Linux/macOS is real
  effort~~ — **moot**: Linux/macOS excluded from scope (WP-D4 revised); win64 only.
- **Code signing / AV / Gatekeeper.** Unsigned native exe may be blocked on Windows/macOS →
  Phase 4 signing.
- **Version drift.** A stale bundled worker vs the UI protocol → WP2.1 version stamp + health-check.
- **Binary bloat in git** if WP-D3 flips to "commit binaries" (~2–3 MB exe + DLLs) — prefer sync.

## 5. Steps (checklist mirrors the ledger)

**Phase 0 — Plan & approval**
- [x] **WP0.1 — Plan & ledger.** This document + [worker-packaging-progress.json](worker-packaging-progress.json).
- [x] **WP0.2 — Approval gate.** Locked: **WP-D3 = sync-only** (gitignored binaries + committed
  manifest); **WP-D8 = folder-copy for now** (Phase 4 deferred). Phases 1–2 cleared. *(Paused
  before Phase 1 pending «go».)*

**Phase 1 — Bundled location + resolver + sync (win64)**
- [x] **WP1.1 — Prod resolver.** `resolveSpectrogramWorkerExe`: ENV → bundled
  `<cwd>/vendor/spectrumcore/<platform>/` → dev sibling; `workerPlatformDir` mapping;
  injectable for tests. bun 6/6 (bridge) + full server suite 20/0.
- [x] **WP1.2 — Sync/bundle script + manifest.** [bundle-worker.ps1](../scripts/bundle-worker.ps1)
  copies the win64 worker + 5 DLLs into `MindWaveCore/server/vendor/spectrumcore/win64/` +
  writes a sha256 `manifest.json`; `.gitignore` keeps binaries sync-only (manifest tracked).
  Verified: resolver finds the bundle (no ENV) and the bundled exe opens a .flac.

**Phase 2 — Startup robustness + versioning**
- [x] **WP2.1 — Version stamp + compat check.** Manifest carries `workerProtocol`;
  `SPECTROGRAM_WORKER_PROTOCOL` + pure `readBundleManifest`/`checkBundleCompat` on the server
  (missing manifest/version = not-checkable→ok; mismatch→fail w/ reason). Unit-tested; boot
  wiring in WP2.2.
- [x] **WP2.2 — Boot health-check + diagnostics.** `evaluateWorkerBundle` (exe/files/compat,
  no spawn) + `checkSpectrogramWorkerHealth` (spawn+ping); wired non-fatally into MindWave
  `server.ts` boot (logs OK / actionable warning). bun 4 missing-case tests + real health.
  **Phase 2 complete.**

**Phase 3 — Cross-platform builds** — ❌ **CANCELLED / OUT OF SCOPE** (WP-D4 revised 2026-07-01)
- [~] ~~**WP3.1 — Linux x86_64.**~~ Excluded — separate plan if ever needed.
- [~] ~~**WP3.2 — macOS arm64.**~~ Excluded — separate plan if ever needed.

**Phase 4 — Distribution & legal** (WP-D8 folder-copy)
- [x] **WP4.1 — App-packaging integration.** Satisfied by folder-copy: the sync-bundled worker
  under `server/vendor/spectrumcore/win-x64/` ships inside the app tree (the folder IS the dist).
- [ ] **WP4.2 — Licensing compliance.** ⏸ **DEFERRED** to release-prep: NOTICE/LICENSE + GPL/LGPL
  source offer + per-DLL attribution before external public shipping (dynamic linking already holds).
- [ ] **WP4.3 — Code signing.** ⏸ **DEFERRED** to release-prep: Authenticode/notarization needed
  only for external distribution, not internal folder-copy runs.

> **Plan closed 2026-07-01.** Win64 packaging goal met. Re-open (or spin a release-prep plan)
> when the app is shipped externally to pick up WP4.2/WP4.3.

## 6. References
- Consumer/resolver: [GnauralCore/server/spectrogram-bridge.ts](../../GnauralCore/server/spectrogram-bridge.ts)
- Worker build + DLL bundling (dev): [scripts/build_fftw_worker_probe_x64.bat](../scripts/build_fftw_worker_probe_x64.bat)
- Worker formats (produces the DLL set): [worker-audio-formats-plan.md](worker-audio-formats-plan.md)
- Deferral origin (DU3): [GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md](../../GnauralCore/docs/spectrogram-ui/spectrogram-ui-plan.md)
- Worker contract: [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
