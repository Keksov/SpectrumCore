unit SpectrumCoreNumberScale;
{
  Frequency-scale math for Audacity-parity (plan B1).

  Ported VERBATIM (formulas only) from Audacity 3.7.8
  lib-screen-geometry/NumberScale.h -- provenance copy + SHA-256 in
  cli/spec/au3-reference/ (MANIFEST.json). GPL; (c) the Audacity Team.

  We port the closed-form math (not link AU3) and evaluate it on our single FFT
  pipeline (plan decisions DA1/DA2). This unit only maps a normalized position
  [0,1] <-> frequency Hz under a chosen scale; it has no FFT dependency.

  Audacity's NumberScale stores the scale-space values of the two endpoints and
  interpolates linearly in scale space:
    PositionToValue(pp) = ScaleToHz(kind, S0 + pp*(S1 - S0))
    ValueToPosition(hz) = (HzToScale(kind, hz) - S0) / (S1 - S0)
}

{$mode objfpc}{$H+}

interface

type
  TNumberScaleKind = (
    nskLinear,
    nskLogarithmic,
    nskMel,
    nskBark,
    nskErb,
    nskPeriod);

  TNumberScale = record
    Kind: TNumberScaleKind;
    S0: Double;   { scale-space value of the low endpoint }
    S1: Double;   { scale-space value of the high endpoint }
  end;

{ Hz <-> scale-space conversions (verbatim from AU3 NumberScale.h). }
function HzToMel(AHz: Double): Double;
function MelToHz(AMel: Double): Double;
function HzToBark(AHz: Double): Double;
function BarkToHz(AZ: Double): Double;
function HzToErb(AHz: Double): Double;
function ErbToHz(AErb: Double): Double;
function HzToPeriod(AHz: Double): Double;
function PeriodToHz(AU: Double): Double;

function HzToScale(AKind: TNumberScaleKind; AHz: Double): Double;
function ScaleToHz(AKind: TNumberScaleKind; AScale: Double): Double;

function MakeNumberScale(AKind: TNumberScaleKind;
  AValue0Hz, AValue1Hz: Double): TNumberScale;
function NumberScalePositionToValue(const AScale: TNumberScale;
  APosition: Double): Double;   { -> Hz }
function NumberScaleValueToPosition(const AScale: TNumberScale;
  AValueHz: Double): Double;     { -> [0,1] }

implementation

{ --- mel --- }
function HzToMel(AHz: Double): Double;
begin
  Result := 1127 * Ln(1 + AHz / 700);
end;

function MelToHz(AMel: Double): Double;
begin
  Result := 700 * (Exp(AMel / 1127) - 1);
end;

{ --- bark (Traunmueller's formula, with Audacity's low/high corrections) --- }
function HzToBark(AHz: Double): Double;
var
  z1: Double;
begin
  z1 := 26.81 * AHz / (1960 + AHz) - 0.53;
  if z1 < 2.0 then
    Result := z1 + 0.15 * (2.0 - z1)
  else if z1 > 20.1 then
    Result := z1 + 0.22 * (z1 - 20.1)
  else
    Result := z1;
end;

function BarkToHz(AZ: Double): Double;
var
  z1: Double;
begin
  z1 := AZ;
  if z1 < 2.0 then
    z1 := 2.0 + (z1 - 2.0) / 0.85
  else if z1 > 20.1 then
    z1 := 20.1 + (z1 - 20.1) / 1.22;
  Result := 1960 * (z1 + 0.53) / (26.28 - z1);
end;

{ --- erb --- }
function HzToErb(AHz: Double): Double;
begin
  Result := 11.17268 * Ln(1 + (46.06538 * AHz) / (AHz + 14678.49));
end;

function ErbToHz(AErb: Double): Double;
begin
  Result := 676170.4 / (47.06538 - Exp(0.08950404 * AErb)) - 14678.49;
end;

{ --- period (negative reciprocal, so the scale is monotone increasing in Hz) --- }
function HzToPeriod(AHz: Double): Double;
var
  h: Double;
begin
  if AHz < 1.0 then h := 1.0 else h := AHz;
  Result := -1.0 / h;
end;

function PeriodToHz(AU: Double): Double;
begin
  Result := -1.0 / AU;
end;

function HzToScale(AKind: TNumberScaleKind; AHz: Double): Double;
begin
  case AKind of
    nskLinear:      Result := AHz;
    nskLogarithmic: Result := Ln(AHz);
    nskMel:         Result := HzToMel(AHz);
    nskBark:        Result := HzToBark(AHz);
    nskErb:         Result := HzToErb(AHz);
    nskPeriod:      Result := HzToPeriod(AHz);
  else
    Result := AHz;
  end;
end;

function ScaleToHz(AKind: TNumberScaleKind; AScale: Double): Double;
begin
  case AKind of
    nskLinear:      Result := AScale;
    nskLogarithmic: Result := Exp(AScale);
    nskMel:         Result := MelToHz(AScale);
    nskBark:        Result := BarkToHz(AScale);
    nskErb:         Result := ErbToHz(AScale);
    nskPeriod:      Result := PeriodToHz(AScale);
  else
    Result := AScale;
  end;
end;

function MakeNumberScale(AKind: TNumberScaleKind;
  AValue0Hz, AValue1Hz: Double): TNumberScale;
begin
  Result.Kind := AKind;
  Result.S0 := HzToScale(AKind, AValue0Hz);
  Result.S1 := HzToScale(AKind, AValue1Hz);
end;

function NumberScalePositionToValue(const AScale: TNumberScale;
  APosition: Double): Double;
begin
  Result := ScaleToHz(AScale.Kind, AScale.S0 + APosition * (AScale.S1 - AScale.S0));
end;

function NumberScaleValueToPosition(const AScale: TNumberScale;
  AValueHz: Double): Double;
begin
  if AScale.S1 = AScale.S0 then
    Result := 0.0
  else
    Result := (HzToScale(AScale.Kind, AValueHz) - AScale.S0) / (AScale.S1 - AScale.S0);
end;

end.
