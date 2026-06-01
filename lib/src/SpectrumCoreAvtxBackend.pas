unit SpectrumCoreAvtxBackend;

{$mode objfpc}{$H+}

interface

uses
  SpectrumCoreBackendCaps,
  SpectrumCoreFftBackend,
  SpectrumCoreAvtxBridge;

type
  TAvtxAuxBackend = class(TTransformBackend)
  public
    function Name: string; override;
    function Role: TBackendRole; override;
    function SupportedOperations: TKernelOperationSet; override;
    function SupportsTransform(AKind: TAvtxTransformKind): Boolean;
    function ExecuteStrided(AKind: TAvtxTransformKind; AFlags: TAvtxBridgeFlags;
      AInput: PSingle; ALogicalLength: Integer; AInputStrideBytes, AOutputStrideBytes: PtrInt;
      out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
    function Execute(AKind: TAvtxTransformKind; const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
    function BridgeAvailable: Boolean;
  end;

implementation

function TAvtxAuxBackend.Name: string;
begin
  Result := 'avtx';
end;

function TAvtxAuxBackend.Role: TBackendRole;
begin
  Result := brAuxiliary;
end;

function TAvtxAuxBackend.SupportedOperations: TKernelOperationSet;
begin
  Result := [koMdctForward, koMdctInverse, koMdctInverseFull,
    koDctForward, koDctInverse, koDstForward, koDstInverse];
end;

function TAvtxAuxBackend.BridgeAvailable: Boolean;
begin
  if not AVTX_BRIDGE_AVAILABLE then
    Exit(False);

  Result := (not AvtxBridgeIsStub) and
    AvtxBridgeSupportsTransform(atkMdctForward) and
    AvtxBridgeSupportsTransform(atkMdctInverse) and
    AvtxBridgeSupportsTransform(atkMdctInverseFull) and
    AvtxBridgeSupportsTransform(atkDctForward) and
    AvtxBridgeSupportsTransform(atkDctInverse) and
    AvtxBridgeSupportsTransform(atkDstForward) and
    AvtxBridgeSupportsTransform(atkDstInverse);
end;

function TAvtxAuxBackend.SupportsTransform(AKind: TAvtxTransformKind): Boolean;
begin
  Result := BridgeAvailable and AvtxBridgeSupportsTransform(AKind);
end;

function TAvtxAuxBackend.ExecuteStrided(AKind: TAvtxTransformKind; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; ALogicalLength: Integer; AInputStrideBytes, AOutputStrideBytes: PtrInt;
  out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
begin
  if not SupportsTransform(AKind) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(AKind, AFlags, AInput,
    AInputStrideBytes, ALogicalLength, AOutputStrideBytes, AOutput);
end;

function TAvtxAuxBackend.Execute(AKind: TAvtxTransformKind; const AInput: array of Single;
  out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  LogicalLength: Integer;
  Flags: TAvtxBridgeFlags;
begin
  if not SupportsTransform(AKind) or (Length(AInput) <= 0) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  case AKind of
    atkMdctForward:
      begin
        if Odd(Length(AInput)) then
          Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);
        LogicalLength := Length(AInput) div 2;
        Flags := AVTX_BRIDGE_FLAG_NONE;
      end;
    atkMdctInverse:
      begin
        LogicalLength := Length(AInput);
        Flags := AVTX_BRIDGE_FLAG_NONE;
      end;
    atkMdctInverseFull:
      begin
        LogicalLength := Length(AInput);
        Flags := AVTX_BRIDGE_FLAG_FULL_IMDCT;
      end;
    atkDctForward, atkDctInverse, atkDstForward, atkDstInverse:
      begin
        LogicalLength := Length(AInput);
        Flags := AVTX_BRIDGE_FLAG_NONE;
      end;
  else
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);
  end;

  Result := ExecuteStrided(AKind, Flags, @AInput[0], LogicalLength,
    SizeOf(Single), SizeOf(Single), AOutput);
end;

end.
