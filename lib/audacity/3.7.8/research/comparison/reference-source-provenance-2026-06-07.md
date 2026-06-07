# Current Local Reference Tree Provenance (Audacity 3.7.8)

Date: 2026-06-07
Status: local FFmpeg and local Audacity 3.7.8 provenance pinned for the regenerated R5A reference packs

## Scope

- Vendored FFmpeg source tree used for local `ffmpeg.exe` and `ffprobe.exe`.
- Vendored Audacity 3.7.8 source tree used for local capture runtime and source-level semantics checks.
- Local workspace-built Audacity 3.7.8 runtime used for saved reference captures.

## FFmpeg Vendored Source Tree

- Path: `SpectrumCore/lib/vendor/FFmpeg`
- Git remote: `https://github.com/FFmpeg/FFmpeg.git`
- Git revision: `bf608f16fd6772b1977a2637e8ab49644f6b5eb5`
- Working tree status: `clean`
- Version marker from `RELEASE`: `8.0.git`
- Key-file SHA256:
  - `README.md`: `7E30F809D40454EBC467CF473A063D7306F5EB836DCA6B80668C4427D8845914`
  - `LICENSE.md`: `2E1D16C72FD74E12063776371DA757322F8B77589386532F4FD8634BDE7DE1AF`
  - `RELEASE`: `EC416D91D2C97CDD5792600AB6A97D60B754ED2FF77CA816D4C18B8500A3A8D8`

Built runtime hashes used by the reference flow:

- `ffmpeg.exe`: `8D79A3B81DE3F741BBED1D4676EB8096B01D0529BABE576B61F05D066E28F29B`
- `ffprobe.exe`: `197EE91C680CD2797AE07F15444244AFA22F275611D6EC3F1ACB1026A001357B`

## Audacity 3.7.8 Vendored Source Tree

- Path: `SpectrumCore/lib/vendor/audacity/3.7.8`
- Git remote: `https://github.com/audacity/audacity.git`
- Git revision: `522b48fcaeb86d78d0e1f944f80c060af3527728`
- Working tree status: `clean`
- Version markers from `CMakeLists.txt`:
  - `AUDACITY_VERSION=3`
  - `AUDACITY_RELEASE=7`
  - `AUDACITY_REVISION=8`
  - `AUDACITY_MODLEVEL=0`
- Key-file SHA256:
  - `README.md`: `32F3DE30D26C3E8BD403940E7433727E9C2A4E49BAED21B14BAB789F8153015A`
  - `LICENSE.txt`: `1580FFB4A0C6BBB716324C645682964120EAE418B9A1C51842CDA140343CB139`
  - `CMakeLists.txt`: `94F3D2C56A851B82FB1AC65ACC59CF5A2F176F0E8EE7C0AD5E07E2F199D17A66`

## Workspace Audacity Capture Runtime

- Runtime path (workspace-relative): `SpectrumCore/lib/audacity/3.7.8/build/audacity-3.7.8-win64/install/Audacity.exe`
- Runtime file version: `3,7,8,0`
- Runtime product version: `3,7,8,0`
- Runtime SHA256: `0402EF62EEB244B821E6E5F11984B0563011057C85F8BCB3BA6DA91890498AB5`
- Script module path (workspace-relative): `SpectrumCore/lib/audacity/3.7.8/build/audacity-3.7.8-win64/install/modules/mod-script-pipe.dll`
- Script module SHA256: `BE5A665395F646390DB2708C1ABF01D1939E23F57426A580FDD6698A2AA1341E`
- Pipe client path (workspace-relative): `SpectrumCore/lib/vendor/audacity/3.7.8/scripts/piped-work/pipeclient.py`

## Provenance Conclusion

- The regenerated R5A reference flow is now tied to a local, workspace-built Audacity 3.7.8 runtime with a hash-pinned `mod-script-pipe.dll`.
- This removes the prior dependency on an external Audacity runtime for parity captures.
- For canonical reproducibility decisions, this document supersedes the AU4-era runtime caveat in `master/research/comparison/reference-source-provenance-2026-06-04.md`.
