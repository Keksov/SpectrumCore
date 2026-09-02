unit SpectrumCoreAnalysisConfig;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math;

type
  TAnalysisWindowFunc = (
    { Implemented LUTs (S2.2 fills in the rest). Existing values kept first so
      ordinals are stable. Names mirror the ffmpeg showspectrum win_func tokens. }
    awfHann,
    awfHamming,
    awfBlackman,
    awfRect,
    awfBartlett,
    awfWelch,
    awfFlattop,
    awfBHarris,
    awfBNuttall,
    awfBHann,
    awfSine,
    awfNuttall,
    awfLanczos,
    awfGauss,
    awfTukey,
    awfDolph,
    awfCauchy,
    awfParzen,
    awfPoisson,
    awfBohman,
    awfKaiser,
    { Audacity Gaussian(a) windows (ported from AU3 FFT.cpp) -- parity B4.2 }
    awfGaussian25,
    awfGaussian35,
    awfGaussian45
  );

  TAnalysisDataMode = (
    admMagnitude,
    admReassignment,
    admPhase,
    admUnwrappedPhase,
    admPitchEAC
  );

  TAnalysisFrequencyScale = (
    afsLinear,
    afsLog,
    afsMel,
    afsBark,
    afsErb,
    afsPeriod
  );

  { Intensity (magnitude) scale family, mirrors ffmpeg showspectrum `scale`.
    Consumed by the projection in S2.1; `aisLog` reproduces the existing
    dB + drange behaviour. }
  TAnalysisIntensityScale = (
    aisLinear,
    aisSqrt,
    aisCbrt,
    aisLog,
    ais4thRoot,
    ais5thRoot
  );

  { Multichannel emission mode, mirrors ffmpeg showspectrum `mode`. Wired in S2.6. }
  TAnalysisChannelMode = (
    acmCombined,
    acmSeparate
  );

  TSpectrumAnalysisConfig = record
    AnalysisId: string;
    InputPath: string;
    WindowSize: Integer;
    HopSize: Integer;
    Overlap: Double;
    ZeroPaddingFactor: Integer;   { FFT length = WindowSize * factor (Audacity zero-padding); 1 = none }
    ChannelIdx: Integer;
    WindowFunc: TAnalysisWindowFunc;
    DataMode: TAnalysisDataMode;
    FrequencyScale: TAnalysisFrequencyScale;
    IntensityScale: TAnalysisIntensityScale;
    ChannelMode: TAnalysisChannelMode;
    StartFrequencyHz: Double;
    StopFrequencyHz: Double;
    Gain: Double;
    FrequencyGain: Double;
    Saturation: Double;
    DynamicRangeDb: Double;
    LimitDb: Double;
  end;

function DefaultSpectrumAnalysisConfig: TSpectrumAnalysisConfig;
procedure NormalizeSpectrumAnalysisConfig(var AConfig: TSpectrumAnalysisConfig);

function AnalysisWindowFuncName(AValue: TAnalysisWindowFunc): string;
function AnalysisDataModeName(AValue: TAnalysisDataMode): string;
function AnalysisFrequencyScaleName(AValue: TAnalysisFrequencyScale): string;
function AnalysisIntensityScaleName(AValue: TAnalysisIntensityScale): string;
function AnalysisChannelModeName(AValue: TAnalysisChannelMode): string;

function ParseAnalysisWindowFunc(const AValue: string): TAnalysisWindowFunc;
function ParseAnalysisDataMode(const AValue: string): TAnalysisDataMode;
function ParseAnalysisFrequencyScale(const AValue: string): TAnalysisFrequencyScale;
function ParseAnalysisIntensityScale(const AValue: string): TAnalysisIntensityScale;
function ParseAnalysisChannelMode(const AValue: string): TAnalysisChannelMode;

procedure BuildAnalysisWindowLut(AWindowFunc: TAnalysisWindowFunc;
  AWindowSize: Integer; var AWindow: array of Single);
{ AFftLength is the FFT length (window * zeroPaddingFactor) — bin spacing is
  sampleRate/fftLength. Passing the window size here shifts the view by the
  zero-padding factor (F-0052). }
procedure ApplyConfiguredFrequencyBounds(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; ASpectrumSize, AFftLength: Integer;
  var ABinStart, ABinCount: Integer);
function ProjectedFrequencyHz(const AConfig: TSpectrumAnalysisConfig;
  ARangeStartHz, ARangeStopHz: Double; ADisplayIndex, ADisplayCount: Integer): Double;

function EffectiveStartFrequencyHz(const AConfig: TSpectrumAnalysisConfig): Double;
function EffectiveStopFrequencyHz(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord): Double;
function FrequencyGainDbOffset(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz: Single): Single;
function RawMagnitudeToDb(AMagnitude: Single; AFloorDb: Single): Single;
function MagnitudeToConfiguredDb(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
function MagnitudeToConfiguredNormalized(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
function MagnitudeToConfiguredScaled(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
function MagnitudeToConfiguredDisplayDb(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz, AMagnitude: Single): Single;
function MagnitudeToConfiguredDisplayNormalized(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz, AMagnitude: Single): Single;

implementation

uses
  SpectrumCoreNumberScale;

const
  DEFAULT_WINDOW_SIZE = 2048;
  DEFAULT_OVERLAP = 0.75;
  DEFAULT_GAIN = 1.0;
  DEFAULT_SATURATION = 1.0;
  DEFAULT_DYNAMIC_RANGE_DB = 120.0;
  DEFAULT_LIMIT_DB = 0.0;
  SATURATION_MIN = -10.0;
  SATURATION_MAX = 10.0;

function DefaultSpectrumAnalysisConfig: TSpectrumAnalysisConfig;
begin
  Result.AnalysisId := '';
  Result.InputPath := '';
  Result.WindowSize := DEFAULT_WINDOW_SIZE;
  Result.HopSize := 0;
  Result.Overlap := DEFAULT_OVERLAP;
  Result.ZeroPaddingFactor := 1;
  Result.ChannelIdx := 0;
  Result.WindowFunc := awfHann;
  Result.DataMode := admMagnitude;
  Result.FrequencyScale := afsLinear;
  Result.IntensityScale := aisLog;
  Result.ChannelMode := acmCombined;
  Result.StartFrequencyHz := 0.0;
  Result.StopFrequencyHz := 0.0;
  Result.Gain := DEFAULT_GAIN;
  Result.FrequencyGain := 0.0;
  Result.Saturation := DEFAULT_SATURATION;
  Result.DynamicRangeDb := DEFAULT_DYNAMIC_RANGE_DB;
  Result.LimitDb := DEFAULT_LIMIT_DB;
end;

function AnalysisWindowFuncName(AValue: TAnalysisWindowFunc): string;
begin
  case AValue of
    awfHann:     Result := 'hann';
    awfHamming:  Result := 'hamming';
    awfBlackman: Result := 'blackman';
    awfRect:     Result := 'rect';
    awfBartlett: Result := 'bartlett';
    awfWelch:    Result := 'welch';
    awfFlattop:  Result := 'flattop';
    awfBHarris:  Result := 'bharris';
    awfBNuttall: Result := 'bnuttall';
    awfBHann:    Result := 'bhann';
    awfSine:     Result := 'sine';
    awfNuttall:  Result := 'nuttall';
    awfLanczos:  Result := 'lanczos';
    awfGauss:    Result := 'gauss';
    awfTukey:    Result := 'tukey';
    awfDolph:    Result := 'dolph';
    awfCauchy:   Result := 'cauchy';
    awfParzen:   Result := 'parzen';
    awfPoisson:  Result := 'poisson';
    awfBohman:   Result := 'bohman';
    awfKaiser:   Result := 'kaiser';
    awfGaussian25: Result := 'gauss25';
    awfGaussian35: Result := 'gauss35';
    awfGaussian45: Result := 'gauss45';
  else
    Result := 'hann';
  end;
end;

function AnalysisDataModeName(AValue: TAnalysisDataMode): string;
begin
  case AValue of
    admMagnitude:
      Result := 'magnitude';
    admReassignment:
      Result := 'reassign';
    admPhase:
      Result := 'phase';
    admUnwrappedPhase:
      Result := 'uphase';
    admPitchEAC:
      Result := 'pitch';
  else
    Result := 'magnitude';
  end;
end;

function AnalysisFrequencyScaleName(AValue: TAnalysisFrequencyScale): string;
begin
  case AValue of
    afsLinear:
      Result := 'lin';
    afsLog:
      Result := 'log';
    afsMel:
      Result := 'mel';
    afsBark:
      Result := 'bark';
    afsErb:
      Result := 'erb';
    afsPeriod:
      Result := 'period';
  else
    Result := 'lin';
  end;
end;

function ParseAnalysisWindowFunc(const AValue: string): TAnalysisWindowFunc;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = '') or (LowerValue = 'hann') or (LowerValue = 'hanning') then
    Exit(awfHann);
  if LowerValue = 'hamming' then Exit(awfHamming);
  if LowerValue = 'blackman' then Exit(awfBlackman);
  if LowerValue = 'rect' then Exit(awfRect);
  if LowerValue = 'bartlett' then Exit(awfBartlett);
  if LowerValue = 'welch' then Exit(awfWelch);
  if LowerValue = 'flattop' then Exit(awfFlattop);
  if LowerValue = 'bharris' then Exit(awfBHarris);
  if LowerValue = 'bnuttall' then Exit(awfBNuttall);
  if LowerValue = 'bhann' then Exit(awfBHann);
  if LowerValue = 'sine' then Exit(awfSine);
  if LowerValue = 'nuttall' then Exit(awfNuttall);
  if LowerValue = 'lanczos' then Exit(awfLanczos);
  if LowerValue = 'gauss' then Exit(awfGauss);
  if LowerValue = 'tukey' then Exit(awfTukey);
  if LowerValue = 'dolph' then Exit(awfDolph);
  if LowerValue = 'cauchy' then Exit(awfCauchy);
  if LowerValue = 'parzen' then Exit(awfParzen);
  if LowerValue = 'poisson' then Exit(awfPoisson);
  if LowerValue = 'bohman' then Exit(awfBohman);
  if LowerValue = 'kaiser' then Exit(awfKaiser);
  if (LowerValue = 'gauss25') or (LowerValue = 'gaussian25') then Exit(awfGaussian25);
  if (LowerValue = 'gauss35') or (LowerValue = 'gaussian35') then Exit(awfGaussian35);
  if (LowerValue = 'gauss45') or (LowerValue = 'gaussian45') then Exit(awfGaussian45);
  raise Exception.CreateFmt('unsupported win_func: %s', [AValue]);
end;

function ParseAnalysisDataMode(const AValue: string): TAnalysisDataMode;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = '') or (LowerValue = 'magnitude') then
    Exit(admMagnitude);
  if (LowerValue = 'reassign') or (LowerValue = 'reassignment') then
    Exit(admReassignment);
  if LowerValue = 'phase' then
    Exit(admPhase);
  if (LowerValue = 'uphase') or (LowerValue = 'unwrapped-phase') then
    Exit(admUnwrappedPhase);
  if (LowerValue = 'pitch') or (LowerValue = 'eac') or (LowerValue = 'pitcheac') then
    Exit(admPitchEAC);
  raise Exception.CreateFmt('unsupported data mode: %s', [AValue]);
end;

function ParseAnalysisFrequencyScale(const AValue: string): TAnalysisFrequencyScale;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = '') or (LowerValue = 'lin') or (LowerValue = 'linear') then
    Exit(afsLinear);
  if LowerValue = 'log' then
    Exit(afsLog);
  if LowerValue = 'mel' then
    Exit(afsMel);
  if LowerValue = 'bark' then
    Exit(afsBark);
  if LowerValue = 'erb' then
    Exit(afsErb);
  if (LowerValue = 'period') or (LowerValue = 'periodic') then
    Exit(afsPeriod);
  raise Exception.CreateFmt('unsupported fscale: %s', [AValue]);
end;

function AnalysisIntensityScaleName(AValue: TAnalysisIntensityScale): string;
begin
  case AValue of
    aisLinear:  Result := 'lin';
    aisSqrt:    Result := 'sqrt';
    aisCbrt:    Result := 'cbrt';
    aisLog:     Result := 'log';
    ais4thRoot: Result := '4thrt';
    ais5thRoot: Result := '5thrt';
  else
    Result := 'log';
  end;
end;

function AnalysisChannelModeName(AValue: TAnalysisChannelMode): string;
begin
  case AValue of
    acmCombined: Result := 'combined';
    acmSeparate: Result := 'separate';
  else
    Result := 'combined';
  end;
end;

function ParseAnalysisIntensityScale(const AValue: string): TAnalysisIntensityScale;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = '') or (LowerValue = 'log') then
    Exit(aisLog);
  if (LowerValue = 'lin') or (LowerValue = 'linear') then Exit(aisLinear);
  if LowerValue = 'sqrt' then Exit(aisSqrt);
  if LowerValue = 'cbrt' then Exit(aisCbrt);
  if LowerValue = '4thrt' then Exit(ais4thRoot);
  if LowerValue = '5thrt' then Exit(ais5thRoot);
  raise Exception.CreateFmt('unsupported scale: %s', [AValue]);
end;

function ParseAnalysisChannelMode(const AValue: string): TAnalysisChannelMode;
var
  LowerValue: string;
begin
  LowerValue := LowerCase(Trim(AValue));
  if (LowerValue = '') or (LowerValue = 'combined') then
    Exit(acmCombined);
  if LowerValue = 'separate' then
    Exit(acmSeparate);
  raise Exception.CreateFmt('unsupported mode: %s', [AValue]);
end;

procedure NormalizeSpectrumAnalysisConfig(var AConfig: TSpectrumAnalysisConfig);
begin
  if AConfig.WindowSize <= 0 then
    AConfig.WindowSize := DEFAULT_WINDOW_SIZE;
  if (AConfig.WindowSize < 4) or
     ((AConfig.WindowSize and (AConfig.WindowSize - 1)) <> 0) then
    raise Exception.Create('analysis window size must be a power of 2 and >= 4');

  if AConfig.Overlap >= 1.0 then
    raise Exception.Create('analysis overlap must be < 1.0');
  if AConfig.Overlap < 0.0 then
    AConfig.Overlap := DEFAULT_OVERLAP;

  if AConfig.HopSize <= 0 then
    AConfig.HopSize := Max(1, Round(AConfig.WindowSize * (1.0 - AConfig.Overlap)));
  if AConfig.HopSize > AConfig.WindowSize then
    raise Exception.Create('analysis hop size must be <= window size');

  AConfig.Overlap := 1.0 - (AConfig.HopSize / AConfig.WindowSize);
  if AConfig.StartFrequencyHz < 0.0 then
    AConfig.StartFrequencyHz := 0.0;
  if AConfig.StopFrequencyHz < 0.0 then
    AConfig.StopFrequencyHz := 0.0;
  if (AConfig.StopFrequencyHz > 0.0) and
     (AConfig.StopFrequencyHz < AConfig.StartFrequencyHz) then
    AConfig.StopFrequencyHz := AConfig.StartFrequencyHz;
  if AConfig.DynamicRangeDb <= 0.0 then
    raise Exception.Create('analysis drange must be > 0');
  if AConfig.Gain < 0.0 then
    raise Exception.Create('analysis gain must be >= 0');
  if AConfig.Saturation < SATURATION_MIN then
    AConfig.Saturation := SATURATION_MIN;
  if AConfig.Saturation > SATURATION_MAX then
    AConfig.Saturation := SATURATION_MAX;
end;

function WindowBesselI0(AX: Double): Double;
{ Modified Bessel function of the first kind, order 0 (series). Used by Kaiser. }
var
  Sum, Term, Y: Double;
  K: Integer;
begin
  Y := (AX * AX) / 4.0;
  Term := 1.0;
  Sum := 1.0;
  K := 1;
  while K <= 200 do
  begin
    Term := Term * (Y / (K * K));
    Sum := Sum + Term;
    if Term < (1e-16 * Sum) then
      Break;
    Inc(K);
  end;
  Result := Sum;
end;

function WindowSinc(AX: Double): Double;
begin
  if AX = 0.0 then
    Result := 1.0
  else
    Result := Sin(Pi * AX) / (Pi * AX);
end;

procedure BuildAnalysisWindowLut(AWindowFunc: TAnalysisWindowFunc;
  AWindowSize: Integer; var AWindow: array of Single);
{ Window LUTs. hann/hamming/blackman keep the project's periodic (n/N) convention
  (R5A-validated, golden-locked). The S2.2 windows are ported verbatim from ffmpeg
  libavfilter/window_func.h generate_window_func() (symmetric n/(N-1) convention,
  ffmpeg coefficients). }
var
  Index, N, NM1, J: Integer;
  Theta, M, X, AbsX, V, KScale, KX, B, C, T, SumV, Norm: Double;
begin
  if Length(AWindow) <> AWindowSize then
    raise Exception.Create('analysis window buffer length mismatch');

  N := AWindowSize;
  NM1 := N - 1;

  case AWindowFunc of
    awfHann, awfHamming, awfBlackman:
      for Index := 0 to N - 1 do
      begin
        Theta := 2.0 * Pi * Index / N;
        case AWindowFunc of
          awfHann:     AWindow[Index] := 0.5 - 0.5 * Cos(Theta);
          awfHamming:  AWindow[Index] := 0.54 - 0.46 * Cos(Theta);
          awfBlackman: AWindow[Index] := 0.42 - 0.5 * Cos(Theta) + 0.08 * Cos(2.0 * Theta);
        end;
      end;

    awfRect:
      for Index := 0 to N - 1 do
        AWindow[Index] := 1.0;

    awfBartlett:
      for Index := 0 to N - 1 do
        AWindow[Index] := 1.0 - Abs((Index - NM1 / 2.0) / (NM1 / 2.0));

    awfWelch:
      for Index := 0 to N - 1 do
        AWindow[Index] := 1.0 - Sqr((Index - NM1 / 2.0) / (NM1 / 2.0));

    awfFlattop:
      for Index := 0 to N - 1 do
        AWindow[Index] := 1.0
          - 1.985844164102 * Cos( 2.0 * Pi * Index / NM1)
          + 1.791176438506 * Cos( 4.0 * Pi * Index / NM1)
          - 1.282075284005 * Cos( 6.0 * Pi * Index / NM1)
          + 0.667777530266 * Cos( 8.0 * Pi * Index / NM1)
          - 0.240160796576 * Cos(10.0 * Pi * Index / NM1)
          + 0.056656381764 * Cos(12.0 * Pi * Index / NM1)
          - 0.008134974479 * Cos(14.0 * Pi * Index / NM1)
          + 0.000624544650 * Cos(16.0 * Pi * Index / NM1)
          - 0.000019808998 * Cos(18.0 * Pi * Index / NM1)
          + 0.000000132974 * Cos(20.0 * Pi * Index / NM1);

    awfBHarris:
      for Index := 0 to N - 1 do
        AWindow[Index] := 0.35875 - 0.48829 * Cos(2.0 * Pi * Index / NM1)
          + 0.14128 * Cos(4.0 * Pi * Index / NM1) - 0.01168 * Cos(6.0 * Pi * Index / NM1);

    awfBNuttall:
      for Index := 0 to N - 1 do
        AWindow[Index] := 0.3635819 - 0.4891775 * Cos(2.0 * Pi * Index / NM1)
          + 0.1365995 * Cos(4.0 * Pi * Index / NM1) - 0.0106411 * Cos(6.0 * Pi * Index / NM1);

    awfBHann:
      for Index := 0 to N - 1 do
        AWindow[Index] := 0.62 - 0.48 * Abs(Index / NM1 - 0.5)
          - 0.38 * Cos(2.0 * Pi * Index / NM1);

    awfSine:
      for Index := 0 to N - 1 do
        AWindow[Index] := Sin(Pi * Index / NM1);

    awfNuttall:
      for Index := 0 to N - 1 do
        AWindow[Index] := 0.355768 - 0.487396 * Cos(2.0 * Pi * Index / NM1)
          + 0.144232 * Cos(4.0 * Pi * Index / NM1) - 0.012604 * Cos(6.0 * Pi * Index / NM1);

    awfLanczos:
      for Index := 0 to N - 1 do
        AWindow[Index] := WindowSinc((2.0 * Index) / NM1 - 1.0);

    awfGauss:
      for Index := 0 to N - 1 do
        AWindow[Index] := Exp(-0.5 * Sqr((Index - (NM1 div 2)) / (0.4 * NM1 / 2.0)));

    { Audacity Gaussian(a): w[i] = exp(-2a^2 * (0.25 + (i/N)^2 - i/N)); center = 1.
      Ported verbatim from AU3 FFT.cpp (cli/spec/au3-reference/FFT.cpp). }
    awfGaussian25:
      for Index := 0 to N - 1 do
      begin
        M := Index / N;
        AWindow[Index] := Exp((-2.0 * 2.5 * 2.5) * (0.25 + (M * M) - M));
      end;

    awfGaussian35:
      for Index := 0 to N - 1 do
      begin
        M := Index / N;
        AWindow[Index] := Exp((-2.0 * 3.5 * 3.5) * (0.25 + (M * M) - M));
      end;

    awfGaussian45:
      for Index := 0 to N - 1 do
      begin
        M := Index / N;
        AWindow[Index] := Exp((-2.0 * 4.5 * 4.5) * (0.25 + (M * M) - M));
      end;

    awfTukey:
      begin
        M := NM1 / 2.0;
        for Index := 0 to N - 1 do
        begin
          if Abs(Index - M) >= 0.3 * M then
            AWindow[Index] := 0.5 * (1.0 + Cos((Pi * (Abs(Index - M) - 0.3 * M)) / (0.7 * M)))
          else
            AWindow[Index] := 1.0;
        end;
      end;

    awfDolph:
      begin
        B := Cosh(7.6009022095419887 / NM1);
        C := 1.0 - 1.0 / (B * B);
        Norm := 0.0;
        Index := NM1 div 2;
        while Index >= 0 do
        begin
          if Index = 0 then SumV := 1.0 else SumV := 0.0;
          B := 1.0; T := 1.0; J := 1;
          while (J <= Index) and (SumV <> T) do
          begin
            T := SumV;
            B := B * (C * (N - Index - J) * (1.0 / J));
            SumV := SumV + B;
            B := B * ((Index - J) * (1.0 / J));
            Inc(J);
          end;
          SumV := SumV / (N - 1 - Index);
          if Norm = 0.0 then Norm := SumV;
          SumV := SumV / Norm;
          AWindow[Index] := SumV;
          AWindow[N - 1 - Index] := SumV;
          Dec(Index);
        end;
      end;

    awfCauchy:
      for Index := 0 to N - 1 do
      begin
        X := 2.0 * ((Index / NM1) - 0.5);
        if (X <= -0.5) or (X >= 0.5) then
          AWindow[Index] := 0.0
        else
        begin
          V := Abs(1.0 / (1.0 + 64.0 * X * X));
          if V > 1.0 then V := 1.0;
          AWindow[Index] := V;
        end;
      end;

    awfParzen:
      for Index := 0 to N - 1 do
      begin
        X := 2.0 * ((Index / NM1) - 0.5);
        if (X > 0.25) and (X <= 0.5) then
          AWindow[Index] := -2.0 * IntPower(-1.0 + 2.0 * X, 3)
        else if (X >= -0.5) and (X < -0.25) then
          AWindow[Index] := 2.0 * IntPower(1.0 + 2.0 * X, 3)
        else if (X >= -0.25) and (X < 0.0) then
          AWindow[Index] := 1.0 - 24.0 * X * X - 48.0 * X * X * X
        else if (X >= 0.0) and (X <= 0.25) then
          AWindow[Index] := 1.0 - 24.0 * X * X + 48.0 * X * X * X
        else
          AWindow[Index] := 0.0;
      end;

    awfPoisson:
      for Index := 0 to N - 1 do
      begin
        X := 2.0 * ((Index / NM1) - 0.5);
        if (X >= 0.0) and (X <= 0.5) then
          AWindow[Index] := Exp(-6.0 * X)
        else if (X < 0.0) and (X >= -0.5) then
          AWindow[Index] := Exp(6.0 * X)
        else
          AWindow[Index] := 0.0;
      end;

    awfBohman:
      for Index := 0 to N - 1 do
      begin
        X := 2.0 * (Index / NM1) - 1.0;
        AbsX := Abs(X);
        AWindow[Index] := (1.0 - AbsX) * Cos(Pi * AbsX) + (1.0 / Pi) * Sin(Pi * AbsX);
      end;

    awfKaiser:
      begin
        KScale := 1.0 / WindowBesselI0(12.0);
        KX := 2.0 / NM1;
        for Index := 0 to N - 1 do
          AWindow[Index] := WindowBesselI0(12.0 * Sqrt(1.0 - Sqr(Index * KX - 1.0))) * KScale;
      end;

  else
    raise Exception.CreateFmt('analysis win_func LUT not implemented: %s',
      [AnalysisWindowFuncName(AWindowFunc)]);
  end;
end;

function EffectiveStartFrequencyHz(const AConfig: TSpectrumAnalysisConfig): Double;
begin
  if AConfig.StartFrequencyHz > 0.0 then
    Result := AConfig.StartFrequencyHz
  else
    Result := 0.0;
end;

function EffectiveStopFrequencyHz(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord): Double;
var
  Nyquist: Double;
begin
  Nyquist := ASampleRate / 2.0;
  if AConfig.StopFrequencyHz > 0.0 then
    Result := Min(AConfig.StopFrequencyHz, Nyquist)
  else
    Result := Nyquist;
end;

procedure ApplyConfiguredFrequencyBounds(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; ASpectrumSize, AFftLength: Integer;
  var ABinStart, ABinCount: Integer);
var
  HzPerBin: Double;
  StartHz: Double;
  StopHz: Double;
  BinEnd: Integer;
begin
  StartHz := EffectiveStartFrequencyHz(AConfig);
  StopHz := EffectiveStopFrequencyHz(AConfig, ASampleRate);
  HzPerBin := ASampleRate / AFftLength;

  ABinStart := EnsureRange(Floor(StartHz / HzPerBin), 0, ASpectrumSize - 1);
  BinEnd := EnsureRange(Ceil(StopHz / HzPerBin), ABinStart, ASpectrumSize - 1);
  ABinCount := (BinEnd - ABinStart) + 1;
end;

function ProjectedFrequencyHz(const AConfig: TSpectrumAnalysisConfig;
  ARangeStartHz, ARangeStopHz: Double; ADisplayIndex, ADisplayCount: Integer): Double;
var
  T: Double;
  SafeStartHz: Double;
  SafeStopHz: Double;
  NS: TNumberScale;

  function Mapped(AKind: TNumberScaleKind): Double;
  begin
    { Audacity-parity scales (mel/bark/erb/period), ported from AU3 NumberScale.
      A 1 Hz floor keeps period/log well-defined; harmless for a display map. }
    SafeStartHz := Max(ARangeStartHz, 1.0);
    SafeStopHz := Max(ARangeStopHz, SafeStartHz);
    NS := MakeNumberScale(AKind, SafeStartHz, SafeStopHz);
    Result := NumberScalePositionToValue(NS, T);
  end;

begin
  if ADisplayCount <= 1 then
    Exit(ARangeStartHz);

  T := ADisplayIndex / (ADisplayCount - 1);
  case AConfig.FrequencyScale of
    afsLinear:
      Result := ARangeStartHz + ((ARangeStopHz - ARangeStartHz) * T);
    afsLog:
      begin
        SafeStartHz := Max(ARangeStartHz, 1.0);
        SafeStopHz := Max(ARangeStopHz, SafeStartHz);
        Result := Exp(Ln(SafeStartHz) + (Ln(SafeStopHz) - Ln(SafeStartHz)) * T);
      end;
    afsMel:    Result := Mapped(nskMel);
    afsBark:   Result := Mapped(nskBark);
    afsErb:    Result := Mapped(nskErb);
    afsPeriod: Result := Mapped(nskPeriod);
  else
    Result := ARangeStartHz;
  end;
end;

function RawMagnitudeToDb(AMagnitude: Single; AFloorDb: Single): Single;
const
  LOG20 = 8.68588963806503655302;
begin
  if AMagnitude < 1e-12 then
    Exit(AFloorDb);
  Result := LOG20 * Ln(AMagnitude);
  if Result < AFloorDb then
    Result := AFloorDb;
end;

function FrequencyGainDbOffset(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz: Single): Single;
var
  HzPerBin: Double;
  SafeFrequencyHz: Double;
begin
  if (AConfig.FrequencyGain = 0.0) or (ASampleRate = 0) or (AWindowSize <= 0) then
    Exit(0.0);

  HzPerBin := ASampleRate / AWindowSize;
  SafeFrequencyHz := Max(AFrequencyHz, HzPerBin);
  Result := AConfig.FrequencyGain * Log10(SafeFrequencyHz / 1000.0);
end;

function MagnitudeToConfiguredDb(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
var
  LowerDb: Single;
begin
  LowerDb := AConfig.LimitDb - AConfig.DynamicRangeDb;
  Result := RawMagnitudeToDb(AMagnitude * AConfig.Gain, LowerDb);
  if Result > AConfig.LimitDb then
    Result := AConfig.LimitDb;
end;

function MagnitudeToConfiguredDisplayDb(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz, AMagnitude: Single): Single;
var
  LowerDb: Single;
begin
  LowerDb := AConfig.LimitDb - AConfig.DynamicRangeDb;
  Result := RawMagnitudeToDb(AMagnitude * AConfig.Gain, LowerDb);
  Result := Result + FrequencyGainDbOffset(AConfig, ASampleRate, AWindowSize,
    AFrequencyHz);
  if Result < LowerDb then
    Result := LowerDb;
  if Result > AConfig.LimitDb then
    Result := AConfig.LimitDb;
end;

function MagnitudeToConfiguredNormalized(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
var
  LowerDb: Single;
begin
  LowerDb := AConfig.LimitDb - AConfig.DynamicRangeDb;
  Result := (MagnitudeToConfiguredDb(AConfig, AMagnitude) - LowerDb) /
    AConfig.DynamicRangeDb;
  if Result < 0.0 then
    Result := 0.0;
  if Result > 1.0 then
    Result := 1.0;
end;

function MagnitudeToConfiguredScaled(const AConfig: TSpectrumAnalysisConfig;
  AMagnitude: Single): Single;
{ Intensity scale family, ported from ffmpeg avf_showspectrum.c get_iscale():
    a := mag * gain; dmin/dmax = linear bounds of [limit-drange, limit] dBFS.
    log  -> (drange - limit + 20*log10(a)) / drange  (identical to MagnitudeToConfiguredNormalized).
    else -> a := clip(a, dmin, dmax) normalized to [0,1] then the root.
  Operates on the project's validated linear magnitude convention; absolute non-log
  values differ from ffmpeg by the window coherent gain, but ordering is preserved
  and the log/dB path matches the R5A-validated calibration. }
var
  DMin, DMax, A, ANorm: Double;
begin
  if AConfig.IntensityScale = aisLog then
    Exit(MagnitudeToConfiguredNormalized(AConfig, AMagnitude));

  DMax := Power(10.0, AConfig.LimitDb / 20.0);
  DMin := Power(10.0, (AConfig.LimitDb - AConfig.DynamicRangeDb) / 20.0);
  A := AMagnitude * AConfig.Gain;
  if A < DMin then A := DMin;
  if A > DMax then A := DMax;
  if DMax > DMin then
    ANorm := (A - DMin) / (DMax - DMin)
  else
    ANorm := 0.0;

  case AConfig.IntensityScale of
    aisSqrt:    ANorm := Sqrt(ANorm);
    aisCbrt:    ANorm := Power(ANorm, 1.0 / 3.0);
    ais4thRoot: ANorm := Sqrt(Sqrt(ANorm));
    ais5thRoot: ANorm := Power(ANorm, 0.2);
    { aisLinear: ANorm unchanged }
  end;

  if ANorm < 0.0 then ANorm := 0.0;
  if ANorm > 1.0 then ANorm := 1.0;
  Result := ANorm;
end;

function MagnitudeToConfiguredDisplayNormalized(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; AWindowSize: Integer; AFrequencyHz, AMagnitude: Single): Single;
var
  LowerDb: Single;
begin
  LowerDb := AConfig.LimitDb - AConfig.DynamicRangeDb;
  Result := (MagnitudeToConfiguredDisplayDb(AConfig, ASampleRate, AWindowSize,
    AFrequencyHz, AMagnitude) - LowerDb) / AConfig.DynamicRangeDb;
  if Result < 0.0 then
    Result := 0.0;
  if Result > 1.0 then
    Result := 1.0;
end;

end.