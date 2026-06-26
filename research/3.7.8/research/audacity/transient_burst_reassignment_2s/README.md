# Audacity transient_burst_reassignment_2s Capture Log

Date: 2026-06-07
Status: capture saved via reusable mod-script-pipe session and PrintWindow
Fixture: `C:\projects\KKMindWave\SpectrumCore\cli\build\x64\transient_burst_reassignment_2s.wav`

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
- SHA256: `A2715D3D15283AE9AAFEEF9B21CBB04942AE0FC85C021DF73242919A00855BAE`

## Observations

- Imported track metadata is recorded in `capture-session.log`.
- The capture shows repeated short vertical burst columns at regular half-second spacing rather than continuous horizontal tonal bands.
- Within each burst, brighter localized energy appears around several fixed frequency zones, including a mid band near `700` Hz and higher bands above `1.5 kHz`.
- This pack fixes the runtime surface to real Audacity rather than inferred source semantics alone.
