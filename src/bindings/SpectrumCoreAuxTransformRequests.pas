unit SpectrumCoreAuxTransformRequests;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  SpectrumCoreBackendCaps,
  SpectrumCoreAvtxBridge,
  SpectrumCoreAuxTransforms,
  SpectrumCoreTransformKernel;

type
  TAuxTransformRequestFlag = (
    atrfUnaligned,
    atrfFullOutput
  );

  TAuxTransformRequestFlags = set of TAuxTransformRequestFlag;

  TAuxTransformRequest = record
    Operation: TKernelOperation;
    Input: TAvtxFloatBuffer;
    LogicalLength: Integer;
    InputStrideBytes: PtrInt;
    OutputStrideBytes: PtrInt;
    Flags: TAuxTransformRequestFlags;
  end;

  TAuxTransformResult = record
    Operation: TKernelOperation;
    Output: TAvtxFloatBuffer;
    LogicalOutputLength: Integer;
    OutputStrideBytes: PtrInt;
    EffectiveBridgeFlags: TAvtxBridgeFlags;
  end;

function DefaultAuxTransformRequest(AOperation: TKernelOperation;
  const AInput: array of Single): TAuxTransformRequest;
procedure ExecuteAuxTransformRequest(AKernel: TTransformKernel;
  const ARequest: TAuxTransformRequest; out AResult: TAuxTransformResult);

implementation

function RequestFlagsToBridgeFlags(AFlags: TAuxTransformRequestFlags): TAvtxBridgeFlags;
begin
  Result := AVTX_BRIDGE_FLAG_NONE;
  if atrfUnaligned in AFlags then
    Result := Result or AVTX_BRIDGE_FLAG_UNALIGNED;
  if atrfFullOutput in AFlags then
    Result := Result or AVTX_BRIDGE_FLAG_FULL_IMDCT;
end;

function EffectiveStride(ARequestedStride: PtrInt): PtrInt;
begin
  if ARequestedStride > 0 then
    Result := ARequestedStride
  else
    Result := SizeOf(Single);
end;

function TryMapOperationToKind(AOperation: TKernelOperation; out AKind: TAvtxTransformKind): Boolean;
begin
  case AOperation of
    koMdctForward:
      AKind := atkMdctForward;
    koMdctInverse:
      AKind := atkMdctInverse;
    koMdctInverseFull:
      AKind := atkMdctInverseFull;
    koDctForward:
      AKind := atkDctForward;
    koDctInverse:
      AKind := atkDctInverse;
    koDstForward:
      AKind := atkDstForward;
    koDstInverse:
      AKind := atkDstInverse;
  else
    Exit(False);
  end;

  Result := True;
end;

function DeriveLogicalLength(const ARequest: TAuxTransformRequest): Integer;
var
  InputStrideElems: Integer;
  DenseInputLength: Integer;
begin
  if ARequest.LogicalLength > 0 then
    Exit(ARequest.LogicalLength);

  if Length(ARequest.Input) = 0 then
    Exit(0);

  InputStrideElems := EffectiveStride(ARequest.InputStrideBytes) div SizeOf(Single);
  DenseInputLength := ((Length(ARequest.Input) - 1) div InputStrideElems) + 1;

  case ARequest.Operation of
    koMdctForward:
      if Odd(DenseInputLength) then
        Result := 0
      else
        Result := DenseInputLength div 2;
  else
    Result := DenseInputLength;
  end;
end;

{ How many input values the transform reads: a forward MDCT takes two per coefficient. }
function InputValueCount(AOperation: TKernelOperation; ALogicalLength: Integer): Int64;
begin
  Result := ALogicalLength;
  if AOperation = koMdctForward then
    Result := Result * 2;
end;

{ F-0181: the transform reads the input by the logical length and the stride, so a length the input
  does not hold is refused here, before anything runs. }
procedure CheckInputHolds(const ARequest: TAuxTransformRequest; ALogicalLength: Integer);
var
  StrideBytes: PtrInt;
  Needed: Int64;
begin
  StrideBytes := EffectiveStride(ARequest.InputStrideBytes);
  Needed := (InputValueCount(ARequest.Operation, ALogicalLength) - 1) *
    (StrideBytes div SizeOf(Single)) + 1;
  if Needed > Length(ARequest.Input) then
    raise Exception.CreateFmt(
      'aux-transform input holds %d values, logicalLength %d with inputStrideBytes %d needs %d',
      [Length(ARequest.Input), ALogicalLength, StrideBytes, Needed]);
end;

{ The compact helpers transform the whole input; a shorter logical length goes the general way. }
function CanUseCompactHelpers(const ARequest: TAuxTransformRequest; ALogicalLength: Integer): Boolean;
begin
  Result := (EffectiveStride(ARequest.InputStrideBytes) = SizeOf(Single)) and
    (EffectiveStride(ARequest.OutputStrideBytes) = SizeOf(Single)) and
    not (atrfUnaligned in ARequest.Flags) and
    (InputValueCount(ARequest.Operation, ALogicalLength) = Length(ARequest.Input));
end;

function CompactExecute(AKernel: TTransformKernel; const ARequest: TAuxTransformRequest): TAvtxFloatBuffer;
begin
  case ARequest.Operation of
    koMdctForward:
      Result := ExecuteMdctForward(AKernel, ARequest.Input);
    koMdctInverse:
      if atrfFullOutput in ARequest.Flags then
        Result := ExecuteMdctInverseFull(AKernel, ARequest.Input)
      else
        Result := ExecuteMdctInverse(AKernel, ARequest.Input);
    koMdctInverseFull:
      Result := ExecuteMdctInverseFull(AKernel, ARequest.Input);
    koDctForward:
      Result := ExecuteDctForward(AKernel, ARequest.Input);
    koDctInverse:
      Result := ExecuteDctInverse(AKernel, ARequest.Input);
    koDstForward:
      Result := ExecuteDstForward(AKernel, ARequest.Input);
    koDstInverse:
      Result := ExecuteDstInverse(AKernel, ARequest.Input);
  else
    SetLength(Result, 0);
  end;
end;

function DefaultAuxTransformRequest(AOperation: TKernelOperation;
  const AInput: array of Single): TAuxTransformRequest;
var
  Index: Integer;
begin
  Result.Operation := AOperation;
  Result.LogicalLength := 0;
  Result.InputStrideBytes := SizeOf(Single);
  Result.OutputStrideBytes := SizeOf(Single);
  Result.Flags := [];
  SetLength(Result.Input, Length(AInput));
  for Index := 0 to High(AInput) do
    Result.Input[Index] := AInput[Index];
end;

procedure ExecuteAuxTransformRequest(AKernel: TTransformKernel;
  const ARequest: TAuxTransformRequest; out AResult: TAuxTransformResult);
var
  AKind: TAvtxTransformKind;
  ALogicalLength: Integer;
  AFlags: TAvtxBridgeFlags;
  AInputStrideBytes: PtrInt;
  AOutputStrideBytes: PtrInt;
begin
  AResult.Operation := ARequest.Operation;
  AFlags := RequestFlagsToBridgeFlags(ARequest.Flags);
  AResult.EffectiveBridgeFlags := AFlags;
  AInputStrideBytes := EffectiveStride(ARequest.InputStrideBytes);
  AOutputStrideBytes := EffectiveStride(ARequest.OutputStrideBytes);
  AResult.OutputStrideBytes := AOutputStrideBytes;
  ALogicalLength := DeriveLogicalLength(ARequest);
  if ALogicalLength > 0 then
    CheckInputHolds(ARequest, ALogicalLength);

  if ALogicalLength <= 0 then
    SetLength(AResult.Output, 0)
  else if CanUseCompactHelpers(ARequest, ALogicalLength) then
    AResult.Output := CompactExecute(AKernel, ARequest)
  else
    AResult.Output := ExecuteAuxTransformStrided(AKernel, ARequest.Operation,
      AFlags, @ARequest.Input[0], ALogicalLength, AInputStrideBytes,
      AOutputStrideBytes);

  if TryMapOperationToKind(ARequest.Operation, AKind) then
    AResult.LogicalOutputLength := AvtxBridgeLogicalOutputLength(AKind,
      ALogicalLength, AFlags)
  else
    AResult.LogicalOutputLength := 0;
end;

end.