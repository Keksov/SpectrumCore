unit SpectrumCoreBackendCaps;

{$mode objfpc}{$H+}

interface

type
  TKernelOperation = (
    koSpectralTile,
    koPointQuery,
    koAreaQuery,
    koMdctForward,
    koMdctInverse,
    koMdctInverseFull,
    koDctForward,
    koDctInverse,
    koDstForward,
    koDstInverse
  );

  TKernelOperationSet = set of TKernelOperation;

  TBackendRole = (
    brSpectralPrimary,
    brAuxiliary,
    brExperimental
  );

  TBackendDescriptor = record
    Name: string;
    Role: TBackendRole;
    Operations: TKernelOperationSet;
  end;

function KernelOperationName(AOperation: TKernelOperation): string;
function BackendRoleName(ARole: TBackendRole): string;

implementation

function KernelOperationName(AOperation: TKernelOperation): string;
begin
  case AOperation of
    koSpectralTile:
      Result := 'spectral-tile';
    koPointQuery:
      Result := 'point-query';
    koAreaQuery:
      Result := 'area-query';
    koMdctForward:
      Result := 'mdct-forward';
    koMdctInverse:
      Result := 'mdct-inverse';
    koMdctInverseFull:
      Result := 'mdct-inverse-full';
    koDctForward:
      Result := 'dct-forward';
    koDctInverse:
      Result := 'dct-inverse';
    koDstForward:
      Result := 'dst-forward';
    koDstInverse:
      Result := 'dst-inverse';
  else
    Result := 'unknown';
  end;
end;

function BackendRoleName(ARole: TBackendRole): string;
begin
  case ARole of
    brSpectralPrimary:
      Result := 'spectral-primary';
    brAuxiliary:
      Result := 'auxiliary';
    brExperimental:
      Result := 'experimental';
  else
    Result := 'unknown';
  end;
end;

end.
