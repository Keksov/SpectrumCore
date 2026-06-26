unit SpectrumCoreViewportCache;
{
  Headless viewport-cache prototype extracted from the reusable parts of
  Audacity's SpectrumCache math.

  Intent:
    - keep only portable cache-signature, where-map, and overlap-copy logic
    - avoid WaveClip lifecycle, clip readers, and UI dependencies
    - provide a product-local surface for future SpectrumCore viewport caching
}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, SpectrumCoreAnalysisConfig;

type
  TViewportCacheSignature = record
    DirtyToken: Integer;
    SamplesPerPixel: Double;
    StartTimeSec: Double;
    SampleRate: LongWord;
    StretchRatio: Double;
    WindowSize: Integer;
    FrequencyGain: Double;
    DataMode: TAnalysisDataMode;
    FrequencyScale: TAnalysisFrequencyScale;
  end;

  TViewportCache = record
    Len: Integer;
    BinCount: Integer;
    SamplesPerPixel: Double;
    StartTimeSec: Double;
    WindowSize: Integer;
    FrequencyGain: Double;
    DataMode: TAnalysisDataMode;
    FrequencyScale: TAnalysisFrequencyScale;
    DirtyToken: Integer;
    Values: array of Single;
    Where: array of Int64;
  end;

function DefaultViewportCacheSignature: TViewportCacheSignature;
procedure InitViewportCache(out ACache: TViewportCache);
function ViewportCacheMatches(const ACache: TViewportCache;
  const ASignature: TViewportCacheSignature): Boolean;
procedure ViewportCacheGrow(var ACache: TViewportCache; ALen, ABinCount: Integer;
  const ASignature: TViewportCacheSignature);
procedure FindViewportCorrection(const AOldWhere: array of Int64;
  AOldLen, ANewLen: Integer; const ASignature: TViewportCacheSignature;
  out AOldX0: Integer; out ACorrection: Double);
procedure FillViewportWhere(var AWhere: array of Int64; ALen: Integer;
  AAddBias: Boolean; ACorrection: Double;
  const ASignature: TViewportCacheSignature);
procedure FindViewportCopyRange(const AOldWhere: array of Int64;
  AOldLen, ANewLen: Integer; const ASignature: TViewportCacheSignature;
  out AOldX0: Integer; out ACorrection: Double;
  out ACopyBegin: Integer; out ACopyEnd: Integer);

implementation

function DefaultViewportCacheSignature: TViewportCacheSignature;
begin
  Result.DirtyToken := 0;
  Result.SamplesPerPixel := 0.0;
  Result.StartTimeSec := 0.0;
  Result.SampleRate := 0;
  Result.StretchRatio := 1.0;
  Result.WindowSize := 0;
  Result.FrequencyGain := 0.0;
  Result.DataMode := admMagnitude;
  Result.FrequencyScale := afsLinear;
end;

procedure InitViewportCache(out ACache: TViewportCache);
begin
  ACache.Len := 0;
  ACache.BinCount := 0;
  ACache.SamplesPerPixel := 0.0;
  ACache.StartTimeSec := 0.0;
  ACache.WindowSize := 0;
  ACache.FrequencyGain := 0.0;
  ACache.DataMode := admMagnitude;
  ACache.FrequencyScale := afsLinear;
  ACache.DirtyToken := 0;
  SetLength(ACache.Values, 0);
  SetLength(ACache.Where, 0);
end;

function ViewportCacheMatches(const ACache: TViewportCache;
  const ASignature: TViewportCacheSignature): Boolean;
begin
  Result := (Abs(ASignature.SamplesPerPixel - ACache.SamplesPerPixel) * ACache.Len < 1.0) and
    (ACache.DirtyToken = ASignature.DirtyToken) and
    (ACache.WindowSize = ASignature.WindowSize) and
    SameValue(ACache.FrequencyGain, ASignature.FrequencyGain) and
    (ACache.DataMode = ASignature.DataMode) and
    (ACache.FrequencyScale = ASignature.FrequencyScale);
end;

procedure ViewportCacheGrow(var ACache: TViewportCache; ALen, ABinCount: Integer;
  const ASignature: TViewportCacheSignature);
begin
  if ALen < 0 then
    raise Exception.Create('viewport cache len must be >= 0');
  if ABinCount < 0 then
    raise Exception.Create('viewport cache bin count must be >= 0');

  ACache.Len := ALen;
  ACache.BinCount := ABinCount;
  ACache.SamplesPerPixel := ASignature.SamplesPerPixel;
  ACache.StartTimeSec := ASignature.StartTimeSec;
  ACache.WindowSize := ASignature.WindowSize;
  ACache.FrequencyGain := ASignature.FrequencyGain;
  ACache.DataMode := ASignature.DataMode;
  ACache.FrequencyScale := ASignature.FrequencyScale;
  ACache.DirtyToken := ASignature.DirtyToken;

  SetLength(ACache.Values, ALen * ABinCount);
  SetLength(ACache.Where, ALen + 1);
end;

procedure FindViewportCorrection(const AOldWhere: array of Int64;
  AOldLen, ANewLen: Integer; const ASignature: TViewportCacheSignature;
  out AOldX0: Integer; out ACorrection: Double);
var
  OldWhere0: Double;
  OldWhereLast: Double;
  Denom: Double;
  GuessWhere0: Double;
  Where0: Double;
  Correction0: Double;
begin
  if Length(AOldWhere) < AOldLen + 1 then
    raise Exception.Create('viewport cache where buffer length mismatch');
  if ASignature.StretchRatio = 0.0 then
    raise Exception.Create('viewport cache stretch ratio must be non-zero');

  if (AOldLen <= 0) or (ASignature.SamplesPerPixel <= 0.0) then
  begin
    AOldX0 := AOldLen;
    ACorrection := 0.0;
    Exit;
  end;

  OldWhere0 := AOldWhere[1] - ASignature.SamplesPerPixel;
  OldWhereLast := OldWhere0 + (AOldLen * ASignature.SamplesPerPixel);
  Denom := OldWhereLast - OldWhere0;
  GuessWhere0 := ASignature.StartTimeSec * ASignature.SampleRate /
    ASignature.StretchRatio;

  if (OldWhereLast <= GuessWhere0) or
     (GuessWhere0 + (ANewLen * ASignature.SamplesPerPixel) <= OldWhere0) or
     (Denom < 0.5) then
  begin
    AOldX0 := AOldLen;
    ACorrection := 0.0;
    Exit;
  end;

  AOldX0 := Floor(0.5 + (AOldLen * (GuessWhere0 - OldWhere0) / Denom));
  Where0 := OldWhere0 + (AOldX0 * ASignature.SamplesPerPixel);
  Correction0 := Where0 - GuessWhere0;
  ACorrection := EnsureRange(Correction0, -ASignature.SamplesPerPixel,
    ASignature.SamplesPerPixel);
end;

procedure FillViewportWhere(var AWhere: array of Int64; ALen: Integer;
  AAddBias: Boolean; ACorrection: Double;
  const ASignature: TViewportCacheSignature);
var
  Bias: Double;
  W0: Double;
  Index: Integer;
begin
  if Length(AWhere) < ALen + 1 then
    raise Exception.Create('viewport cache where buffer length mismatch');
  if ASignature.StretchRatio = 0.0 then
    raise Exception.Create('viewport cache stretch ratio must be non-zero');

  if AAddBias then
    Bias := 0.5
  else
    Bias := 0.0;
  W0 := 0.5 + ACorrection + Bias +
    (ASignature.StartTimeSec * ASignature.SampleRate / ASignature.StretchRatio);
  AWhere[0] := Trunc(Max(0.0, Floor(W0)));
  for Index := 1 to ALen do
    AWhere[Index] := Trunc(Floor(W0 + (Index * ASignature.SamplesPerPixel)));
end;

procedure FindViewportCopyRange(const AOldWhere: array of Int64;
  AOldLen, ANewLen: Integer; const ASignature: TViewportCacheSignature;
  out AOldX0: Integer; out ACorrection: Double;
  out ACopyBegin: Integer; out ACopyEnd: Integer);
begin
  FindViewportCorrection(AOldWhere, AOldLen, ANewLen, ASignature,
    AOldX0, ACorrection);
  ACopyBegin := Min(AOldLen, Max(0, -AOldX0));
  ACopyEnd := Min(AOldLen, Max(0, AOldLen - AOldX0));
end;

end.