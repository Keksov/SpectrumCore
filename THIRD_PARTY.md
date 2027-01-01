# Third-party code and libraries

SpectrumCore is distributed under the GNU General Public License, version 3 or (at your option) any later version
(`LICENSE`). FFTW is linked into the programs, and parts of the analysis are ported from Audacity: both are under the GPL,
so the whole is too.

## In this repository

| What | Where | Origin | License |
|---|---|---|---|
| Transforms (MDCT, DCT, DST) and their C bridge | `lib/vendor/avtx/` | a reduced subset written after `libavutil/tx` of FFmpeg n6.1, see `lib/vendor/avtx/tx/UPSTREAM.md` | LGPL-2.1-or-later |
| Reference sources of the ports | `spec/au3-reference/` | Audacity 3.7.8, verbatim, not compiled; hashes in its `MANIFEST.json` | GPL-2.0-or-later, the default of Audacity's source files (Audacity as a whole: GPL-3.0) |
| Pascal ports of Audacity algorithms (scales, pitch EAC, window functions) | `src/core/` | the files above, named in the units | GPL-2.0-or-later |
| `SpectrumCoreFft.pas` | `src/core/` | `RealFFTf.cpp` of Philip VanBaren (Audacity), converted by Andrew Haines, taken from uos | GPL-2.0-or-later |
| Window functions and intensity scales | `src/core/SpectrumCoreAnalysisConfig.pas` | ported from `libavfilter/window_func.h` and `avf_showspectrum.c` of FFmpeg, Copyright (c) 2012-2013 Clément Bœsch, 2013 Rudolf Polzer, 2015 Paul B Mahol | LGPL-2.1-or-later |
| Decoder bindings | `src/bindings/uos/*.pas` | uos by Fred van Stappen, <https://github.com/fredvs/uos>; hashes in `MANIFEST.json` | modified LGPL |
| `LibSndFile-64.dll` | `src/bindings/uos/win64/` | libsndfile, <https://libsndfile.github.io/libsndfile/> | LGPL-2.1-or-later |
| `LibMpg123-64.dll` | same | mpg123, <https://www.mpg123.de> | LGPL-2.1 |
| `LibOpusFile-64.dll`, `libopus.dll`, `libogg.dll` | same | opusfile, opus, ogg, <https://opus-codec.org>, <https://xiph.org/ogg/> | BSD-3-Clause |
| Patches | `patches/audacity/`, `patches/avtx/` | changes to the sources above | the license of the patched source |

## Fetched or installed for a build

| What | How it is linked | License |
|---|---|---|
| FFTW 3.3.11, <https://fftw.org> | statically; Linux and macOS: `scripts/build-spectrum.ts` downloads the archive and checks its sha256 | GPL-2.0-or-later |
| Free Pascal run-time library, <https://www.freepascal.org> | statically | LGPL-2.0-or-later with the static linking exception |
| libsndfile, mpg123, opusfile of the system (Linux: apt, macOS: Homebrew) | loaded at run time | as above |

The research tools compare against FFmpeg and Audacity, which are built apart from this repository and never linked.
