unit SpectrumCoreTransformKernel;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  SpectrumCoreBackendCaps,
  SpectrumCoreFftBackend,
  SpectrumCoreAvtxBridge,
  SpectrumCoreAvtxBackend;

type
  ETransformKernel = class(Exception);

  TTransformRoute = record
    BackendName: string;
    Role: TBackendRole;
    Operation: TKernelOperation;
  end;

  TTransformKernel = class
  private
    FFftwBackend: TTransformBackend;
    FAvtxBackend: TTransformBackend;
  public
    constructor Create(AFftwBackend, AAvtxBackend: TTransformBackend);
    destructor Destroy; override;
    function TryResolveRoute(AOperation: TKernelOperation; out ARoute: TTransformRoute): Boolean;
    function ResolveRoute(AOperation: TKernelOperation): TTransformRoute;
    function Supports(AOperation: TKernelOperation): Boolean;
    procedure ExecuteAuxTransformStrided(AOperation: TKernelOperation;
      AFlags: TAvtxBridgeFlags; AInput: PSingle; ALogicalLength: Integer;
      AInputStrideBytes, AOutputStrideBytes: PtrInt; out AOutput: TAvtxFloatBuffer);
    procedure ExecuteAuxTransform(AOperation: TKernelOperation;
      const AInput: array of Single; out AOutput: TAvtxFloatBuffer);
    property FftwBackend: TTransformBackend read FFftwBackend;
    property AvtxBackend: TTransformBackend read FAvtxBackend;
  end;

implementation

function TryMapAuxOperationToAvtxKind(AOperation: TKernelOperation;
  out AKind: TAvtxTransformKind): Boolean;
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

constructor TTransformKernel.Create(AFftwBackend, AAvtxBackend: TTransformBackend);
begin
  inherited Create;
  FFftwBackend := AFftwBackend;
  FAvtxBackend := AAvtxBackend;
end;

destructor TTransformKernel.Destroy;
begin
  FFftwBackend.Free;
  FAvtxBackend.Free;
  inherited Destroy;
end;

function TTransformKernel.TryResolveRoute(AOperation: TKernelOperation; out ARoute: TTransformRoute): Boolean;
begin
  Result := False;

  if AOperation in [koSpectralTile, koPointQuery, koAreaQuery] then
  begin
    if (FFftwBackend <> nil) and FFftwBackend.Supports(AOperation) then
    begin
      ARoute.BackendName := FFftwBackend.Name;
      ARoute.Role := FFftwBackend.Role;
      ARoute.Operation := AOperation;
      Exit(True);
    end;
    Exit(False);
  end;

  if (FAvtxBackend <> nil) and FAvtxBackend.Supports(AOperation) then
  begin
    ARoute.BackendName := FAvtxBackend.Name;
    ARoute.Role := FAvtxBackend.Role;
    ARoute.Operation := AOperation;
    Exit(True);
  end;

  if (FFftwBackend <> nil) and FFftwBackend.Supports(AOperation) then
  begin
    ARoute.BackendName := FFftwBackend.Name;
    ARoute.Role := FFftwBackend.Role;
    ARoute.Operation := AOperation;
    Exit(True);
  end;
end;

function TTransformKernel.ResolveRoute(AOperation: TKernelOperation): TTransformRoute;
begin
  if not TryResolveRoute(AOperation, Result) then
    raise ETransformKernel.CreateFmt('No backend route for operation %s',
      [KernelOperationName(AOperation)]);
end;

function TTransformKernel.Supports(AOperation: TKernelOperation): Boolean;
var
  Route: TTransformRoute;
begin
  Result := TryResolveRoute(AOperation, Route);
end;

procedure TTransformKernel.ExecuteAuxTransformStrided(AOperation: TKernelOperation;
  AFlags: TAvtxBridgeFlags; AInput: PSingle; ALogicalLength: Integer;
  AInputStrideBytes, AOutputStrideBytes: PtrInt; out AOutput: TAvtxFloatBuffer);
var
  AKind: TAvtxTransformKind;
  Route: TTransformRoute;
  Backend: TAvtxAuxBackend;
  Status: TAvtxBridgeStatus;
begin
  if not TryMapAuxOperationToAvtxKind(AOperation, AKind) then
    raise ETransformKernel.CreateFmt('Operation %s is not an AVTX auxiliary transform',
      [KernelOperationName(AOperation)]);

  if not TryResolveRoute(AOperation, Route) then
    raise ETransformKernel.CreateFmt('No backend route for operation %s',
      [KernelOperationName(AOperation)]);

  if Route.BackendName <> 'avtx' then
    raise ETransformKernel.CreateFmt('Operation %s does not resolve to the AVTX backend',
      [KernelOperationName(AOperation)]);

  if (FAvtxBackend = nil) or not (FAvtxBackend is TAvtxAuxBackend) then
    raise ETransformKernel.Create('AVTX backend is not available for auxiliary execution');

  Backend := TAvtxAuxBackend(FAvtxBackend);
  Status := Backend.ExecuteStrided(AKind, AFlags, AInput, ALogicalLength,
    AInputStrideBytes, AOutputStrideBytes, AOutput);
  if Status <> AVTX_BRIDGE_STATUS_OK then
    raise ETransformKernel.CreateFmt('AVTX auxiliary transform %s failed with status %d',
      [KernelOperationName(AOperation), Status]);
end;

procedure TTransformKernel.ExecuteAuxTransform(AOperation: TKernelOperation;
  const AInput: array of Single; out AOutput: TAvtxFloatBuffer);
var
  AKind: TAvtxTransformKind;
  Route: TTransformRoute;
  Backend: TAvtxAuxBackend;
  Status: TAvtxBridgeStatus;
begin
  if not TryMapAuxOperationToAvtxKind(AOperation, AKind) then
    raise ETransformKernel.CreateFmt('Operation %s is not an AVTX auxiliary transform',
      [KernelOperationName(AOperation)]);

  if not TryResolveRoute(AOperation, Route) then
    raise ETransformKernel.CreateFmt('No backend route for operation %s',
      [KernelOperationName(AOperation)]);

  if Route.BackendName <> 'avtx' then
    raise ETransformKernel.CreateFmt('Operation %s does not resolve to the AVTX backend',
      [KernelOperationName(AOperation)]);

  if (FAvtxBackend = nil) or not (FAvtxBackend is TAvtxAuxBackend) then
    raise ETransformKernel.Create('AVTX backend is not available for auxiliary execution');

  Backend := TAvtxAuxBackend(FAvtxBackend);
  Status := Backend.Execute(AKind, AInput, AOutput);
  if Status <> AVTX_BRIDGE_STATUS_OK then
    raise ETransformKernel.CreateFmt('AVTX auxiliary transform %s failed with status %d',
      [KernelOperationName(AOperation), Status]);
end;

end.
