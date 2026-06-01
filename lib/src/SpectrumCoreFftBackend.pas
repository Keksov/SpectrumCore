unit SpectrumCoreFftBackend;

{$mode objfpc}{$H+}

interface

uses
  SpectrumCoreBackendCaps;

type
  TTransformBackend = class abstract
  public
    function Name: string; virtual; abstract;
    function Role: TBackendRole; virtual; abstract;
    function SupportedOperations: TKernelOperationSet; virtual; abstract;
    function Supports(AOperation: TKernelOperation): Boolean; virtual;
    function Describe: TBackendDescriptor; virtual;
  end;

implementation

function TTransformBackend.Supports(AOperation: TKernelOperation): Boolean;
begin
  Result := AOperation in SupportedOperations;
end;

function TTransformBackend.Describe: TBackendDescriptor;
begin
  Result.Name := Name;
  Result.Role := Role;
  Result.Operations := SupportedOperations;
end;

end.
