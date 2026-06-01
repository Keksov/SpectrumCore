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
{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
  FFTWF_BINDING_AVAILABLE = True;
{$else}
  FFTWF_BINDING_AVAILABLE = False;
{$endif}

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

{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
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
{$else}
function fftwf_plan_dft_r2c_1d(n: LongInt; InBuf: PSingle;
  OutBuf: PFftwfComplex; Flags: TFftwfFlags): TFftwfPlan;
procedure fftwf_execute(Plan: TFftwfPlan);
procedure fftwf_destroy_plan(Plan: TFftwfPlan);
function fftwf_malloc(Size: SizeUInt): Pointer;
procedure fftwf_free(P: Pointer);
procedure fftwf_cleanup;
{$endif}

function FftwfAlloc(Size: SizeUInt): Pointer; inline;
procedure FftwfRelease(P: Pointer); inline;

implementation

{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
{$I SpectrumCoreFftw3fStatic.inc}
{$else}

function fftwf_plan_dft_r2c_1d(n: LongInt; InBuf: PSingle;
  OutBuf: PFftwfComplex; Flags: TFftwfFlags): TFftwfPlan;
begin
  Result := nil;
end;

procedure fftwf_execute(Plan: TFftwfPlan);
begin
end;

procedure fftwf_destroy_plan(Plan: TFftwfPlan);
begin
end;

function fftwf_malloc(Size: SizeUInt): Pointer;
begin
  Result := nil;
end;

procedure fftwf_free(P: Pointer);
begin
end;

procedure fftwf_cleanup;
begin
end;
{$endif}

function FftwfAlloc(Size: SizeUInt): Pointer; inline;
begin
  if not FFTWF_BINDING_AVAILABLE then
    raise Exception.Create('FFTW native link is not enabled.');
  Result := fftwf_malloc(Size);
  if Result = nil then
    raise EOutOfMemory.Create('fftwf_malloc failed');
end;

procedure FftwfRelease(P: Pointer); inline;
begin
  if P <> nil then
    fftwf_free(P);
end;

end.
