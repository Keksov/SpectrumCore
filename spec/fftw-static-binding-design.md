# FFTW Static Binding Design

## Goal

Replace the current Windows DLL/import-oriented FFTW unit with a product-local Pascal binding that is compatible with the monolithic SpectrumCore worker executable.

This binding should target the current worker use case first:

- single-precision FFTW (`fftwf_*`)
- forward real-to-complex 1D plans
- long-lived worker process with in-memory spectral frames
- static/object linkage only

## Why A New Binding Is Required

The current vendor unit `fftw_s.pas` is not a safe shipping surface for the new deployment rule.

1. It hardcodes the Windows library name `libfftw3f` and declares functions as `external fftwlib name ...`.
2. Its only built-in `{$LINKLIB fftw3f}` branch is non-Windows.
3. It wraps FFTW flags as `set of enum`, but upstream FFTW defines flags as explicit unsigned bitmasks.

That third point matters:

- upstream `FFTW_ESTIMATE` is `1U << 6`
- upstream `FFTW_PATIENT` is `1U << 5`
- upstream `FFTW_EXHAUSTIVE` is `1U << 3`

A Pascal `set of (...)` encodes ordinal bit positions, not upstream macro values. So the refreshed binding should expose flags as raw integer constants, not as an enum-set abstraction.

## Minimal API Needed Right Now

The current FFTW worker probe only needs a small subset.

### Required types

```pascal
type
  TFftwfPlan = type Pointer;

  TFftwfComplex = packed record
    Re: Single;
    Im: Single;
  end;
  PFftwfComplex = ^TFftwfComplex;

  TFftwfFlags = type Cardinal;
```

### Required constants

```pascal
const
  FFTWF_FORWARD = -1;
  FFTWF_BACKWARD = 1;

  FFTWF_DESTROY_INPUT   = Cardinal(1) shl 0;
  FFTWF_UNALIGNED       = Cardinal(1) shl 1;
  FFTWF_CONSERVE_MEMORY = Cardinal(1) shl 2;
  FFTWF_EXHAUSTIVE      = Cardinal(1) shl 3;
  FFTWF_PRESERVE_INPUT  = Cardinal(1) shl 4;
  FFTWF_PATIENT         = Cardinal(1) shl 5;
  FFTWF_ESTIMATE        = Cardinal(1) shl 6;
  FFTWF_WISDOM_ONLY     = Cardinal(1) shl 21;
```

### Required functions

```pascal
function fftwf_plan_dft_r2c_1d(
  n: LongInt;
  InBuf: PSingle;
  OutBuf: PFftwfComplex;
  Flags: TFftwfFlags
): TFftwfPlan; cdecl; external name 'fftwf_plan_dft_r2c_1d';

procedure fftwf_execute(
  Plan: TFftwfPlan
); cdecl; external name 'fftwf_execute';

procedure fftwf_destroy_plan(
  Plan: TFftwfPlan
); cdecl; external name 'fftwf_destroy_plan';

function fftwf_malloc(
  Size: SizeUInt
): Pointer; cdecl; external name 'fftwf_malloc';

procedure fftwf_free(
  P: Pointer
); cdecl; external name 'fftwf_free';

procedure fftwf_cleanup;
  cdecl; external name 'fftwf_cleanup';
```

## Functions Not Needed In The First Pass

Do not carry the full vendor binding into the first static version.

These can stay out until there is a real caller:

- 2D and 3D plan constructors
- complex-to-real plans
- guru and guru64 APIs
- wisdom import/export
- thread APIs
- r2r transforms
- planner inspection utilities

## Proposed File Layout

### 1. `core/SpectrumCoreFftw3f.pas`

Purpose: single source of truth for the SpectrumCore FFTW API surface.

Rules:

- no hardcoded DLL names
- no `set of enum` flags
- only the `fftwf_*` subset the worker actually uses
- declarations use `external name 'symbol'` without binding to a library name string
- implementation includes one platform-specific static-link include

Suggested structure:

```pascal
unit SpectrumCoreFftw3f;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TFftwfPlan = type Pointer;
  TFftwfFlags = type Cardinal;

  TFftwfComplex = packed record
    Re: Single;
    Im: Single;
  end;
  PFftwfComplex = ^TFftwfComplex;

const
  FFTWF_ESTIMATE = Cardinal(1) shl 6;

function fftwf_plan_dft_r2c_1d(n: LongInt; InBuf: PSingle;
  OutBuf: PFftwfComplex; Flags: TFftwfFlags): TFftwfPlan;
  cdecl; external name 'fftwf_plan_dft_r2c_1d';
procedure fftwf_execute(Plan: TFftwfPlan);
  cdecl; external name 'fftwf_execute';
procedure fftwf_destroy_plan(Plan: TFftwfPlan);
  cdecl; external name 'fftwf_destroy_plan';
function fftwf_malloc(Size: SizeUInt): Pointer;
  cdecl; external name 'fftwf_malloc';
procedure fftwf_free(P: Pointer);
  cdecl; external name 'fftwf_free';
procedure fftwf_cleanup;
  cdecl; external name 'fftwf_cleanup';

function FftwfAllocReal(Bytes: SizeUInt): Pointer; inline;
procedure FftwfRelease(P: Pointer); inline;

implementation

{$I SpectrumCoreFftw3fStatic.inc}

function FftwfAllocReal(Bytes: SizeUInt): Pointer; inline;
begin
  Result := fftwf_malloc(Bytes);
  if Result = nil then
    raise EOutOfMemory.Create('fftwf_malloc failed');
end;

procedure FftwfRelease(P: Pointer); inline;
begin
  if P <> nil then
    fftwf_free(P);
end;

end.
```

### 2. `core/SpectrumCoreFftw3fStatic.inc`

Purpose: isolate all static/object linkage directives from the Pascal API declarations.

Rules:

- only relative paths
- only build-artifact names that belong to the chosen FFTW build
- this is the only place that may name support libraries required by the static FFTW build
- if the static artifact layout changes, update this file instead of the API unit

Expected contents:

- `{$L ...}` for exact object or archive files when reproducibility matters most
- or `{$LINKLIB ...}` together with `-Fl...` search paths when the final archive naming is stable
- any required runtime support libraries for the chosen FFTW build

Important constraint:

The static FFTW artifacts must be produced in a format that the current FPC/ld toolchain can consume. Do not assume that an MSVC `.lib` is interchangeable with a MinGW-style `.a` or raw COFF object set.

## Migration Plan For Current Worker Code

### `core/SpectrumCoreFftwAnalysis.pas`

Replace:

- `uses fftw_s`
- `complex_single`
- `fftw_plan_single`
- `fftw_plan_dft_1d(..., [fftw_estimate])`
- `fftw_getmem` / `fftw_freemem`

With:

- `uses SpectrumCoreFftw3f`
- `TFftwfComplex`
- `TFftwfPlan`
- `fftwf_plan_dft_r2c_1d(..., FFTWF_ESTIMATE)`
- `fftwf_malloc` / `fftwf_free` wrappers

This change is intentionally narrow. The analysis store and worker protocol do not need to change.

## Recommended First Implementation Boundary

Do not start by mirroring the full FFTW header.

First working boundary should be:

1. one Pascal unit for single-precision API declarations
2. one static-link include file
3. one worker migration from `fftw_s` to the new unit
4. one build proof that the resulting `SpectrumCoreFftwWorkerProbe.exe` has no external FFTW DLL dependency

## Acceptance Criteria

The refreshed binding is acceptable only if all of these are true:

1. `SpectrumCoreFftwWorkerProbe.exe` builds against the new binding without `fftw_s.pas`.
2. plan creation, execute and destroy all resolve through static/object linkage.
3. the executable starts and answers `ping` without `libfftw3f.dll` present.
4. the worker can still open an analysis and answer a point query.
5. the final binding surface is smaller than the old vendor unit and contains no unused FFTW API families.
