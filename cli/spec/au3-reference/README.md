# AU3 reference sources (provenance)

Verbatim, **read-only** copies of Audacity 3.7.8 sources that the SpectrumCore
Audacity-parity plan ports. Do **not** edit these files; regenerate with:

    pwsh -NoProfile cli/scripts/extract-au3-reference.ps1

We **port** the algorithm/formulas onto our single FFT (FFTW) and do **not** compile or
link AU3 code (plan decisions DA1/DA2). Integrity is tracked in `MANIFEST.json` (SHA-256).

Audacity is licensed GPL; SpectrumCore is GPL. (c) The Audacity Team. The Pascal ports
cite these files and the Tolonen & Karjalainen (2000) reference for the EAC algorithm.
