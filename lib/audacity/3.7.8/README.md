# Audacity 3.7.8 Workspace

This folder is prepared for repeating the reference-pack workflow against the `vendor/audacity/3.7.8` source tree.

## Current Contents

- `research/tmp/`: normalized generator scripts copied from the AU4 workflow and adapted for 3.7.8 defaults.
- `scripts/`: reserved for 3.7.8-specific build and utility scripts.

## Path Policy

All scripts and docs in this folder use workspace-relative paths only.

## Default Runtime Assumptions

- Audacity runtime: `SpectrumCore/lib/audacity/3.7.8/build/audacity-3.7.8-win64/install/Audacity.exe`
- Pipe client dir: `SpectrumCore/lib/vendor/audacity/3.7.8/scripts/piped-work`
- Fixtures dir: `SpectrumCore/cli/build/x64`
- Output root: `SpectrumCore/lib/audacity/3.7.8/research/audacity`
