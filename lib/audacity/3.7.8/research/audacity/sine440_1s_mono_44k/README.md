# Audacity sine440_1s_mono_44k Capture Log

Date: 2026-06-07
Status: capture saved via reusable mod-script-pipe session and PrintWindow
Fixture: `C:\projects\KKMindWave\SpectrumCore\cli\build\x64\sine440_1s_mono_44k.wav`

## Runtime

- Executable (workspace-relative): `SpectrumCore/lib/audacity/3.7.8/build/audacity-3.7.8-win64/install/Audacity.exe`
- Local runtime config reports version `3.7.8`.
- Capture session preflight log saved in `..\audacity-session-preflight.log`.
- Fixture hash saved in `input-sha256.txt`.
- Full pipeclient transcript for this fixture saved in `capture-session.log`.

## Effective Spectrogram Tuple

- `MinFreq=80`
- `MaxFreq=4000`
- `Gain=0`
- `Range=120`
- `FrequencyGain=0`
- `FFTSize=2048`
- `WindowType=3`
- `Algorithm=0`
- `ScaleType=1`

## Capture Workflow

- This pack reuses one restarted Audacity parity session after the tuple was staged and activated.
- For this fixture the script executed `New`, `Import2`, `SelectTracks`, `SetTrack: Display=Spectrogram SpecPrefs=1 Height=300`, and `GetInfo: Type=Tracks Format=JSON` before the screenshot step.
- The saved artifact is a Windows `PrintWindow` capture of the Audacity main window.

## Captured Artifact

- `audacity-window-2026-06-07-printwindow.png`
- SHA256: `5D8F2E0D7990D0F5E7A945493952A19F2C666C2744A6F78A28A0C2BC3BEB4F1A`

## Observations

- Imported track metadata is recorded in `capture-session.log`.
- The capture shows one stable bright horizontal band centered between the `390` and `500` Hz ruler marks for the full `0..1 s` duration.
- Strong vertical edge flares appear at the start and end boundaries while the upper field remains comparatively dark.
- This pack fixes the runtime surface to real Audacity rather than inferred source semantics alone.
