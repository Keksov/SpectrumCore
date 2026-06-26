unit SpectrumCoreFftwBackend;

{$mode objfpc}{$H+}

interface

uses
  SpectrumCoreBackendCaps,
  SpectrumCoreFftBackend,
  SpectrumCoreFftw3f;

type
  TStaticFftwBackend = class(TTransformBackend)
  public
    function Name: string; override;
    function Role: TBackendRole; override;
    function SupportedOperations: TKernelOperationSet; override;
    function BindingAvailable: Boolean;
  end;

implementation

function TStaticFftwBackend.Name: string;
begin
  Result := 'fftw';
end;

function TStaticFftwBackend.Role: TBackendRole;
begin
  Result := brSpectralPrimary;
end;

function TStaticFftwBackend.SupportedOperations: TKernelOperationSet;
begin
  Result := [koSpectralTile, koPointQuery, koAreaQuery];
end;

function TStaticFftwBackend.BindingAvailable: Boolean;
begin
  Result := FFTWF_BINDING_AVAILABLE;
end;

end.
