program SpectrumCoreKernelTests;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils,
  Math,
  SpectrumCoreBackendCaps,
  SpectrumCoreFftw3f,
  SpectrumCoreAvtxBridge,
  SpectrumCoreAuxTransforms,
  SpectrumCoreAuxTransformRequests,
  SpectrumCoreFftwBackend,
  SpectrumCoreAvtxBackend,
  SpectrumCoreTransformKernel;

procedure AssertTrue(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise Exception.Create(AMessage);
end;

procedure AssertEquals(const AExpected, AActual, AMessage: string);
begin
  if AExpected <> AActual then
    raise Exception.CreateFmt('%s Expected="%s" Actual="%s"',
      [AMessage, AExpected, AActual]);
end;

procedure AssertEqualsInt(AExpected, AActual: LongInt; const AMessage: string);
begin
  if AExpected <> AActual then
    raise Exception.CreateFmt('%s Expected=%d Actual=%d',
      [AMessage, AExpected, AActual]);
end;

procedure AssertNear(AExpected, AActual, AEpsilon: Double; const AMessage: string);
begin
  if Abs(AExpected - AActual) > AEpsilon then
    raise Exception.CreateFmt('%s Expected=%.8f Actual=%.8f Delta=%.8f',
      [AMessage, AExpected, AActual, Abs(AExpected - AActual)]);
end;

function CalcDctForwardExpected(const AInput: array of Single; ACoeffIndex: Integer): Double;
var
  SampleIndex: Integer;
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  Result := 0.0;
  for SampleIndex := 0 to SampleCount - 1 do
    Result := Result + AInput[SampleIndex] *
      Cos((Pi / SampleCount) * ((SampleIndex + 0.5) * ACoeffIndex));
end;

function CalcDstForwardExpected(const AInput: array of Single; ACoeffIndex: Integer): Double;
var
  SampleIndex: Integer;
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  Result := 0.0;
  for SampleIndex := 0 to SampleCount - 1 do
    Result := Result + AInput[SampleIndex] *
      Sin((Pi / (SampleCount + 1)) * ((SampleIndex + 1.0) * (ACoeffIndex + 1.0)));
end;

function CalcDctInverseExpected(const AInput: array of Single; ASampleIndex: Integer): Double;
var
  CoeffIndex: Integer;
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  Result := AInput[0] * 0.5;
  for CoeffIndex := 1 to SampleCount - 1 do
    Result := Result + AInput[CoeffIndex] *
      Cos((Pi / SampleCount) * (CoeffIndex * (ASampleIndex + 0.5)));
end;

function CalcDstInverseExpected(const AInput: array of Single; ASampleIndex: Integer): Double;
var
  CoeffIndex: Integer;
  SampleCount: Integer;
begin
  SampleCount := Length(AInput);
  Result := 0.0;
  for CoeffIndex := 0 to SampleCount - 1 do
    Result := Result + AInput[CoeffIndex] *
      Sin((Pi / (SampleCount + 1)) * ((ASampleIndex + 1.0) * (CoeffIndex + 1.0)));
  Result := Result * (2.0 / (SampleCount + 1));
end;

function CalcMdctForwardExpected(const AInput: array of Single; ACoeffCount, ACoeffIndex: Integer): Double;
var
  SampleIndex: Integer;
begin
  Result := 0.0;
  for SampleIndex := 0 to Length(AInput) - 1 do
    Result := Result + AInput[SampleIndex] *
      Cos((Pi / ACoeffCount) * ((SampleIndex + 0.5 + (ACoeffCount / 2.0)) * (ACoeffIndex + 0.5)));
end;

function CalcMdctInverseFullExpected(const ACoeffs: array of Single; ASampleIndex: Integer): Double;
var
  CoeffIndex: Integer;
  CoeffCount: Integer;
begin
  CoeffCount := Length(ACoeffs);
  Result := 0.0;
  for CoeffIndex := 0 to CoeffCount - 1 do
    Result := Result + ACoeffs[CoeffIndex] *
      Cos((Pi / CoeffCount) * ((ASampleIndex + 0.5 + (CoeffCount / 2.0)) * (CoeffIndex + 0.5)));
  Result := Result * (2.0 / CoeffCount);
end;

function CalcMdctInverseExpected(const ACoeffs: array of Single; ASampleIndex: Integer): Double;
begin
  { Half-length IMDCT follows the FFmpeg AV_TX_FLOAT_MDCT contract (UPSTREAM.md):
    output[n] = full[N/2 + n], not the first half of the full output. }
  Result := CalcMdctInverseFullExpected(ACoeffs, ASampleIndex + (Length(ACoeffs) div 2));
end;

function ReadStridedValue(const ABuffer: TAvtxFloatBuffer; AIndex: Integer;
  AStrideBytes: PtrInt): Single;
var
  StrideElems: Integer;
begin
  StrideElems := AStrideBytes div SizeOf(Single);
  Result := ABuffer[AIndex * StrideElems];
end;

procedure TestFftwIsPrimaryForSpectralQueries;
var
  Kernel: TTransformKernel;
  Route: TTransformRoute;
begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
    Route := Kernel.ResolveRoute(koSpectralTile);
    AssertEquals('fftw', Route.BackendName, 'Spectral tile must route to FFTW.');
    AssertTrue(Route.Role = brSpectralPrimary, 'Spectral route must be primary.');

    Route := Kernel.ResolveRoute(koPointQuery);
    AssertEquals('fftw', Route.BackendName, 'Point query must route to FFTW.');

    Route := Kernel.ResolveRoute(koAreaQuery);
    AssertEquals('fftw', Route.BackendName, 'Area query must route to FFTW.');
  finally
    Kernel.Free;
  end;
end;

procedure TestAvtxHandlesAuxiliaryTransforms;
var
  Kernel: TTransformKernel;
  Route: TTransformRoute;
begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
    Route := Kernel.ResolveRoute(koMdctForward);
    AssertEquals('avtx', Route.BackendName, 'MDCT must route to AVTX.');
    AssertTrue(Route.Role = brAuxiliary, 'AVTX route must be auxiliary.');

    Route := Kernel.ResolveRoute(koDctForward);
    AssertEquals('avtx', Route.BackendName, 'DCT must route to AVTX.');

    Route := Kernel.ResolveRoute(koDctInverse);
    AssertEquals('avtx', Route.BackendName, 'Inverse DCT must route to AVTX.');

    Route := Kernel.ResolveRoute(koDstForward);
    AssertEquals('avtx', Route.BackendName, 'DST must route to AVTX.');

    Route := Kernel.ResolveRoute(koDstInverse);
    AssertEquals('avtx', Route.BackendName, 'Inverse DST must route to AVTX.');

    Route := Kernel.ResolveRoute(koMdctInverseFull);
    AssertEquals('avtx', Route.BackendName, 'Full IMDCT must route to AVTX.');
  finally
    Kernel.Free;
  end;
end;

procedure TestMissingAuxiliaryBackendStaysExplicit;
var
  Kernel: TTransformKernel;
  AuxInput: array[0..3] of Single;
begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, nil);
  try
    AssertTrue(not Kernel.Supports(koMdctForward), 'Kernel must report missing AVTX route explicitly.');
    AuxInput[0] := 1.0;
    AuxInput[1] := -0.5;
    AuxInput[2] := 0.25;
    AuxInput[3] := 0.75;
    try
      ExecuteDctForward(Kernel, AuxInput);
      raise Exception.Create('Kernel must raise when AVTX execution is requested without an auxiliary backend.');
    except
      on E: ETransformKernel do
        AssertTrue(Pos('No backend route', E.Message) > 0,
          'Kernel must stay explicit about missing AVTX execution routes.');
    end;
  finally
    Kernel.Free;
  end;
end;

procedure TestBindingSurfaceMatchesCurrentMode;
var
  FftwBackend: TStaticFftwBackend;
  AvtxBackend: TAvtxAuxBackend;
begin
  FftwBackend := TStaticFftwBackend.Create;
  AvtxBackend := TAvtxAuxBackend.Create;
  try
{$ifdef SPECTRUMCORE_ENABLE_NATIVE_LINK}
    AssertTrue(FFTWF_BINDING_AVAILABLE,
      'FFTW binding must be available in native-link mode.');
    AssertTrue(AVTX_BRIDGE_AVAILABLE,
      'AVTX bridge must be available in native-link mode.');
    AssertTrue(FftwBackend.BindingAvailable,
      'FFTW backend availability must mirror the native-link state.');
    AssertTrue(AvtxBackend.BridgeAvailable,
      'AVTX backend availability must mirror the native-link state.');
{$else}
    AssertTrue(not FFTWF_BINDING_AVAILABLE,
      'Kernel tests should stay explicit when FFTW native link integration is disabled.');
    AssertTrue(not AVTX_BRIDGE_AVAILABLE,
      'Kernel tests should stay explicit when AVTX native link integration is disabled.');
    AssertTrue(not FftwBackend.BindingAvailable,
      'FFTW backend availability must mirror the disabled native-link state.');
    AssertTrue(not AvtxBackend.BridgeAvailable,
      'AVTX backend availability must mirror the disabled native-link state.');
{$endif}
  finally
    FftwBackend.Free;
    AvtxBackend.Free;
  end;
end;

procedure TestFftwAllocAndPlanSmoke;
const
  N = 8;
var
  InBuf: PSingle;
  OutBuf: PFftwfComplex;
  Plan: TFftwfPlan;
  Index: Integer;
begin
  InBuf := nil;
  OutBuf := nil;
  Plan := nil;
  try
    InBuf := PSingle(FftwfAlloc(SizeOf(Single) * N));
    OutBuf := PFftwfComplex(FftwfAlloc(SizeOf(TFftwfComplex) * ((N div 2) + 1)));

    for Index := 0 to N - 1 do
      InBuf[Index] := Index + 1;

    Plan := fftwf_plan_dft_r2c_1d(N, InBuf, OutBuf, FFTWF_ESTIMATE);
    AssertTrue(Plan <> nil, 'FFTW plan creation must succeed for the smoke test.');

    fftwf_execute(Plan);
    AssertTrue((OutBuf[0].Re <> 0.0) or (OutBuf[0].Im <> 0.0),
      'FFTW execution should produce a non-zero DC component for the test signal.');
  finally
    if Plan <> nil then
      fftwf_destroy_plan(Plan);
    FftwfRelease(OutBuf);
    FftwfRelease(InBuf);
    fftwf_cleanup;
  end;
end;

procedure TestAvtxRealBridgeSmoke;
const
  DctCount = 4;
  MdctCoeffCount = 4;
  MdctInputCount = MdctCoeffCount * 2;
  Epsilon = 1.0e-4;
var
  Backend: TAvtxAuxBackend;
  Kernel: TTransformKernel;
  DctInput: array[0..DctCount - 1] of Single;
  DctOutput: TAvtxFloatBuffer;
  DctInverseOutput: TAvtxFloatBuffer;
  DstOutput: TAvtxFloatBuffer;
  DstInverseOutput: TAvtxFloatBuffer;
  MdctInput: array[0..MdctInputCount - 1] of Single;
  MdctOutput: TAvtxFloatBuffer;
  ImdctInput: array[0..MdctCoeffCount - 1] of Single;
  ImdctOutput: TAvtxFloatBuffer;
  ImdctFullOutput: TAvtxFloatBuffer;
  InvalidMdctInput: array[0..2] of Single;
  InvalidMdctOutput: TAvtxFloatBuffer;
  Index: Integer;
begin
  Backend := TAvtxAuxBackend.Create;
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
  DctInput[0] := 1.0;
  DctInput[1] := -2.0;
  DctInput[2] := 0.5;
  DctInput[3] := 3.0;

  MdctInput[0] := 0.25;
  MdctInput[1] := -1.0;
  MdctInput[2] := 0.5;
  MdctInput[3] := 2.0;
  MdctInput[4] := -0.75;
  MdctInput[5] := 1.5;
  MdctInput[6] := -0.5;
  MdctInput[7] := 0.125;

  ImdctInput[0] := 1.0;
  ImdctInput[1] := -0.5;
  ImdctInput[2] := 0.25;
  ImdctInput[3] := -1.25;

  InvalidMdctInput[0] := 1.0;
  InvalidMdctInput[1] := -0.5;
  InvalidMdctInput[2] := 0.25;

  AssertEquals('avtx-bridge-tx-subset-3', AvtxBridgeVersion,
    'AVTX bridge version must come from the vendored tx subset wrapper.');
  AssertEqualsInt(5, AvtxBridgeApiLevel,
    'AVTX bridge API level must come from the built wrapper.');
  AssertTrue(not AvtxBridgeIsStub, 'Real AVTX bridge subset must not report stub mode.');
  AssertTrue(Backend.BridgeAvailable, 'AVTX backend must report the vendored tx subset as available.');
  AssertTrue(Backend.SupportsTransform(atkMdctForward), 'AVTX backend must report MDCT forward support.');
  AssertTrue(Backend.SupportsTransform(atkMdctInverse), 'AVTX backend must report MDCT inverse support.');
  AssertTrue(Backend.SupportsTransform(atkMdctInverseFull), 'AVTX backend must report full IMDCT support.');
  AssertTrue(Backend.SupportsTransform(atkDctForward), 'AVTX backend must report DCT forward support.');
  AssertTrue(Backend.SupportsTransform(atkDctInverse), 'AVTX backend must report DCT inverse support.');
  AssertTrue(Backend.SupportsTransform(atkDstForward), 'AVTX backend must report DST forward support.');
  AssertTrue(Backend.SupportsTransform(atkDstInverse), 'AVTX backend must report DST inverse support.');

  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkDctForward, DctInput, DctOutput),
    'AVTX backend DCT forward call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkDctInverse, DctInput, DctInverseOutput),
    'AVTX backend DCT inverse call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkDstForward, DctInput, DstOutput),
    'AVTX backend DST forward call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkDstInverse, DctInput, DstInverseOutput),
    'AVTX backend DST inverse call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkMdctForward, MdctInput, MdctOutput),
    'AVTX backend MDCT forward call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkMdctInverse, ImdctInput, ImdctOutput),
    'AVTX backend MDCT inverse call must succeed.');
  AssertEqualsInt(AVTX_BRIDGE_STATUS_OK, Backend.Execute(atkMdctInverseFull, ImdctInput, ImdctFullOutput),
    'AVTX backend full IMDCT call must succeed.');

  for Index := 0 to DctCount - 1 do
  begin
    AssertNear(CalcDctForwardExpected(DctInput, Index), DctOutput[Index], Epsilon,
      Format('AVTX DCT output[%d] must match the direct formula.', [Index]));
    AssertNear(CalcDctInverseExpected(DctInput, Index), DctInverseOutput[Index], Epsilon,
      Format('AVTX DCT inverse output[%d] must match the direct formula.', [Index]));
    AssertNear(CalcDstForwardExpected(DctInput, Index), DstOutput[Index], Epsilon,
      Format('AVTX DST output[%d] must match the direct formula.', [Index]));
    AssertNear(CalcDstInverseExpected(DctInput, Index), DstInverseOutput[Index], Epsilon,
      Format('AVTX DST inverse output[%d] must match the direct formula.', [Index]));
  end;

  for Index := 0 to MdctCoeffCount - 1 do
    AssertNear(CalcMdctForwardExpected(MdctInput, MdctCoeffCount, Index), MdctOutput[Index], Epsilon,
      Format('AVTX MDCT output[%d] must match the direct formula.', [Index]));

  for Index := 0 to MdctCoeffCount - 1 do
    AssertNear(CalcMdctInverseExpected(ImdctInput, Index), ImdctOutput[Index], Epsilon,
      Format('AVTX IMDCT output[%d] must match the direct formula.', [Index]));

  for Index := 0 to MdctInputCount - 1 do
    AssertNear(CalcMdctInverseFullExpected(ImdctInput, Index), ImdctFullOutput[Index], Epsilon,
      Format('AVTX full IMDCT output[%d] must match the direct formula.', [Index]));

  AssertEqualsInt(AVTX_BRIDGE_STATUS_INVALID_ARGUMENT,
    Backend.Execute(atkMdctForward, InvalidMdctInput, InvalidMdctOutput),
    'AVTX backend must reject odd or undersized MDCT forward shapes through the Pascal API.');
  AssertEqualsInt(0, Length(InvalidMdctOutput),
    'AVTX backend must leave invalid MDCT output empty when the Pascal API rejects the shape.');

  DctOutput := ExecuteDctForward(Kernel, DctInput);
  for Index := 0 to DctCount - 1 do
    AssertNear(CalcDctForwardExpected(DctInput, Index), DctOutput[Index], Epsilon,
      Format('Aux library DCT output[%d] must match the direct formula.', [Index]));

  DctInverseOutput := ExecuteDctInverse(Kernel, DctInput);
  for Index := 0 to DctCount - 1 do
    AssertNear(CalcDctInverseExpected(DctInput, Index), DctInverseOutput[Index], Epsilon,
      Format('Aux library DCT inverse output[%d] must match the direct formula.', [Index]));

  DstOutput := ExecuteDstForward(Kernel, DctInput);
  for Index := 0 to DctCount - 1 do
    AssertNear(CalcDstForwardExpected(DctInput, Index), DstOutput[Index], Epsilon,
      Format('Aux library DST output[%d] must match the direct formula.', [Index]));

  DstInverseOutput := ExecuteDstInverse(Kernel, DctInput);
  for Index := 0 to DctCount - 1 do
    AssertNear(CalcDstInverseExpected(DctInput, Index), DstInverseOutput[Index], Epsilon,
      Format('Aux library DST inverse output[%d] must match the direct formula.', [Index]));

  MdctOutput := ExecuteMdctForward(Kernel, MdctInput);
  for Index := 0 to MdctCoeffCount - 1 do
    AssertNear(CalcMdctForwardExpected(MdctInput, MdctCoeffCount, Index), MdctOutput[Index], Epsilon,
      Format('Aux library MDCT output[%d] must match the direct formula.', [Index]));

  ImdctOutput := ExecuteMdctInverse(Kernel, ImdctInput);
  for Index := 0 to MdctCoeffCount - 1 do
    AssertNear(CalcMdctInverseExpected(ImdctInput, Index), ImdctOutput[Index], Epsilon,
      Format('Aux library IMDCT output[%d] must match the direct formula.', [Index]));

  ImdctFullOutput := ExecuteMdctInverseFull(Kernel, ImdctInput);
  for Index := 0 to MdctInputCount - 1 do
    AssertNear(CalcMdctInverseFullExpected(ImdctInput, Index), ImdctFullOutput[Index], Epsilon,
      Format('Aux library full IMDCT output[%d] must match the direct formula.', [Index]));
  finally
    Kernel.Free;
    Backend.Free;
  end;
end;

procedure TestAuxTransformRequestStrideAndFlags;
const
  DctCount = 4;
  MdctCoeffCount = 4;
  StrideBytes = SizeOf(Single) * 2;
  Epsilon = 1.0e-4;
var
  Kernel: TTransformKernel;
  Request: TAuxTransformRequest;
  ResultData: TAuxTransformResult;
  DenseDctInput: array[0..DctCount - 1] of Single;
  DenseImdctInput: array[0..MdctCoeffCount - 1] of Single;
  StridedInput: TAvtxFloatBuffer;
  Index: Integer;
begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
    DenseDctInput[0] := 1.0;
    DenseDctInput[1] := -2.0;
    DenseDctInput[2] := 0.5;
    DenseDctInput[3] := 3.0;

    DenseImdctInput[0] := 1.0;
    DenseImdctInput[1] := -0.5;
    DenseImdctInput[2] := 0.25;
    DenseImdctInput[3] := -1.25;

    SetLength(StridedInput, ((DctCount - 1) * 2) + 1);
    for Index := 0 to DctCount - 1 do
      StridedInput[Index * 2] := DenseDctInput[Index];

    Request.Operation := koDctForward;
    Request.Input := StridedInput;
    Request.LogicalLength := DctCount;
    Request.InputStrideBytes := StrideBytes;
    Request.OutputStrideBytes := StrideBytes;
    Request.Flags := [atrfUnaligned];
    ExecuteAuxTransformRequest(Kernel, Request, ResultData);
    AssertEqualsInt(DctCount, ResultData.LogicalOutputLength,
      'Request-level DCT output logical length must stay compact even with strided buffers.');
    for Index := 0 to DctCount - 1 do
      AssertNear(CalcDctForwardExpected(DenseDctInput, Index),
        ReadStridedValue(ResultData.Output, Index, ResultData.OutputStrideBytes), Epsilon,
        Format('Request-level strided DCT output[%d] must match the direct formula.', [Index]));

    Request := DefaultAuxTransformRequest(koMdctInverse, DenseImdctInput);
    Include(Request.Flags, atrfFullOutput);
    ExecuteAuxTransformRequest(Kernel, Request, ResultData);
    AssertEqualsInt(MdctCoeffCount * 2, ResultData.LogicalOutputLength,
      'Request-level full IMDCT must expose full output length through flags.');
    for Index := 0 to ResultData.LogicalOutputLength - 1 do
      AssertNear(CalcMdctInverseFullExpected(DenseImdctInput, Index), ResultData.Output[Index], Epsilon,
        Format('Request-level full IMDCT output[%d] must match the direct formula.', [Index]));
  finally
    Kernel.Free;
  end;
end;

{ ADC1.1 (F-0180): from 8 values on, avtx takes a fast DST path whose scratch buffer comes from
  calloc. With two C runtimes in one exe that buffer was freed by the other heap, and the process
  died; 4 values, the only length tested before, never reached it. }
procedure TestDstLengths;
const
  LENGTHS: array[0..6] of Integer = (7, 8, 9, 15, 16, 17, 64);
  Epsilon = 1.0e-4;
var
  Kernel: TTransformKernel;
  Input: array of Single;
  Output: TAvtxFloatBuffer;
  L, Index: Integer;
begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
    for L := 0 to High(LENGTHS) do
    begin
      SetLength(Input, LENGTHS[L]);
      for Index := 0 to High(Input) do
        Input[Index] := Sin(Index * 0.7 + 1.0) * 3.0;
      Output := ExecuteDstForward(Kernel, Input);
      AssertEqualsInt(LENGTHS[L], Length(Output), 'DST forward output length.');
      for Index := 0 to High(Input) do
        AssertNear(CalcDstForwardExpected(Input, Index), Output[Index], Epsilon,
          Format('DST forward of %d values, output[%d].', [LENGTHS[L], Index]));
      Output := ExecuteDstInverse(Kernel, Input);
      AssertEqualsInt(LENGTHS[L], Length(Output), 'DST inverse output length.');
      for Index := 0 to High(Input) do
        AssertNear(CalcDstInverseExpected(Input, Index), Output[Index], Epsilon,
          Format('DST inverse of %d values, output[%d].', [LENGTHS[L], Index]));
    end;
  finally
    Kernel.Free;
  end;
end;

{ ADC1.1 (F-0181, F-0182): a request is measured against its input before anything runs. }
procedure TestAuxTransformRequestLimits;
const
  Epsilon = 1.0e-4;
  FOUR: array[0..3] of Single = (1.0, 2.0, 3.0, 4.0);
  TWO: array[0..1] of Single = (1.0, 2.0);
var
  Kernel: TTransformKernel;
  Request: TAuxTransformRequest;
  ResultData: TAuxTransformResult;
  Long: array of Single;
  Index: Integer;

  procedure MustRefuse(const AName: string);
  var
    Refused: Boolean;
  begin
    Refused := False;
    try
      ExecuteAuxTransformRequest(Kernel, Request, ResultData);
    except
      on E: Exception do
        Refused := True;
    end;
    AssertTrue(Refused, AName + ' must be refused.');
  end;

begin
  Kernel := TTransformKernel.Create(TStaticFftwBackend.Create, TAvtxAuxBackend.Create);
  try
    Request := DefaultAuxTransformRequest(koDctForward, FOUR);
    Request.LogicalLength := 5;
    MustRefuse('DCT of 5 values over an input of 4');
    Request.LogicalLength := High(Integer);
    MustRefuse('DCT of 2147483647 values over an input of 4');
    Request.LogicalLength := 3;
    Request.InputStrideBytes := 2 * SizeOf(Single);
    MustRefuse('DCT of 3 values with a stride of 2 over an input of 4');
    Request := DefaultAuxTransformRequest(koMdctForward, FOUR);
    Request.LogicalLength := 3;
    MustRefuse('MDCT of 3 coefficients (6 samples) over an input of 4');

    { fewer than the input holds: the transform of the first values, not the head of a longer one }
    Request := DefaultAuxTransformRequest(koDctForward, FOUR);
    Request.LogicalLength := 2;
    ExecuteAuxTransformRequest(Kernel, Request, ResultData);
    AssertEqualsInt(2, ResultData.LogicalOutputLength, 'DCT of the first 2 values, output length.');
    for Index := 0 to 1 do
      AssertNear(CalcDctForwardExpected(TWO, Index), ResultData.Output[Index], Epsilon,
        Format('DCT of the first 2 values, output[%d].', [Index]));

    { 65536 * 65536 + 1 values of storage are 1 in 32 bits }
    SetLength(Long, 65537);
    for Index := 0 to High(Long) do
      Long[Index] := Sin(Index);
    Request := DefaultAuxTransformRequest(koDctForward, Long);
    Request.OutputStrideBytes := 65536 * SizeOf(Single);
    MustRefuse('An output buffer longer than its index');
  finally
    Kernel.Free;
  end;
end;

begin
  try
    TestFftwIsPrimaryForSpectralQueries;
    TestAvtxHandlesAuxiliaryTransforms;
    TestMissingAuxiliaryBackendStaysExplicit;
    TestBindingSurfaceMatchesCurrentMode;
    if FFTWF_BINDING_AVAILABLE then
      TestFftwAllocAndPlanSmoke;
    if AVTX_BRIDGE_AVAILABLE then
      TestAuxTransformRequestStrideAndFlags;
    if AVTX_BRIDGE_AVAILABLE then
      TestAvtxRealBridgeSmoke;
    if AVTX_BRIDGE_AVAILABLE then
      TestAuxTransformRequestLimits;
    if AVTX_BRIDGE_AVAILABLE then
      TestDstLengths;
    Writeln('SpectrumCore library kernel tests: OK');
  except
    on E: Exception do
    begin
      Writeln('SpectrumCore library kernel tests: FAILED');
      Writeln(E.ClassName + ': ' + E.Message);
      Halt(1);
    end;
  end;
end.
