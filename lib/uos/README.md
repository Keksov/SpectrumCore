# Vendored uos decoder bindings (provenance)

uos decoder **bindings** (and their win64 runtime DLLs) used by SpectrumCore to decode
flac/ogg/wav/mp3/opus. Only the standalone binding units are vendored (FPC RTL deps only);
the uos engine and portaudio are **not** used. Do not edit; regenerate with:

    pwsh -NoProfile cli/scripts/extract-uos-bindings.ps1

Source: `GnauralCore/cli/vendor/uos` (fredvs/uos). uos is modified LGPL; libsndfile /
mpg123 / opusfile are LGPL -- GPL-compatible. Integrity in `MANIFEST.json` (SHA-256).
