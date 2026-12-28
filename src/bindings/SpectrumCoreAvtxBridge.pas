unit SpectrumCoreAvtxBridge;

{$mode objfpc}{$H+}

interface

type
  TAvtxBridgeApiLevel = type LongInt;
  TAvtxBridgeStatus = type LongInt;
  TAvtxBridgeFlags = type QWord;
  TAvtxFloatBuffer = array of Single;

type
  TAvtxTransformKind = (
    atkMdctForward,
    atkMdctInverse,
    atkMdctInverseFull,
    atkDctForward,
    atkDctInverse,
    atkDstForward,
    atkDstInverse
  );

const
  AVTX_BRIDGE_STATUS_OK = TAvtxBridgeStatus(0);
  AVTX_BRIDGE_STATUS_INVALID_ARGUMENT = TAvtxBridgeStatus(-1);
  AVTX_BRIDGE_FLAG_NONE = TAvtxBridgeFlags(0);
  AVTX_BRIDGE_FLAG_UNALIGNED = TAvtxBridgeFlags(1 shl 0);
  AVTX_BRIDGE_FLAG_FULL_IMDCT = TAvtxBridgeFlags(1 shl 1);

{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
  AVTX_BRIDGE_AVAILABLE = True;
{$else}
  AVTX_BRIDGE_AVAILABLE = False;
{$endif}

{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
function avtx_bridge_version: PAnsiChar;
  cdecl; external name 'avtx_bridge_version';
function avtx_bridge_api_level: TAvtxBridgeApiLevel;
  cdecl; external name 'avtx_bridge_api_level';
function avtx_bridge_is_stub: LongInt;
  cdecl; external name 'avtx_bridge_is_stub';
function avtx_bridge_supports_transform(ATransformKind: LongInt): LongInt;
  cdecl; external name 'avtx_bridge_supports_transform';
function avtx_bridge_execute_f32(ATransformKind: LongInt; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; AInputStrideBytes: PtrInt; ALogicalLength: LongInt;
  AOutput: PSingle; AOutputStrideBytes: PtrInt): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_execute_f32';
function avtx_bridge_dct_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_dct_forward_f32';
function avtx_bridge_dct_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_dct_inverse_f32';
function avtx_bridge_dst_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_dst_forward_f32';
function avtx_bridge_dst_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_dst_inverse_f32';
function avtx_bridge_mdct_forward_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_mdct_forward_f32';
function avtx_bridge_mdct_inverse_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_mdct_inverse_f32';
function avtx_bridge_mdct_inverse_full_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
  cdecl; external name 'avtx_bridge_mdct_inverse_full_f32';
{$else}
function avtx_bridge_version: PAnsiChar;
function avtx_bridge_api_level: TAvtxBridgeApiLevel;
function avtx_bridge_is_stub: LongInt;
function avtx_bridge_supports_transform(ATransformKind: LongInt): LongInt;
function avtx_bridge_execute_f32(ATransformKind: LongInt; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; AInputStrideBytes: PtrInt; ALogicalLength: LongInt;
  AOutput: PSingle; AOutputStrideBytes: PtrInt): TAvtxBridgeStatus;
function avtx_bridge_dct_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_dct_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_dst_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_dst_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_mdct_forward_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_mdct_inverse_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
function avtx_bridge_mdct_inverse_full_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
{$endif}

function AvtxTransformName(AKind: TAvtxTransformKind): string;
function AvtxBridgeVersion: string;
function AvtxBridgeApiLevel: TAvtxBridgeApiLevel;
function AvtxBridgeIsStub: Boolean;
function AvtxBridgeSupportsTransform(AKind: TAvtxTransformKind): Boolean;
function AvtxBridgeLogicalOutputLength(AKind: TAvtxTransformKind; ALogicalLength: Integer;
  AFlags: TAvtxBridgeFlags): Integer;
function AvtxBridgeExecuteStrided(AKind: TAvtxTransformKind; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; AInputStrideBytes: PtrInt; ALogicalLength: Integer;
  AOutputStrideBytes: PtrInt; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeDctForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeDctInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeDstForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeDstInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeMdctForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeMdctInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
function AvtxBridgeMdctInverseFull(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;

implementation

{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
{$I SpectrumCoreAvtxBridgeStatic.inc}
{$else}

function avtx_bridge_version: PAnsiChar;
begin
  Result := 'avtx-bridge-unlinked';
end;

function avtx_bridge_api_level: TAvtxBridgeApiLevel;
begin
  Result := 0;
end;

function avtx_bridge_is_stub: LongInt;
begin
  Result := 1;
end;

function avtx_bridge_supports_transform(ATransformKind: LongInt): LongInt;
begin
  Result := 0;
end;

function avtx_bridge_execute_f32(ATransformKind: LongInt; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; AInputStrideBytes: PtrInt; ALogicalLength: LongInt;
  AOutput: PSingle; AOutputStrideBytes: PtrInt): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_dct_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_dct_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_dst_forward_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_dst_inverse_f32(AInput: PSingle; ALength: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_mdct_forward_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_mdct_inverse_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;

function avtx_bridge_mdct_inverse_full_f32(AInput: PSingle; ACoeffCount: LongInt; AOutput: PSingle): TAvtxBridgeStatus;
begin
  Result := -1;
end;
{$endif}

function AvtxTransformName(AKind: TAvtxTransformKind): string;
begin
  case AKind of
    atkMdctForward:
      Result := 'mdct-forward';
    atkMdctInverse:
      Result := 'mdct-inverse';
    atkMdctInverseFull:
      Result := 'mdct-inverse-full';
    atkDctForward:
      Result := 'dct-forward';
    atkDctInverse:
      Result := 'dct-inverse';
    atkDstForward:
      Result := 'dst-forward';
    atkDstInverse:
      Result := 'dst-inverse';
  else
    Result := 'unknown';
  end;
end;

function AvtxBridgeVersion: string;
begin
  Result := string(AnsiString(avtx_bridge_version));
end;

function AvtxBridgeApiLevel: TAvtxBridgeApiLevel;
begin
  Result := avtx_bridge_api_level;
end;

function AvtxBridgeIsStub: Boolean;
begin
  Result := avtx_bridge_is_stub <> 0;
end;

function AvtxBridgeSupportsTransform(AKind: TAvtxTransformKind): Boolean;
begin
  Result := avtx_bridge_supports_transform(Ord(AKind)) <> 0;
end;

function AvtxBridgeLogicalOutputLength(AKind: TAvtxTransformKind; ALogicalLength: Integer;
  AFlags: TAvtxBridgeFlags): Integer;
begin
  if ALogicalLength <= 0 then
    Exit(0);

  case AKind of
    atkMdctForward,
    atkMdctInverse:
      if (AFlags and AVTX_BRIDGE_FLAG_FULL_IMDCT) <> 0 then
        Result := ALogicalLength * 2
      else
        Result := ALogicalLength;
    atkMdctInverseFull:
      Result := ALogicalLength * 2;
  else
    Result := ALogicalLength;
  end;
end;

function AvtxBridgeExecuteStrided(AKind: TAvtxTransformKind; AFlags: TAvtxBridgeFlags;
  AInput: PSingle; AInputStrideBytes: PtrInt; ALogicalLength: Integer;
  AOutputStrideBytes: PtrInt; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  OutputLogicalLength: Integer;
  OutputStorageLength: Int64;
begin
  SetLength(AOutput, 0);
  if (AInput = nil) or (ALogicalLength <= 0) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);
  if (AInputStrideBytes < SizeOf(Single)) or (AOutputStrideBytes < SizeOf(Single)) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);
  if ((AInputStrideBytes mod SizeOf(Single)) <> 0) or
     ((AOutputStrideBytes mod SizeOf(Single)) <> 0) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  OutputLogicalLength := AvtxBridgeLogicalOutputLength(AKind, ALogicalLength, AFlags);
  if OutputLogicalLength <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  { F-0182: counted in 64 bits — in 32 a long output with a wide stride wrapped to a tiny buffer, and
    the bridge wrote past it. A buffer its Integer index cannot reach is refused. }
  OutputStorageLength := (Int64(OutputLogicalLength) - 1) * (AOutputStrideBytes div SizeOf(Single)) + 1;
  if OutputStorageLength > High(Integer) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);
  SetLength(AOutput, OutputStorageLength);
  Result := avtx_bridge_execute_f32(Ord(AKind), AFlags, AInput,
    AInputStrideBytes, ALogicalLength, @AOutput[0], AOutputStrideBytes);
  if Result <> AVTX_BRIDGE_STATUS_OK then
    SetLength(AOutput, 0);
end;

function AvtxBridgeDctForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  if SampleCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkDctForward, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), SampleCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeDctInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  if SampleCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkDctInverse, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), SampleCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeDstForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  if SampleCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkDstForward, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), SampleCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeDstInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  if SampleCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkDstInverse, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), SampleCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeMdctForward(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  SampleCount: Integer;
  CoeffCount: Integer;
begin
  SampleCount := Length(AInput);
  if (SampleCount <= 0) or Odd(SampleCount) then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  CoeffCount := SampleCount div 2;
  Result := AvtxBridgeExecuteStrided(atkMdctForward, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), CoeffCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeMdctInverse(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  CoeffCount: Integer;
begin
  CoeffCount := Length(AInput);
  if CoeffCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkMdctInverse, AVTX_BRIDGE_FLAG_NONE,
    @AInput[0], SizeOf(Single), CoeffCount, SizeOf(Single), AOutput);
end;

function AvtxBridgeMdctInverseFull(const AInput: array of Single; out AOutput: TAvtxFloatBuffer): TAvtxBridgeStatus;
var
  CoeffCount: Integer;
begin
  CoeffCount := Length(AInput);
  if CoeffCount <= 0 then
    Exit(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT);

  Result := AvtxBridgeExecuteStrided(atkMdctInverse, AVTX_BRIDGE_FLAG_FULL_IMDCT,
    @AInput[0], SizeOf(Single), CoeffCount, SizeOf(Single), AOutput);
end;

end.
