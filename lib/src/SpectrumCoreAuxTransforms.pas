unit SpectrumCoreAuxTransforms;

{$mode objfpc}{$H+}

interface

uses
  SpectrumCoreBackendCaps,
  SpectrumCoreAvtxBridge,
  SpectrumCoreTransformKernel;

function ExecuteAuxTransformStrided(AKernel: TTransformKernel; AOperation: TKernelOperation;
  AFlags: TAvtxBridgeFlags; AInput: PSingle; ALogicalLength: Integer;
  AInputStrideBytes, AOutputStrideBytes: PtrInt): TAvtxFloatBuffer;
function ExecuteAuxTransform(AKernel: TTransformKernel; AOperation: TKernelOperation;
  const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteMdctForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteMdctInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteMdctInverseFull(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteDctForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteDctInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteDstForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
function ExecuteDstInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;

implementation

function ExecuteAuxTransformStrided(AKernel: TTransformKernel; AOperation: TKernelOperation;
  AFlags: TAvtxBridgeFlags; AInput: PSingle; ALogicalLength: Integer;
  AInputStrideBytes, AOutputStrideBytes: PtrInt): TAvtxFloatBuffer;
begin
  SetLength(Result, 0);
  AKernel.ExecuteAuxTransformStrided(AOperation, AFlags, AInput, ALogicalLength,
    AInputStrideBytes, AOutputStrideBytes, Result);
end;

function ExecuteAuxTransform(AKernel: TTransformKernel; AOperation: TKernelOperation;
  const AInput: array of Single): TAvtxFloatBuffer;
begin
  SetLength(Result, 0);
  AKernel.ExecuteAuxTransform(AOperation, AInput, Result);
end;

function ExecuteMdctForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koMdctForward, AInput);
end;

function ExecuteMdctInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koMdctInverse, AInput);
end;

function ExecuteMdctInverseFull(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koMdctInverseFull, AInput);
end;

function ExecuteDctForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koDctForward, AInput);
end;

function ExecuteDctInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koDctInverse, AInput);
end;

function ExecuteDstForward(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koDstForward, AInput);
end;

function ExecuteDstInverse(AKernel: TTransformKernel; const AInput: array of Single): TAvtxFloatBuffer;
begin
  Result := ExecuteAuxTransform(AKernel, koDstInverse, AInput);
end;

end.