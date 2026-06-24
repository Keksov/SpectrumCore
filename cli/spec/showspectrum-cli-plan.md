# SpectrumCore CLI Compute Core — showspectrumpic Parity Plan

Status: **complete** (all 20 steps done; final summary: [showspectrum-cli-final-status.md](showspectrum-cli-final-status.md))
Created: 2026-06-09
Authoritative progress ledger: [showspectrum-cli-progress.json](showspectrum-cli-progress.json)
Scope: **CLI computational core only.** UI rendering (axes, legend, labels, color
painting, time-slider interaction) is explicitly out of scope and handled later by the UI.

This plan delivers a CLI compute core that mirrors the *computational* behaviour of
ffmpeg [`showspectrumpic`](https://ffmpeg.org/ffmpeg-filters.html#showspectrumpic),
excluding interface drawing. The end-product goal (separate, later phase) is an
Audacity-style spectrogram view on the Audio tab with a schedule-player-like time
slider — see <https://manual.audacityteam.org/man/spectrogram_view.html>. This plan
only builds the math/data layer that such a view will consume.

---

## 1. How an autonomous agent uses this plan

This plan is designed to be executed unattended, with full resumability.

### 1.1 Resume procedure (run at the start of every session)

1. Open [showspectrum-cli-progress.json](showspectrum-cli-progress.json).
2. Find the first step whose `status` is not `"done"` (scan `steps[]` in order).
   - If a step is `"in-progress"` or `"blocked"`, resume *that* step (re-run its
     verification first to see whether prior work already satisfies it).
   - Otherwise resume the first `"not-started"` step whose `dependsOn` are all `"done"`.
3. Execute the step's **Actions**, then its **Verification**.
4. Update the ledger (§1.2) and report status (§1.3).

A step is **idempotent**: re-running Actions on an already-completed step must not
corrupt state. Verification is the source of truth for "done", not the agent's memory.

### 1.2 Ledger update protocol (after every step transition)

Edit [showspectrum-cli-progress.json](showspectrum-cli-progress.json):

- On start: set the step `status` to `"in-progress"`, set `startedAt` (UTC ISO-8601).
- On pass: set `status` to `"done"`, set `finishedAt`, fill `evidence[]` with concrete
  anchors (test result file paths, command exit codes, golden file paths, commit hash).
- On failure/block: set `status` to `"blocked"`, set `blockedReason`, leave evidence of
  what failed. Do **not** advance to dependent steps.
- Append one entry to the top-level `log[]` array:
  `{ "ts": "...", "step": "S2.1", "event": "done|in-progress|blocked", "note": "..." }`.

Also tick the matching checkbox in §6 of this document (human-readable mirror). The JSON
is authoritative; the checkboxes are a convenience view.

### 1.3 Status report (print after every step)

Print a concise block to the user:

```
[Sx.y] <title> — <done|in-progress|blocked>
  tests: <pass>/<total>  (<runner output path>)
  next:  <next step id + title>
```

### 1.4 Gate discipline

- Never mark a step `"done"` unless its Verification passes with the required tolerances.
- Never start a step whose `dependsOn` are not all `"done"`.
- If a change touches the worker JSON contract, re-run the worker contract regression
  (S0.2 harness, `contract` suite) before marking done — this preserves the existing
  scoped-closure gate ([gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md)).

---

## 2. Locked decisions (Q&A, 2026-06-09)

These were confirmed with the user before planning and are binding for this plan:

| # | Decision | Choice |
|---|----------|--------|
| D1 | Compute/render boundary | **Numeric matrix is canonical**; an *optional* palette→RGB compute stage exists only to enable parity tests vs ffmpeg images. UI draws all chrome. |
| D2 | Parity precedence | **Both ffmpeg showspectrumpic and Audacity must pass**, each with documented **per-mode tolerances**. |
| D3 | CLI surface | **Unify** the one-shot argv CLI and the long-lived JSON worker on **one shared compute kernel** (no forked math). |
| D4 | Output formats | **JSONL frames** + **binary float matrix + JSON manifest** + **optional PNG/BMP** (parity tests only). |
| D5 | Parameter scope (compute) | `scale` (lin/sqrt/cbrt/log/4thrt/5thrt), `fscale` (lin/log), full `win_func` set + `overlap`, `data` (magnitude/phase/uphase), `mode` (combined/separate), `gain`/`drange`/`start`/`stop`/`saturation`, and `color/palette` **as an optional compute stage**. `legend`/`orientation`/`rotation` excluded (UI). |
| D6 | Acceptance gate | **Deterministic golden regression is primary**, plus **structural tolerance checks vs both ffmpeg and Audacity** where references exist. |
| D7 | Resumable ledger | **Tracked plan doc + JSON checkpoint** in `cli/spec` (this pair). |
| D8 | Long-file tiling | **In scope now**: streaming bounded-memory STFT + overview/tile pyramid for the time slider. |

---

## 3. Baseline — completed work this plan builds on

Do **not** reimplement these; extend them. Anchors verified 2026-06-09.

**Shared compute core (`cli/core/`)**
- [SpectrumCoreAnalysisConfig.pas](../core/SpectrumCoreAnalysisConfig.pas) — config record
  + parse/name helpers + dB/normalize/frequency projection. Already has: WindowSize,
  HopSize, Overlap, ChannelIdx, WindowFunc (hann/hamming/blackman), DataMode
  (magnitude/reassign/phase/uphase), FrequencyScale (lin/log), Start/StopFrequencyHz,
  Gain, FrequencyGain, DynamicRangeDb (drange), LimitDb (limit).
- [SpectrumCoreStft.pas](../core/SpectrumCoreStft.pas) — STFT + Hann/Hamming/Blackman LUTs.
- [SpectrumCoreFftwAnalysis.pas](../core/SpectrumCoreFftwAnalysis.pas) — FFTW-backed
  canonical frame/bin store; reassignment windows; phase unwrap; `PointQuery`/`AreaQuery`.
- [SpectrumCoreWavReader.pas](../core/SpectrumCoreWavReader.pas) — WAV PCM 16/32-bit.
- [SpectrumCoreViewportCache.pas](../core/SpectrumCoreViewportCache.pas) — tile reuse cache.

**Library backends (`lib/src/`)**
- FFTW static binding/backend, AVTX bridge/backend, transform kernel, backend caps.

**Entrypoints**
- [SpectrumCore.pas](../SpectrumCore.pas) — one-shot CLI (argv: input/window/hop/channel/
  scale db|linear/db-floor/db-ceil/format jsonl). **Currently uses the standalone STFT
  path, not the FFTW analysis core** — unification target (S1.2).
- [SpectrumCoreFftwWorkerProbe.pas](../SpectrumCoreFftwWorkerProbe.pas) — JSON worker:
  ping, open-analysis, point-query, area-query, get-tile, aux-transform,
  mdct-edit-preview(-range), close-analysis, quit. Contract:
  [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md).

**Fixtures & references**
- 7 canonical fixtures (R5A): `sine440_1s_mono_44k`, `multitone_440_880_1760_2s`,
  `chirp_20_8000_3s`, `impulse_train_2s`, `silence_1s`, `melodic_contour_pitch_eac_4s`,
  `transient_burst_reassignment_2s`.
- ffmpeg reference packs (BMP + logs) and Audacity captures under
  `lib/audacity/master/research/{ffmpeg,audacity}/`. **Constraint:** local ffmpeg build is
  BMP-only and **rejects `overlap` on `showspectrumpic`** (parity tuple captured via
  `showspectrum:slide=fullframe`). ffmpeg artifacts are raster-only, not queryable.
- Parity baseline [r5a-final-parity-baseline-2026-06-04.md](../../lib/audacity/master/research/comparison/r5a-final-parity-baseline-2026-06-04.md);
  gate ledger [gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md).

**Gaps this plan closes:** intensity `scale` family (sqrt/cbrt/log/4thrt/5thrt),
full `win_func` set, `saturation`, multichannel `mode`, fscale projection in the one-shot
CLI, `data` modes in the one-shot CLI, binary matrix + manifest output, optional
palette→RGB + raster, long-file streaming + overview pyramid, and an automated
golden+structural test harness.

---

## 4. Acceptance framework (built in S0.2, used by every later step)

### 4.1 Layers

1. **Golden regression (primary, deterministic).** For a fixture × parameter tuple, the
   CLI/worker output (JSONL and/or binary+manifest) is compared byte/value-wise against a
   committed golden under `cli/tests/golden/`, within numeric tolerance. First creation of
   a golden requires a structural validation pass (layer 2/3) before it is trusted.
2. **Structural checks vs ffmpeg.** Where ffmpeg can produce a reference (`showspectrum`
   BMP/log), compare *structure* within tolerance — e.g. dominant-peak bin for a known
   tone, monotonic peak track for a chirp, log-scale bin spacing — not exact pixels.
3. **Structural checks vs Audacity.** Same idea against Audacity captures for the modes
   Audacity supports.

Per-mode tolerances live in `cli/spec/parity-tolerances.json` (created in S0.2). The
fixture × parameter matrix lives in `cli/spec/parity-matrix.json`.

### 4.2 Harness layout (created in S0.2)

- `cli/scripts/run-parity-tests.ps1` — orchestrator. Flags: `-Step <id>` (run only the
  suites a step needs), `-Suite golden|structural|contract|unit|all`, `-UpdateGolden`
  (regenerate goldens; never used inside a "done" gate). Builds binaries idempotently,
  runs them on fixtures from `parity-matrix.json`, compares to goldens within
  `parity-tolerances.json`, writes results to `cli/tmp/parity/<timestamp>/` (JSON +
  human summary), exits non-zero on any failure.
- `cli/tests/` — Free Pascal numeric unit-test programs (extend the existing
  [SpectrumCoreKernelTests.pas](../../lib/tests/SpectrumCoreKernelTests.pas) pattern) for
  window coherent-gain/ENBW, scale-function identities, fscale mapping, etc.
- `cli/tests/golden/` — committed golden outputs (small, deterministic).
- Paths in ready scripts are **relative** per repo convention.

### 4.3 Pass criteria shorthand (used per step)

`PASS = golden(diff ≤ tol) AND structural(diff ≤ tol where reference exists) AND
contract-regression-green (if worker touched) AND unit-tests-green (if numeric code touched)`.

---

## 5. Output format contract (finalized in S3.1)

- **JSONL** (existing shape, extended): header/frame/footer, with all active parameters
  echoed in the header. Backward compatible with [cli-contract.md](cli-contract.md).
- **Binary matrix**: little-endian `float32`, row-major `[frame][bin]` (or per-channel
  planes for `mode=separate`), no padding. Accompanied by a **JSON manifest** sidecar:
  dims, sampleRate, window/hop/overlap, win_func, data mode, scale, fscale, start/stop,
  gain/drange/limit/saturation, channel/mode, `binFrequenciesHz[]` (or formula), frame
  times, value semantics (linear|db|normalized|scaled), and SHA-256 of the blob.
- **Optional raster** (PNG/BMP): parity-only, behind `--emit-raster`; consumes the
  optional palette→RGB stage. Never required by the compute contract.

The full byte-level spec is written to a new `cli/spec/matrix-output-contract.md` in S3.1.

---

## 6. Phases, steps, and checkpoints

Legend: `[ ]` not started · `[~]` in progress · `[x]` done. Mirror of the JSON ledger.

### Phase 0 — Resumable scaffolding & acceptance harness

- [x] **S0.1 — Ledger & status protocol.**
  - Actions: ensure [showspectrum-cli-progress.json](showspectrum-cli-progress.json)
    exists and validates; confirm the resume/report protocol (§1) is followed by a dry run
    (read ledger, print the computed "next step").
  - Verification: `pwsh -NoProfile cli/scripts/run-parity-tests.ps1 -Suite ledger` returns
    0 and prints the next actionable step. (The `ledger` suite only validates JSON shape +
    dependency DAG has no cycles.)
  - DependsOn: none.

- [x] **S0.2 — Acceptance harness skeleton.**
  - Actions: create `cli/scripts/run-parity-tests.ps1`, `cli/spec/parity-tolerances.json`,
    `cli/spec/parity-matrix.json`, `cli/tests/` (one trivial passing Pascal unit test), and
    `cli/tests/golden/.gitkeep`. Wire a `contract` suite that replays a minimal
    open-analysis→point-query→area-query→get-tile→close-analysis sequence against the
    current worker and asserts the response keys from
    [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md).
  - Verification: `run-parity-tests.ps1 -Suite all` runs, the trivial unit test passes,
    and the `contract` suite passes against the **unchanged** worker (baseline snapshot).
  - DependsOn: S0.1.

### Phase 1 — Unify the compute core (one kernel for worker + one-shot)

- [x] **S1.1 — Extend the config superset (additive).**
  - Actions: in [SpectrumCoreAnalysisConfig.pas](../core/SpectrumCoreAnalysisConfig.pas)
    add (without breaking existing fields/helpers): `IntensityScale`
    (lin/sqrt/cbrt/log/4thrt/5thrt), `Saturation: Double`, `ChannelMode`
    (combined/separate), and widen `TAnalysisWindowFunc` to the ffmpeg parity set (keep
    existing values). Add parse/name/normalize coverage + defaults that reproduce current
    behaviour when unspecified.
  - Verification: `unit` suite (new tests assert defaults == prior behaviour, parse/name
    round-trips); project builds via `cli/build_x64.bat` and
    `cli/build_fftw_worker_probe_x64.bat`.
  - DependsOn: S0.2.

- [x] **S1.2 — Route the one-shot CLI through the FFTW analysis core.**
  - Actions: refactor [SpectrumCore.pas](../SpectrumCore.pas) to build a
    `TSpectrumAnalysisConfig` and compute via the same analysis store the worker uses
    (FFTW path), instead of the standalone STFT path. Preserve every existing argv option
    and the current JSONL header/frame/footer shape (back-compat).
  - Verification: `golden` suite — one-shot JSONL on `sine440_1s_mono_44k` and
    `multitone_440_880_1760_2s` matches the pre-refactor golden within tolerance;
    `contract` suite still green (worker untouched).
  - DependsOn: S1.1.

- [x] **S1.3 — Single projection source of truth.**
  - Actions: ensure dB/normalize/scale/saturation projection is computed in exactly one
    place (config helpers) and consumed identically by worker `get-tile`/`point-query` and
    the one-shot CLI. Remove any duplicate projection math.
  - Verification: `unit` (projection identities) + `golden` (worker tile vs one-shot frame
    agree on overlapping cells within tolerance) + `contract` green.
  - DependsOn: S1.2.

### Phase 2 — showspectrumpic parameter parity (compute)

- [x] **S2.1 — Intensity `scale` family.**
  - Actions: implement lin/sqrt/cbrt/log/4thrt/5thrt in the projection helpers and expose
    via worker (`scale`) + one-shot (`--scale`). `log` must match the existing dB+drange
    behaviour; the root scales operate on normalized magnitude per ffmpeg semantics.
  - Verification: `unit` (each scale matches its closed-form on synthetic values);
    `structural` (sine440 peak/background ratio ordering across scales is monotonic as
    expected); `golden`.
  - DependsOn: S1.3.

- [x] **S2.2 — Full window-function set.**
  - Actions: add LUTs for the ffmpeg parity windows (e.g. rect, bartlett, hann(ing),
    hamming, blackman, welch, flattop, bharris, bnuttall, bhann, sine, nuttall, lanczos,
    gauss, tukey, dolph, cauchy, parzen, poisson, bohman, kaiser) in
    [SpectrumCoreStft.pas](../core/SpectrumCoreStft.pas) /
    [SpectrumCoreAnalysisConfig.pas](../core/SpectrumCoreAnalysisConfig.pas).
  - Verification: `unit` — coherent gain & ENBW per window within tolerance of reference
    values; `structural` — sine440 main-lobe/side-lobe behaviour per window vs ffmpeg
    `showspectrum`; `golden`.
  - DependsOn: S1.3.

- [x] **S2.3 — `saturation`, `gain`, `drange`, `start`/`stop`, `limit` end-to-end.**
  - Actions: confirm/complete wiring of all five through worker + one-shot; implement
    `saturation` (new). Verify `start`/`stop` clamp and `drange`/`limit` window match
    ffmpeg behaviour.
  - Verification: `unit` + `structural` (band-limited fixture respects start/stop;
    drange compresses background as expected) + `golden`.
  - DependsOn: S2.1.

- [x] **S2.4 — `data` modes through the one-shot CLI + binary path.**
  - Actions: expose magnitude/phase/uphase in [SpectrumCore.pas](../SpectrumCore.pas)
    (worker already supports them); ensure they flow into the binary matrix (S3.1 consumes).
  - Verification: `golden` (phase/uphase frames on `chirp_20_8000_3s` and
    `transient_burst_reassignment_2s`) + `contract` green.
  - DependsOn: S2.1.

- [x] **S2.5 — `fscale` lin/log projection in one-shot + tile output.**
  - Actions: ensure the one-shot CLI and `get-tile` both project bins onto lin/log
    frequency axes consistently using the shared `ProjectedFrequencyHz` helper; emit the
    resolved `binFrequenciesHz` in outputs.
  - Verification: `unit` (log spacing) + `structural` (chirp diagonal slope under log vs
    lin) + `golden`.
  - DependsOn: S2.1.

- [x] **S2.6 — `mode` combined/separate (multichannel).**
  - Actions: add per-channel analysis and combine/separate emission; binary matrix gains
    per-channel planes for `separate`. Update manifest accordingly.
  - Verification: `unit` (synthetic stereo) + `golden` (a stereo fixture; add one if
    absent) + `contract` green.
  - DependsOn: S2.3, S2.4, S2.5.

### Phase 3 — Output formats

- [x] **S3.1 — Binary matrix + JSON manifest + spec.**
  - Actions: implement the writer (float32 row-major, per-channel planes when separate) and
    the manifest sidecar; author `cli/spec/matrix-output-contract.md` (byte layout, field
    semantics, SHA-256). Expose `--format binary` / a worker `export-matrix` command (kept
    additive to the existing contract).
  - Verification: `unit` (round-trip read-back == in-memory matrix) + `golden` (manifest
    determinism: identical inputs → identical SHA-256) + `contract` green.
  - DependsOn: S2.6.

- [x] **S3.2 — JSONL ↔ binary equivalence.**
  - Actions: guarantee JSONL frames and the binary matrix encode the same values under the
    same config (one projection path from S1.3).
  - Verification: `golden` (decode both, assert equal within tolerance across all 7
    fixtures for a sampled parameter set).
  - DependsOn: S3.1.

- [x] **S3.3 — Optional palette→RGB stage + raster writer (parity only).**
  - Actions: implement a palette family (e.g. intensity/rainbow/magma/viridis) as a pure
    value→RGB mapping plus a PNG/BMP writer behind `--emit-raster`. No axes/legend.
  - Verification: `structural` (CLI raster vs ffmpeg `showspectrum` BMP: peak-track and
    intensity-ordering agreement within tolerance, not exact pixels). Marked
    optional/non-blocking for the core gate but must pass when `--emit-raster` is used.
  - DependsOn: S3.1.

### Phase 4 — Long-file streaming & overview pyramid (time-slider support)

- [x] **S4.1 — Streaming bounded-memory STFT.**
  - Actions: add a streaming analysis path that processes long inputs within a configurable
    memory budget (frames produced/consumed without holding the whole file).
  - Verification: `unit` (streamed frames == batch frames on a medium fixture) +
    a multi-minute synthetic fixture stays under the configured budget (probe RSS/log).
  - DependsOn: S3.2.

- [x] **S4.2 — Overview pyramid + tile-by-time-range/zoom.**
  - Actions: build downsampled tiers and a `get-tile`/export path keyed by `(timeStart,
    timeEnd, zoom)` so the UI time slider can request any window at any zoom. Reuse
    [SpectrumCoreViewportCache.pas](../core/SpectrumCoreViewportCache.pas).
  - Verification: `unit`/`golden` (tile at zoom 0 over a range == full-res slice within
    tolerance; coarser tiers are monotone reductions) + `contract` green.
  - DependsOn: S4.1.

- [x] **S4.3 — Memory budget + eviction.**
  - Actions: enforce the budget with cache eviction; expose budget config.
  - Verification: stress a long fixture with a small budget; assert no OOM, bounded RSS,
    and correct tiles after eviction/refetch.
  - DependsOn: S4.2.

### Phase 5 — Acceptance consolidation

- [x] **S5.1 — Full golden regression matrix.**
  - Actions: expand `parity-matrix.json` to cover the 7 fixtures + the long fixture across
    a sampled cross-product of scale/win_func/fscale/data/mode/gain/drange. Freeze goldens.
  - Verification: `run-parity-tests.ps1 -Suite golden` fully green.
  - DependsOn: S4.3.

- [x] **S5.2 — Structural tolerances vs ffmpeg + Audacity.**
  - Actions: finalize per-mode tolerances; document any mode where a reference is
    unavailable (e.g. ffmpeg overlap-on-showspectrumpic) and the fallback used.
  - Verification: `run-parity-tests.ps1 -Suite structural` green within
    `parity-tolerances.json`.
  - DependsOn: S5.1.

- [x] **S5.3 — Gate ledger update + final status.**
  - Actions: update [gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md)
    (or successor) with the new showspectrumpic-compute gate; write a final status summary;
    set the plan `status` to `complete` in the ledger.
  - Verification: `run-parity-tests.ps1 -Suite all` green; ledger all steps `done`.
  - DependsOn: S5.2.

---

## 7. Risks & constraints

- **ffmpeg reference is raster-only & limited.** Local build is BMP-only and rejects
  `overlap` on `showspectrumpic`; use `showspectrum:slide=fullframe` for the parity tuple
  and rely on structural (not pixel-exact) comparison. This is why D6 makes golden
  regression primary.
- **Worker contract stability.** Additive changes only; run the `contract` suite before
  any "done" on a worker-touching step to keep the scoped-closure gate intact.
- **Scope creep guard.** Audacity-only scales (mel/bark/erb/period) are **not** in D5; if
  needed for the eventual UI they get a separate follow-on plan. Chrome (legend/
  orientation/rotation/axes) stays in the UI.
- **Deferred worker integration (follow-on).** The Phase 2–4 capabilities ship through
  the core units + one-shot CLI; wiring them into the long-lived worker (`export-matrix`,
  `get-tile` by `(timeStart,timeEnd,zoom)` + overview pyramid, budgeted tile cache) is
  captured as an additive follow-on plan: [worker-integration-plan.md](worker-integration-plan.md).
- **Determinism.** Goldens must be reproducible bit-for-bit given pinned FFTW/AVTX and the
  same fixtures; record SHA-256 in manifests.

## 8. References

- ffmpeg showspectrumpic — <https://ffmpeg.org/ffmpeg-filters.html#showspectrumpic>
- Audacity Spectrogram View — <https://manual.audacityteam.org/man/spectrogram_view.html>
- Worker contract — [fftw-worker-probe-contract.md](fftw-worker-probe-contract.md)
- One-shot CLI contract — [cli-contract.md](cli-contract.md)
- Architecture decision — [backend-research-decision.md](../../lib/audacity/master/research/comparison/backend-research-decision.md)
- R5A parity baseline — [r5a-final-parity-baseline-2026-06-04.md](../../lib/audacity/master/research/comparison/r5a-final-parity-baseline-2026-06-04.md)
- Gate ledger — [gate-consolidation-status-2026-06-08.md](../../lib/audacity/master/research/comparison/gate-consolidation-status-2026-06-08.md)
