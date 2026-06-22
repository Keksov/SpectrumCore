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
    awfKaiser
  );

  TAnalysisDataMode = (
    admMagnitude,
    admReassignment,
    admPhase,
    admUnwrappedPhase
  );

  TAnalysisFrequencyScale = (
    afsLinear,
    afsLog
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
procedure ApplyConfiguredFrequencyBounds(const AConfig: TSpectrumAnalysisConfig;
  ASampleRate: LongWord; ASpectrumSize, AWindowSize: Integer;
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

procedure BuildAnalysisWindowLut(AWindowFunc: TAnalysisWindowFunc;
  AWindowSize: Integer; var AWindow: array of Single);
var
  Index: Integer;
  Theta: Double;
begin
  if Length(AWindow) <> AWindowSize then
    raise Exception.Create('analysis window buffer length mismatch');

  for Index := 0 to AWindowSize - 1 do
  begin
    Theta := 2.0 * Pi * Index / AWindowSize;
    case AWindowFunc of
      awfHann:
        AWindow[Index] := 0.5 - 0.5 * Cos(Theta);
      awfHamming:
        AWindow[Index] := 0.54 - 0.46 * Cos(Theta);
      awfBlackman:
        AWindow[Index] := 0.42 - 0.5 * Cos(Theta) + 0.08 * Cos(2.0 * Theta);
    else
      raise Exception.CreateFmt(
        'analysis win_func LUT not implemented yet (added in S2.2): %s',
        [AnalysisWindowFuncName(AWindowFunc)]);
    end;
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
  ASampleRate: LongWord; ASpectrumSize, AWindowSize: Integer;
  var ABinStart, ABinCount: Integer);
var
  HzPerBin: Double;
  StartHz: Double;
  StopHz: Double;
  BinEnd: Integer;
begin
  StartHz := EffectiveStartFrequencyHz(AConfig);
  StopHz := EffectiveStopFrequencyHz(AConfig, ASampleRate);
  HzPerBin := ASampleRate / AWindowSize;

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