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
  SysUtils,
  Math,
  SpectrumCoreAnalysisConfig;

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

var
  Cfg: TSpectrumAnalysisConfig;
  Cfg2: TSpectrumAnalysisConfig;
begin
  WriteLn('SpectrumCore CLI unit tests');

  Cfg := DefaultSpectrumAnalysisConfig;

  { config defaults reproduce documented baseline behaviour }
  Check(Cfg.WindowSize = 2048, 'default window size == 2048');
  Check(Abs(Cfg.Gain - 1.0) < 1e-9, 'default gain == 1.0');
  Check(Abs(Cfg.DynamicRangeDb - 120.0) < 1e-9, 'default drange == 120 dB');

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

  WriteLn('');
  WriteLn(Format('unit tests: %d/%d passed', [Total - Failures, Total]));
  if Failures = 0 then
    ExitCode := 0
  else
    ExitCode := 1;
end.
