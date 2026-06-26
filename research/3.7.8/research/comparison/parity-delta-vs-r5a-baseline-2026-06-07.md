# Parity Delta vs R5A Baseline

Date: 2026-06-07
Baseline: `SpectrumCore/lib/audacity/master/research/comparison/r5a-final-parity-baseline-2026-06-04.md`
Current run: `SpectrumCore/lib/audacity/3.7.8/research/comparison/*/manifest.json`

## Summary

No parity regressions were detected.

- All seven canonical fixtures remain `match`.
- Mode coverage remains `magnitude`, `phase`, and `uphase`.
- Worker-side strict checks remain green for the regenerated 3.7.8 reference flow.

## Fixture-by-fixture Classification

- `chirp_20_8000_3s`: `match`
- `impulse_train_2s`: `match`
- `melodic_contour_pitch_eac_4s`: `match`
- `multitone_440_880_1760_2s`: `match`
- `silence_1s`: `match`
- `sine440_1s_mono_44k`: `match`
- `transient_burst_reassignment_2s`: `match`

## Conclusion

The regenerated local Audacity 3.7.8 reference path preserves the strict R5A parity behavior established in the 2026-06-04 frozen baseline.
