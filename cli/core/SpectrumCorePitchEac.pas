unit SpectrumCorePitchEac;
{
  Pitch (EAC) -- enhanced autocorrelation, for Audacity-parity (plan B2).

  Algorithm ported from Audacity 3.7.8 lib-fft/Spectrum.cpp
  ComputeSpectrum(autocorrelation = true) -- provenance copy + SHA-256 in
  cli/spec/au3-reference/. GPL; (c) the Audacity Team.
  Reference: Tolonen & Karjalainen (2000), "A computationally efficient multipitch
  analysis model".

  We port the ALGORITHM and evaluate it on our single FFT (FFTW); we do not link
  AU3's FFT (plan decisions DA1/DA2). Per spectrogram column Audacity calls
  ComputeSpectrum(buf, windowSize, windowSize, ...) -> one window, windowSize/2
  output values. The pipeline is:
    window -> rFFT -> power |X|^2 -> cube root (Tolonen-Karjalainen) -> rFFT ->
    take real part -> peak-pruning -> reverse + scale by windowSize/4.

  Both FFTs are ordinary real FFTs, so the result matches AU3 to float rounding
  (we do not need bit-exact AU3 FFT parity, DA4); peak LOCATION is what carries the
  pitch and is verified by synthetic ground-truth tests.
}

{$mode objfpc}{$H+}

interface

uses
  SpectrumCoreAnalysisConfig;

type
  TPitchEac = class
  private
    FWindowSize: Integer;
    FHalf: Integer;
    FBins: Integer;            { windowSize/2 + 1 (r2c output) }
    FWindow: array of Single;
    FInMem: Pointer;
    FOutMem: Pointer;
    FIn: PSingle;
    FOut: Pointer;             { PFftwfComplex }
    FPlan: Pointer;            { TFftwfPlan }
    FPc: array of Single;      { cube-rooted symmetric power spectrum, length N }
    FProc: array of Single;    { accumulator / pruned, length half }
    FTmp: array of Single;     { clipped copy for peak-pruning, length half }
  public
    constructor Create(AWindowSize: Integer; AWindowFunc: TAnalysisWindowFunc);
    destructor Destroy; override;
    function HalfBins: Integer;
    { ASamples must point to at least WindowSize samples; AOut receives HalfBins
      EAC values (index maps to the Audacity Pitch(EAC) vertical axis). }
    procedure ComputeFrame(ASamples: PSingle; AOut: PSingle);
  end;

implementation

uses
  SysUtils, Math, SpectrumCoreFftw3f;

function CubeRoot(AValue: Double): Double; inline;
begin
  if AValue <= 0.0 then
    Result := 0.0
  else
    Result := Exp(Ln(AValue) / 3.0);
end;

constructor TPitchEac.Create(AWindowSize: Integer; AWindowFunc: TAnalysisWindowFunc);
begin
  inherited Create;
  FWindowSize := AWindowSize;
  FHalf := AWindowSize div 2;
  FBins := (AWindowSize div 2) + 1;

  SetLength(FWindow, FWindowSize);
  BuildAnalysisWindowLut(AWindowFunc, FWindowSize, FWindow);

  SetLength(FPc, FWindowSize);
  SetLength(FProc, FHalf);
  SetLength(FTmp, FHalf);

  FInMem := FftwfAlloc(FWindowSize * SizeOf(Single));
  FOutMem := FftwfAlloc(FBins * SizeOf(TFftwfComplex));
  FIn := PSingle(FInMem);
  FOut := FOutMem;
  FPlan := fftwf_plan_dft_r2c_1d(FWindowSize, FIn, PFftwfComplex(FOut), FFTWF_ESTIMATE);
  if FPlan = nil then
    raise Exception.Create('PitchEac: failed to create r2c plan');
end;

destructor TPitchEac.Destroy;
begin
  if FPlan <> nil then
    fftwf_destroy_plan(FPlan);
  if FInMem <> nil then
    fftwf_free(FInMem);
  if FOutMem <> nil then
    fftwf_free(FOutMem);
  inherited Destroy;
end;

function TPitchEac.HalfBins: Integer;
begin
  Result := FHalf;
end;

procedure TPitchEac.ComputeFrame(ASamples: PSingle; AOut: PSingle);
var
  i, k: Integer;
  re, im: Double;
  oc: PFftwfComplex;
  scale: Double;
begin
  { 1) window the frame, real FFT }
  for i := 0 to FWindowSize - 1 do
    FIn[i] := ASamples[i] * FWindow[i];
  fftwf_execute(FPlan);
  oc := PFftwfComplex(FOut);

  { 2) power spectrum |X|^2, cube root; build the full symmetric array (length N) }
  for k := 0 to FHalf do
  begin
    re := oc[k].Re;
    im := oc[k].Im;
    FPc[k] := CubeRoot(re * re + im * im);
  end;
  for k := FHalf + 1 to FWindowSize - 1 do
    FPc[k] := FPc[FWindowSize - k];

  { 3) second real FFT of the (real, symmetric) cube-rooted power; the real part
       is the enhanced-autocorrelation accumulator (one window -> direct, not +=) }
  for i := 0 to FWindowSize - 1 do
    FIn[i] := FPc[i];
  fftwf_execute(FPlan);
  oc := PFftwfComplex(FOut);
  for i := 0 to FHalf - 1 do
    FProc[i] := oc[i].Re;

  { 4) peak pruning (Tolonen & Karjalainen, 2000): clip>=0, subtract a
       time-doubled (linearly interpolated) copy, clip>=0. FTmp is the clipped
       copy, filled in-order so the references at i/2 and i/2+1 are already set. }
  for i := 0 to FHalf - 1 do
  begin
    if FProc[i] < 0.0 then FProc[i] := 0.0;
    FTmp[i] := FProc[i];
    if (i and 1) = 0 then
      FProc[i] := FProc[i] - FTmp[i div 2]
    else
      FProc[i] := FProc[i] - ((FTmp[i div 2] + FTmp[(i div 2) + 1]) / 2.0);
    if FProc[i] < 0.0 then FProc[i] := 0.0;
  end;

  { 5) reverse + scale by windowSize/4 (AU3) }
  scale := FWindowSize div 4;
  if scale = 0 then scale := 1;
  for i := 0 to FHalf - 1 do
    AOut[FHalf - 1 - i] := FProc[i] / scale;
end;

end.
