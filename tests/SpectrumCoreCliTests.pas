program SpectrumCoreCliTests;
{
  SpectrumCore CLI numeric unit tests (S0.2 skeleton).

  Trivial-but-real checks against the shared analysis config so the `unit` suite has
  something green to run from day one. Later steps (S1.x/S2.x) extend this with
  closed-form window coherent-gain/ENBW, scale-function identities, fscale mapping, etc.

  Exit code 0 = all pass; 1 = at least one failure. Modeled on
  lib/tests/SpectrumCoreKernelTests.pas.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils,
  Math,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreSha256,
  SpectrumCoreMatrixWriter,
  SpectrumCoreRaster,
  SpectrumCoreOverview,
  SpectrumCoreTileCache,
  SpectrumCoreNumberScale;

var
  Failures: Integer = 0;
  Total:    Integer = 0;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  Inc(Total);
  if ACondition then
    WriteLn('  ok:   ', AMessage)
  else
  begin
    WriteLn('  FAIL: ', AMessage);
    Inc(Failures);
  end;
end;

procedure CheckNear(AExpected, AActual, AEpsilon: Double; const AMessage: string);
begin
  Inc(Total);
  if Abs(AExpected - AActual) <= AEpsilon then
    WriteLn(Format('  ok:   %s', [AMessage]))
  else
  begin
    WriteLn(Format('  FAIL: %s expected=%.8f actual=%.8f delta=%.8f',
      [AMessage, AExpected, AActual, Abs(AExpected - AActual)]));
    Inc(Failures);
  end;
end;

function WinMean(const W: array of Single): Double;
var
  I: Integer;
  S: Double;
begin
  S := 0.0;
  for I := 0 to High(W) do
    S := S + W[I];
  Result := S / Length(W);
end;

function WinEnbw(const W: array of Single): Double;
var
  I: Integer;
  S, S2: Double;
begin
  S := 0.0; S2 := 0.0;
  for I := 0 to High(W) do
  begin
    S := S + W[I];
    S2 := S2 + (W[I] * W[I]);
  end;
  Result := Length(W) * S2 / (S * S);
end;

function WinSymmetric(const W: array of Single): Boolean;
var
  I, M: Integer;
begin
  M := Length(W);
  Result := True;
  for I := 0 to M - 1 do
    if Abs(W[I] - W[M - 1 - I]) > 1e-5 then
    begin
      Result := False;
      Exit;
    end;
end;

var
  Cfg: TSpectrumAnalysisConfig;
  Cfg2: TSpectrumAnalysisConfig;
  LinV, SqrtV, CbrtV: Double;
  Gq25, Gq45: Double;
  Win: array of Single;
  BinStart, BinCount: Integer;
  ShaStr: string;
  MW: array[0..5] of Single;
  MR: PSingle;
  MCount: Int64;
  MPath: string;
  MFreqs, MTimes: array of Double;
  RtIdx: Integer;
  RtOk: Boolean;
  PR, PG, PB: Byte;
  Ov: TOverviewPyramid;
  OvData: array of Single;
  OvTs, OvTc: Integer;
  TileC: TTileCache;
  TileBuf, TileGot: array of Single;
  TReq, TKey, TI: Integer;
  TOk: Boolean;
  TMax: Int64;
  NS: TNumberScale;
begin
  WriteLn('SpectrumCore CLI unit tests');

  Cfg := DefaultSpectrumAnalysisConfig;

  { config defaults reproduce documented baseline behaviour }
  Check(Cfg.WindowSize = 2048, 'default window size == 2048');
  Check(Abs(Cfg.Gain - 1.0) < 1e-9, 'default gain == 1.0');
  Check(Abs(Cfg.DynamicRangeDb - 120.0) < 1e-9, 'default drange == 120 dB');
  Check(Cfg.ZeroPaddingFactor = 1, 'default zero-padding factor == 1');

  { name/parse round-trips }
  Check(AnalysisWindowFuncName(Cfg.WindowFunc) = 'hann', 'default window func name == hann');
  Check(ParseAnalysisWindowFunc('hamming') = awfHamming, 'parse win_func hamming');
  Check(ParseAnalysisWindowFunc('hanning') = awfHann, 'parse win_func hanning alias -> hann');
  Check(AnalysisFrequencyScaleName(ParseAnalysisFrequencyScale('log')) = 'log',
    'fscale log name/parse round-trip');
  Check(AnalysisDataModeName(ParseAnalysisDataMode('uphase')) = 'uphase',
    'data uphase name/parse round-trip');

  { S1.1 additive superset: defaults reproduce prior behaviour }
  Check(AnalysisIntensityScaleName(Cfg.IntensityScale) = 'log',
    'default intensity scale == log (reproduces dB+drange behaviour)');
  Check(Abs(Cfg.Saturation - 1.0) < 1e-9, 'default saturation == 1.0');
  Check(AnalysisChannelModeName(Cfg.ChannelMode) = 'combined',
    'default channel mode == combined');

  { S1.1 additive superset: new parse/name round-trips }
  Check(ParseAnalysisWindowFunc('kaiser') = awfKaiser, 'parse win_func kaiser');
  Check(AnalysisWindowFuncName(awfFlattop) = 'flattop', 'name win_func flattop');
  Check(ParseAnalysisIntensityScale('sqrt') = aisSqrt, 'parse scale sqrt');
  Check(ParseAnalysisIntensityScale('cbrt') = aisCbrt, 'parse scale cbrt');
  Check(ParseAnalysisIntensityScale('4thrt') = ais4thRoot, 'parse scale 4thrt');
  Check(ParseAnalysisIntensityScale('5thrt') = ais5thRoot, 'parse scale 5thrt');
  Check(ParseAnalysisIntensityScale('') = aisLog, 'parse scale empty -> log default');
  Check(ParseAnalysisChannelMode('separate') = acmSeparate, 'parse mode separate');
  Check(ParseAnalysisChannelMode('') = acmCombined, 'parse mode empty -> combined default');

  { closed-form projection identities (the single projection source of truth) }
  CheckNear(0.0, MagnitudeToConfiguredDb(Cfg, 1.0), 1e-5,
    'unit magnitude (gain 1) -> 0 dB at limit');
  CheckNear(1.0, MagnitudeToConfiguredNormalized(Cfg, 1.0), 1e-5,
    'unit magnitude -> normalized 1.0 at ceiling');
  CheckNear(0.0, MagnitudeToConfiguredNormalized(Cfg, 0.0), 1e-5,
    'silence -> normalized 0.0 at floor');

  { S1.3 projection identities (single source of truth) }
  CheckNear(0.5, MagnitudeToConfiguredNormalized(Cfg, 1e-3), 1e-3,
    '-60 dB magnitude -> normalized 0.5 (mid dynamic range)');
  Cfg2 := Cfg;
  Cfg2.Gain := 2.0;
  CheckNear(6.0206,
    MagnitudeToConfiguredDb(Cfg2, 0.1) - MagnitudeToConfiguredDb(Cfg, 0.1),
    1e-2, 'doubling gain adds ~6.02 dB');
  CheckNear(MagnitudeToConfiguredNormalized(Cfg, 0.01),
    MagnitudeToConfiguredDisplayNormalized(Cfg, 44100, 2048, 1000.0, 0.01),
    1e-6, 'display-normalized == normalized when frequencyGain=0');

  { S2.1 intensity scale family (ffmpeg get_iscale parity); lin is the [0,1] base }
  Cfg2 := Cfg; Cfg2.IntensityScale := aisLinear;
  LinV := MagnitudeToConfiguredScaled(Cfg2, 0.25);
  Cfg2.IntensityScale := aisSqrt;
  SqrtV := MagnitudeToConfiguredScaled(Cfg2, 0.25);
  CheckNear(Sqrt(LinV), SqrtV, 1e-6, 'scale sqrt == sqrt(lin)');
  Cfg2.IntensityScale := aisCbrt;
  CbrtV := MagnitudeToConfiguredScaled(Cfg2, 0.25);
  CheckNear(Power(LinV, 1.0 / 3.0), CbrtV, 1e-6, 'scale cbrt == lin^(1/3)');
  Cfg2.IntensityScale := ais4thRoot;
  CheckNear(Sqrt(Sqrt(LinV)), MagnitudeToConfiguredScaled(Cfg2, 0.25), 1e-6,
    'scale 4thrt == lin^(1/4)');
  Cfg2.IntensityScale := ais5thRoot;
  CheckNear(Power(LinV, 0.2), MagnitudeToConfiguredScaled(Cfg2, 0.25), 1e-6,
    'scale 5thrt == lin^(1/5)');
  Cfg2.IntensityScale := aisLog;
  CheckNear(MagnitudeToConfiguredNormalized(Cfg, 0.25),
    MagnitudeToConfiguredScaled(Cfg2, 0.25), 1e-6, 'scale log == normalized dB');
  Check((LinV < SqrtV) and (SqrtV < CbrtV), 'scale ordering lin < sqrt < cbrt (anorm in (0,1))');
  Cfg2.IntensityScale := aisLinear;
  CheckNear(1.0, MagnitudeToConfiguredScaled(Cfg2, 10.0), 1e-6, 'scale lin clamps to 1.0 above ceiling');
  CheckNear(0.0, MagnitudeToConfiguredScaled(Cfg2, 0.0), 1e-6, 'scale lin -> 0 at/below floor');

  { S2.2 window LUTs: coherent gain / ENBW / symmetry. Existing 3 are periodic
    (n/N); the new windows are ffmpeg-exact (symmetric n/(N-1)). }
  SetLength(Win, 2048);
  BuildAnalysisWindowLut(awfRect, 2048, Win);
  CheckNear(1.0, WinMean(Win), 1e-6, 'rect coherent gain 1.0');
  CheckNear(1.0, WinEnbw(Win), 1e-6, 'rect ENBW 1.0');
  BuildAnalysisWindowLut(awfHann, 2048, Win);
  CheckNear(0.5, WinMean(Win), 1e-4, 'hann coherent gain 0.5 (periodic)');
  CheckNear(1.5, WinEnbw(Win), 1e-3, 'hann ENBW 1.5 (periodic)');
  BuildAnalysisWindowLut(awfHamming, 2048, Win);
  CheckNear(0.54, WinMean(Win), 1e-4, 'hamming coherent gain 0.54 (periodic)');
  BuildAnalysisWindowLut(awfBartlett, 2048, Win);
  CheckNear(0.5, WinMean(Win), 2e-3, 'bartlett coherent gain ~0.5');
  Check(WinSymmetric(Win), 'bartlett symmetric');
  BuildAnalysisWindowLut(awfWelch, 2048, Win);
  CheckNear(2.0 / 3.0, WinMean(Win), 5e-3, 'welch coherent gain ~0.667');
  BuildAnalysisWindowLut(awfSine, 2048, Win);
  CheckNear(2.0 / Pi, WinMean(Win), 5e-3, 'sine coherent gain ~0.637');
  Check(WinSymmetric(Win), 'sine symmetric');
  BuildAnalysisWindowLut(awfBHarris, 2048, Win);
  CheckNear(0.35875, WinMean(Win), 3e-3, 'blackman-harris coherent gain ~0.35875');
  Check(WinSymmetric(Win), 'bharris symmetric');
  BuildAnalysisWindowLut(awfNuttall, 2048, Win);
  CheckNear(0.355768, WinMean(Win), 3e-3, 'nuttall coherent gain ~0.3558');
  BuildAnalysisWindowLut(awfFlattop, 2048, Win);
  CheckNear(1.0, WinMean(Win), 1e-2, 'flattop coherent gain ~1.0');
  Check(WinSymmetric(Win), 'flattop symmetric');
  BuildAnalysisWindowLut(awfTukey, 2048, Win);
  Check(WinSymmetric(Win), 'tukey symmetric');
  CheckNear(1.0, Win[1023], 1e-6, 'tukey center 1.0 (flat top)');
  BuildAnalysisWindowLut(awfKaiser, 2048, Win);
  Check(WinSymmetric(Win), 'kaiser symmetric');
  CheckNear(1.0, Win[1023], 2e-3, 'kaiser center ~1.0');
  Check((Win[0] > 0.0) and (Win[0] < 0.05), 'kaiser endpoint small positive');
  BuildAnalysisWindowLut(awfDolph, 2048, Win);
  Check(WinSymmetric(Win), 'dolph symmetric');
  CheckNear(1.0, Win[1023], 1e-2, 'dolph center normalized ~1.0');

  { B4.2 Audacity Gaussian(a) windows (periodic i/N form, centre at N/2 = 1.0; the a
    parameter controls width -- larger a => narrower). Ported from AU3 FFT.cpp. }
  BuildAnalysisWindowLut(awfGaussian25, 2048, Win);
  CheckNear(1.0, Win[1024], 1e-3, 'gauss25 centre ~1.0');
  Check(Win[0] < 0.1, 'gauss25 endpoint small');
  Gq25 := Win[512];
  BuildAnalysisWindowLut(awfGaussian45, 2048, Win);
  CheckNear(1.0, Win[1024], 1e-3, 'gauss45 centre ~1.0');
  Gq45 := Win[512];
  Check(Gq45 < Gq25, 'gauss45 narrower than gauss25 (a controls width)');
  Check(AnalysisWindowFuncName(ParseAnalysisWindowFunc('gauss35')) = 'gauss35', 'win_func gauss35 name/parse round-trip');

  { S2.3 start/stop frequency clamp (closed form) + saturation clamp }
  Cfg2 := DefaultSpectrumAnalysisConfig;
  Cfg2.StartFrequencyHz := 1000.0;
  Cfg2.StopFrequencyHz := 2000.0;
  BinStart := 0; BinCount := 1025;
  ApplyConfiguredFrequencyBounds(Cfg2, 44100, 1025, 2048, BinStart, BinCount);
  Check(BinStart = 46, 'start 1000 Hz -> binStart 46 (44100/2048)');
  Check(BinCount = 48, 'stop 2000 Hz -> binCount 48');
  Cfg2 := DefaultSpectrumAnalysisConfig;
  BinStart := 0; BinCount := 1025;
  ApplyConfiguredFrequencyBounds(Cfg2, 44100, 1025, 2048, BinStart, BinCount);
  Check((BinStart = 0) and (BinCount = 1025), 'default start/stop -> full [0,Nyquist] range');
  Cfg2 := DefaultSpectrumAnalysisConfig;
  Cfg2.Saturation := 50.0;
  NormalizeSpectrumAnalysisConfig(Cfg2);
  CheckNear(10.0, Cfg2.Saturation, 1e-6, 'saturation clamps to +10');
  Cfg2 := DefaultSpectrumAnalysisConfig;
  Cfg2.Saturation := -50.0;
  NormalizeSpectrumAnalysisConfig(Cfg2);
  CheckNear(-10.0, Cfg2.Saturation, 1e-6, 'saturation clamps to -10');

  { S2.5 fscale projection (shared ProjectedFrequencyHz): log = constant ratio,
    lin = constant step; endpoints map to [start, stop]. }
  Cfg2 := DefaultSpectrumAnalysisConfig;
  Cfg2.FrequencyScale := afsLog;
  LinV := ProjectedFrequencyHz(Cfg2, 100.0, 10000.0, 0, 5);
  SqrtV := ProjectedFrequencyHz(Cfg2, 100.0, 10000.0, 1, 5);
  CbrtV := ProjectedFrequencyHz(Cfg2, 100.0, 10000.0, 2, 5);
  CheckNear(SqrtV / LinV, CbrtV / SqrtV, 1e-4, 'fscale log: constant frequency ratio');
  CheckNear(100.0, LinV, 1e-3, 'fscale log: start endpoint 100 Hz');
  CheckNear(10000.0, ProjectedFrequencyHz(Cfg2, 100.0, 10000.0, 4, 5), 1e-2,
    'fscale log: stop endpoint 10000 Hz');
  Cfg2.FrequencyScale := afsLinear;
  LinV := ProjectedFrequencyHz(Cfg2, 0.0, 1000.0, 1, 5);
  SqrtV := ProjectedFrequencyHz(Cfg2, 0.0, 1000.0, 2, 5);
  CbrtV := ProjectedFrequencyHz(Cfg2, 0.0, 1000.0, 3, 5);
  CheckNear(SqrtV - LinV, CbrtV - SqrtV, 1e-6, 'fscale lin: constant frequency step');

  { S3.1 SHA-256 (standard vectors) }
  ShaStr := 'abc';
  Check(Sha256Hex(ShaStr[1], Length(ShaStr)) =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    'sha256 "abc" vector');
  Check(Sha256Hex(ShaStr[1], 0) =
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    'sha256 empty vector');

  { S3.1 binary matrix blob round-trip (write -> read-back == in-memory) }
  MW[0] := 1.0; MW[1] := 2.0; MW[2] := 3.0; MW[3] := 4.5; MW[4] := -5.25; MW[5] := 6.0;
  SetLength(MFreqs, 3); MFreqs[0] := 0.0; MFreqs[1] := 21.5; MFreqs[2] := 43.0;
  SetLength(MTimes, 2); MTimes[0] := 0.0; MTimes[1] := 0.1;
  MPath := IncludeTrailingPathDelimiter(GetTempDir) + 'sc_matrix_roundtrip';
  WriteSpectrumMatrix(MPath, 1, 2, 3, @MW[0], DefaultSpectrumAnalysisConfig, 44100,
    MFreqs, MTimes, 'linear', 'test.wav');
  MR := ReadSpectrumMatrixBlob(MPath + '.bin', MCount);
  Check(MCount = 6, 'matrix blob round-trip float count == 6');
  RtOk := True;
  for RtIdx := 0 to 5 do
    if Abs(MR[RtIdx] - MW[RtIdx]) > 1e-9 then RtOk := False;
  Check(RtOk, 'matrix blob round-trip values match in-memory matrix');
  FreeMem(MR);
  DeleteFile(MPath + '.bin');
  DeleteFile(MPath + '.json');

  { S3.3 palette -> RGB (parity-only raster stage) }
  ValueToRgb(palIntensity, 0.0, PR, PG, PB);
  Check((PR = 0) and (PG = 0) and (PB = 0), 'palette intensity 0.0 -> black');
  ValueToRgb(palIntensity, 1.0, PR, PG, PB);
  Check((PR = 255) and (PG = 255) and (PB = 255), 'palette intensity 1.0 -> white');
  ValueToRgb(palIntensity, 0.5, PR, PG, PB);
  Check((PR >= 126) and (PR <= 129) and (PR = PG) and (PG = PB), 'palette intensity 0.5 -> mid gray');
  ValueToRgb(palRainbow, 0.0, PR, PG, PB);
  Check(PB > PR, 'palette rainbow low -> blue-ish (B>R)');
  ValueToRgb(palRainbow, 1.0, PR, PG, PB);
  Check(PR > PB, 'palette rainbow high -> red-ish (R>B)');
  Check(ParsePaletteKind('rainbow') = palRainbow, 'parse palette rainbow');
  Check(PaletteKindName(palIntensity) = 'intensity', 'palette name intensity');

  { S4.2 overview pyramid: 4 frames x 2 bins -> tiers 4,2,1 by max-pool }
  SetLength(OvData, 8);
  OvData[0] := 1; OvData[1] := 2;   { frame 0 }
  OvData[2] := 3; OvData[3] := 4;   { frame 1 }
  OvData[4] := 5; OvData[5] := 6;   { frame 2 }
  OvData[6] := 7; OvData[7] := 8;   { frame 3 }
  Ov := TOverviewPyramid.Create(@OvData[0], 4, 2);
  try
    Check(Ov.TierCount = 3, 'pyramid tier count 4->2->1');
    Check((Ov.TierFrameCount(0) = 4) and (Ov.TierFrameCount(1) = 2) and (Ov.TierFrameCount(2) = 1),
      'pyramid tier frame counts 4/2/1');
    Check(Ov.BinCount = 2, 'pyramid bin count 2');
    Check(Ov.DownsampleFactor(2) = 4, 'pyramid downsample factor tier2 = 4');
    CheckNear(6.0, Ov.Value(0, 2, 1), 1e-6, 'pyramid zoom0 == full-res (frame2 bin1 = 6)');
    CheckNear(3.0, Ov.Value(1, 0, 0), 1e-6, 'pyramid tier1[0][0] = max(1,3) = 3');
    CheckNear(8.0, Ov.Value(1, 1, 1), 1e-6, 'pyramid tier1[1][1] = max(6,8) = 8');
    CheckNear(7.0, Ov.Value(2, 0, 0), 1e-6, 'pyramid tier2[0][0] = max(3,7) = 7');
    Check((Ov.Value(1, 0, 0) >= Ov.Value(0, 0, 0)) and (Ov.Value(1, 0, 0) >= Ov.Value(0, 1, 0)),
      'pyramid coarser tier is a monotone (max) reduction');
    Ov.TileForTimeRange(0, 3, 0, OvTs, OvTc);
    Check((OvTs = 0) and (OvTc = 4), 'pyramid tile zoom0 range[0,3] -> 0..4');
    Ov.TileForTimeRange(0, 3, 1, OvTs, OvTc);
    Check((OvTs = 0) and (OvTc = 2), 'pyramid tile zoom1 range[0,3] -> 0..2');
    Ov.TileForTimeRange(2, 3, 1, OvTs, OvTc);
    Check((OvTs = 1) and (OvTc = 1), 'pyramid tile zoom1 range[2,3] -> tier frame 1');
  finally
    Ov.Free;
  end;

  { S4.3 budgeted LRU tile cache: stress with a small budget (~3 tiles of 64
    floats) and 10 churning keys -> evictions; every (re)fetched tile must be
    correct and the total must never exceed the budget. }
  SetLength(TileBuf, 64);
  TileC := TTileCache.Create(3 * 64 * SizeOf(Single) + 16);
  try
    TOk := True; TMax := 0;
    for TReq := 0 to 199 do
    begin
      TKey := TReq mod 10;
      if not TileC.TryGet(TKey, TileGot) then
      begin
        for TI := 0 to 63 do TileBuf[TI] := TKey * 1000 + TI;
        TileC.Put(TKey, TileBuf);
        TileC.TryGet(TKey, TileGot);
      end;
      if Length(TileGot) <> 64 then TOk := False
      else
        for TI := 0 to 63 do
          if Abs(TileGot[TI] - (TKey * 1000 + TI)) > 1e-3 then TOk := False;
      if TileC.TotalBytes > TMax then TMax := TileC.TotalBytes;
      if TileC.TotalBytes > TileC.Budget then TOk := False;
    end;
    Check(TOk, 'tile cache: every (re)fetched tile correct and never over budget');
    Check(TileC.Evictions > 0, 'tile cache: evictions occurred under small budget');
    Check(TileC.Count <= 3, 'tile cache: holds <= budget tiles');
    Check(TMax <= TileC.Budget, 'tile cache: peak total bytes <= budget');
    { SCA-D10: a budget given by a later open applies to the tiles already held }
    TileC.SetBudget(64 * SizeOf(Single));
    Check((TileC.Count = 1) and TileC.TryGet(9, TileGot), 'tile cache: a smaller budget evicts the oldest, keeps the newest');
  finally
    TileC.Free;
  end;

  { B1.1 NumberScale (mel/bark/erb/period) -- closed-form, ported from AU3
    NumberScale.h (cli/spec/au3-reference). Verify anchor values, monotonicity,
    Hz->scale->Hz round-trips, and the position<->value mapping. }
  CheckNear(1000.0, HzToMel(1000.0), 0.5, 'mel(1000 Hz) ~= 1000 (1127 constant)');
  CheckNear(440.0, MelToHz(HzToMel(440.0)), 1e-3, 'mel round-trip 440 Hz');
  Check(HzToMel(2000.0) > HzToMel(1000.0), 'mel monotone increasing');
  CheckNear(8.527, HzToBark(1000.0), 0.05, 'bark(1000 Hz) ~= 8.5 (Traunmueller)');
  CheckNear(1000.0, BarkToHz(HzToBark(1000.0)), 1e-2, 'bark round-trip 1000 Hz');
  Check(HzToBark(4000.0) > HzToBark(1000.0), 'bark monotone increasing');
  CheckNear(440.0, ErbToHz(HzToErb(440.0)), 1e-2, 'erb round-trip 440 Hz');
  Check(HzToErb(2000.0) > HzToErb(1000.0), 'erb monotone increasing');
  CheckNear(-1.0 / 440.0, HzToPeriod(440.0), 1e-9, 'period(440 Hz) = -1/440');
  CheckNear(440.0, PeriodToHz(HzToPeriod(440.0)), 1e-6, 'period round-trip 440 Hz');
  Check(HzToPeriod(2000.0) > HzToPeriod(1000.0), 'period monotone increasing in Hz');

  { position <-> value over [100, 10000] Hz }
  NS := MakeNumberScale(nskMel, 100.0, 10000.0);
  CheckNear(100.0, NumberScalePositionToValue(NS, 0.0), 1e-3, 'mel scale pos 0 -> 100 Hz');
  CheckNear(10000.0, NumberScalePositionToValue(NS, 1.0), 1e-2, 'mel scale pos 1 -> 10000 Hz');
  CheckNear(0.5, NumberScaleValueToPosition(NS, NumberScalePositionToValue(NS, 0.5)), 1e-9,
    'mel scale value<->position round-trip at 0.5');
  NS := MakeNumberScale(nskLogarithmic, 100.0, 10000.0);
  CheckNear(1000.0, NumberScalePositionToValue(NS, 0.5), 1e-6, 'log scale mid -> 1000 Hz (geom mean)');
  NS := MakeNumberScale(nskLinear, 100.0, 10000.0);
  CheckNear(5050.0, NumberScalePositionToValue(NS, 0.5), 1e-6, 'linear scale mid -> 5050 Hz');
  NS := MakeNumberScale(nskBark, 100.0, 8000.0);
  Check((NumberScalePositionToValue(NS, 0.25) > 100.0)
    and (NumberScalePositionToValue(NS, 0.25) < NumberScalePositionToValue(NS, 0.75)),
    'bark scale position is monotone in Hz');

  WriteLn('');
  WriteLn(Format('unit tests: %d/%d passed', [Total - Failures, Total]));
  if Failures = 0 then
    ExitCode := 0
  else
    ExitCode := 1;
end.
