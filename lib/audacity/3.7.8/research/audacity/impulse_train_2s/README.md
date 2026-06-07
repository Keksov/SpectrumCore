# Audacity impulse_train_2s Capture Log

Date: 2026-06-07
Status: capture saved via reusable mod-script-pipe session and PrintWindow
Fixture: `C:\projects\KKMindWave\SpectrumCore\cli\build\x64\impulse_train_2s.wav`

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
- SHA256: `F9FEDD3DC0A80DB7637E6385085DAB6A19EFFD782612D596441003DF2C876239`

## Observations

- Imported track metadata is recorded in `capture-session.log`.
- The capture is dominated by evenly spaced vertical broadband flares at roughly `0.0`, `0.5`, `1.0`, and `1.5 s`.
- Between impulses the field stays near the floor with no persistent horizontal tonal bands.
- This pack fixes the runtime surface to real Audacity rather than inferred source semantics alone.
