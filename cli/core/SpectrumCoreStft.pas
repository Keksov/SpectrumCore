unit SpectrumCoreStft;
{
  Short-Time Fourier Transform engine for SpectrumCore.

  Applies a Hann window to successive overlapping frames of PCM input,
  computes the real FFT via TSpecFft, and accumulates per-frame magnitude
  spectra into the result buffer.

  All arithmetic is single-precision; no external dependencies.
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils, Math, SpectrumCoreFft, SpectrumCoreAnalysisConfig;

type
  { One computed STFT frame }
  TStftFrame = record
    FrameIndex: Integer;
    TimeS:      Single;     { center time of frame in seconds }
    { Magnitudes: SpectrumSize = WindowSize/2 + 1 bins, linear amplitude }
    { stored externally in TStftResult.Data }
  end;

  { Complete STFT result.
    Data[frameIdx * SpectrumSize + binIdx] = linear magnitude }
  TStftResult = record
    FrameCount:   Integer;
    SpectrumSize: Integer;   { binCount = WindowSize/2 + 1 }
    WindowSize:   Integer;
    HopSize:      Integer;
    SampleRate:   LongWord;
    Data:         PSingle;   { caller must FreeMem }
    Frames:       array of TStftFrame;
  end;

  TStftParams = record
    WindowSize: Integer;    { power of 2; default 2048 }
    HopSize:    Integer;    { in samples; default WindowSize/4 }
    SampleRate: LongWord;   { Hz, for TimeS computation }
    WindowFunc: TAnalysisWindowFunc;
  end;

{ Run STFT over ASampleCount mono samples in ASamples.
  Returns TStftResult; caller must call StftFreeResult when done. }
function StftCompute(ASamples: PSingle; ASampleCount: Int64;
  const AParams: TStftParams): TStftResult;

{ Free heap data in result }
procedure StftFreeResult(var AResult: TStftResult);

{ Convert linear magnitude to dB.
  Floor: floor dB value (magnitudes below 10^(floor/20) map to floor). }
function MagToDb(AMag: Single; AFloor: Single): Single; inline;

{ Normalize TStftResult.Data in-place to [0..1] using db scale.
  ADbFloor: dB floor (e.g. -120). ADbCeil: dB ceiling (e.g. 0).
  After this call, Data values are in [0..1]. }
procedure StftNormalizeDb(var AResult: TStftResult;
  ADbFloor: Single; ADbCeil: Single);

implementation

function MagToDb(AMag: Single; AFloor: Single): Single;
const
  LOG20 = 8.68588963806503655302; { 20 / ln(10) }
begin
  if AMag < 1e-12 then
    Result := AFloor
  else
  begin
    Result := LOG20 * Ln(AMag);
    if Result < AFloor then Result := AFloor;
  end;
end;

function StftCompute(ASamples: PSingle; ASampleCount: Int64;
  const AParams: TStftParams): TStftResult;
var
  Fft:          TSpecFft;
  WinBuf:       array of Single;    { windowed frame, WindowSize elements }
  RealOut:      array of Single;    { re per bin, SpectrumSize elements }
  ImagOut:      array of Single;    { im per bin, SpectrumSize elements }
  Window:       array of Single;    { Hann window coefficients }
  FrameIdx:     Integer;
  SampleOffset: Int64;
  SpecSz:       Integer;
  FrameCount:   Integer;
  DestPtr:      PSingle;
  i, b:         Integer;
  Mag:          Single;
begin
  { Validate params }
  Assert(AParams.WindowSize >= 4, 'STFT: WindowSize must be >= 4');
  Assert((AParams.WindowSize and (AParams.WindowSize - 1)) = 0, 'STFT: WindowSize must be power of 2');
  Assert(AParams.HopSize > 0, 'STFT: HopSize must be > 0');
  Assert(AParams.HopSize <= AParams.WindowSize, 'STFT: HopSize must be <= WindowSize');

  Fft := TSpecFft.Create(AParams.WindowSize);
  try
    SpecSz := Fft.SpectrumSize;    { = WindowSize/2 + 1 }

    { Count frames: start at sample 0, stride by HopSize }
    FrameCount := 0;
    SampleOffset := 0;
    while SampleOffset + AParams.WindowSize <= ASampleCount do
    begin
      Inc(FrameCount);
      Inc(SampleOffset, AParams.HopSize);
    end;

    { Allocate result }
    FillChar(Result, SizeOf(Result), 0);
    Result.FrameCount   := FrameCount;
    Result.SpectrumSize := SpecSz;
    Result.WindowSize   := AParams.WindowSize;
    Result.HopSize      := AParams.HopSize;
    Result.SampleRate   := AParams.SampleRate;
    Result.Data         := GetMem(Int64(FrameCount) * SpecSz * SizeOf(Single));
    SetLength(Result.Frames, FrameCount);

    { Configured analysis window coefficients }
    SetLength(Window, AParams.WindowSize);
    BuildAnalysisWindowLut(AParams.WindowFunc, AParams.WindowSize, Window);

    SetLength(WinBuf, AParams.WindowSize);
    SetLength(RealOut, SpecSz);
    SetLength(ImagOut, SpecSz);

    { Main STFT loop }
    SampleOffset := 0;
    for FrameIdx := 0 to FrameCount - 1 do
    begin
      { Copy windowed frame into WinBuf }
      for i := 0 to AParams.WindowSize - 1 do
        WinBuf[i] := ASamples[SampleOffset + i] * Window[i];

      { Forward FFT (in-place) }
      Fft.RealFFTf(@WinBuf[0]);

      { Extract magnitude per bin }
      Fft.ReorderToFreq(@WinBuf[0], @RealOut[0], @ImagOut[0]);

      { Write magnitudes to result data plane }
      DestPtr := Result.Data + Int64(FrameIdx) * SpecSz;
      for b := 0 to SpecSz - 1 do
      begin
        Mag := Sqrt(RealOut[b] * RealOut[b] + ImagOut[b] * ImagOut[b]);
        { Scale by window normalization: 2/N for all bins except DC and Nyquist }
        if (b = 0) or (b = SpecSz - 1) then
          DestPtr[b] := Mag / AParams.WindowSize
        else
          DestPtr[b] := Mag * 2.0 / AParams.WindowSize;
      end;

      { Record frame metadata }
      Result.Frames[FrameIdx].FrameIndex := FrameIdx;
      Result.Frames[FrameIdx].TimeS      :=
        (SampleOffset + AParams.WindowSize div 2) / AParams.SampleRate;

      Inc(SampleOffset, AParams.HopSize);
    end;

  finally
    Fft.Free;
  end;
end;

procedure StftFreeResult(var AResult: TStftResult);
begin
  if AResult.Data <> nil then
  begin
    FreeMem(AResult.Data);
    AResult.Data := nil;
  end;
  SetLength(AResult.Frames, 0);
  AResult.FrameCount := 0;
end;

procedure StftNormalizeDb(var AResult: TStftResult;
  ADbFloor: Single; ADbCeil: Single);
var
  Total: Int64;
  i:     Int64;
  v:     Single;
  Range: Single;
begin
  Range := ADbCeil - ADbFloor;
  if Range <= 0 then Exit;

  Total := Int64(AResult.FrameCount) * AResult.SpectrumSize;
  for i := 0 to Total - 1 do
  begin
    v := MagToDb(AResult.Data[i], ADbFloor);
    v := (v - ADbFloor) / Range;
    if v < 0.0 then v := 0.0;
    if v > 1.0 then v := 1.0;
    AResult.Data[i] := v;
  end;
end;

end.
