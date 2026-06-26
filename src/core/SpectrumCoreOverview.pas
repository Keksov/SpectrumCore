unit SpectrumCoreOverview;
{
  Overview pyramid for the time-slider (S4.2).

  Builds downsampled-in-time tiers of a magnitude matrix by max-pooling adjacent
  frame pairs (per bin). Tier 0 is full resolution; tier k halves the frame count
  of tier k-1 (downsample factor 2^k). Max-pool keeps a coarse tier a true
  reduction of the finer tier (a coarse cell is >= each fine cell it covers), so
  peaks survive when the UI zooms out.

  A tile request is keyed by a full-resolution frame range + zoom (tier). The UI
  maps a (timeStart, timeEnd) selection to full-res frames (via the analysis frame
  times) and picks a zoom; TileForTimeRange returns the covering tier-frame slice.

  Operates on a plain float32 buffer so it is independent of the FFT backend.
}

{$mode objfpc}{$H+}

interface

type
  TSingleArray = array of Single;

  TOverviewPyramid = class
  private
    FBins: Integer;
    FTierFrames: array of Integer;
    FTiers: array of TSingleArray;
  public
    constructor Create(AData: PSingle; AFrames, ABins: Integer; AMinFrames: Integer = 1);
    function TierCount: Integer;
    function TierFrameCount(ATier: Integer): Integer;
    function BinCount: Integer;
    function DownsampleFactor(ATier: Integer): Integer;
    function Value(ATier, AFrame, ABin: Integer): Single;
    procedure TileForTimeRange(AFullFrameStart, AFullFrameEnd, AZoom: Integer;
      out ATierFrameStart, ATierFrameCount: Integer);
  end;

implementation

uses
  SysUtils;

constructor TOverviewPyramid.Create(AData: PSingle; AFrames, ABins: Integer;
  AMinFrames: Integer);
var
  NTiers, FCount, k, f, b, s1, PrevFrames, CurFrames: Integer;
  v, v2: Single;
begin
  inherited Create;
  if (AFrames <= 0) or (ABins <= 0) then
    raise Exception.Create('overview pyramid: empty matrix');
  if AMinFrames < 1 then AMinFrames := 1;
  FBins := ABins;

  NTiers := 1;
  FCount := AFrames;
  while FCount > AMinFrames do
  begin
    FCount := (FCount + 1) div 2;
    Inc(NTiers);
  end;

  SetLength(FTiers, NTiers);
  SetLength(FTierFrames, NTiers);

  FTierFrames[0] := AFrames;
  SetLength(FTiers[0], Int64(AFrames) * ABins);
  Move(AData^, FTiers[0][0], Int64(AFrames) * ABins * SizeOf(Single));

  for k := 1 to NTiers - 1 do
  begin
    PrevFrames := FTierFrames[k - 1];
    CurFrames := (PrevFrames + 1) div 2;
    FTierFrames[k] := CurFrames;
    SetLength(FTiers[k], Int64(CurFrames) * ABins);
    for f := 0 to CurFrames - 1 do
    begin
      s1 := 2 * f + 1;
      for b := 0 to ABins - 1 do
      begin
        v := FTiers[k - 1][Int64(2 * f) * ABins + b];
        if s1 < PrevFrames then
        begin
          v2 := FTiers[k - 1][Int64(s1) * ABins + b];
          if v2 > v then v := v2;
        end;
        FTiers[k][Int64(f) * ABins + b] := v;
      end;
    end;
  end;
end;

function TOverviewPyramid.TierCount: Integer;
begin
  Result := Length(FTierFrames);
end;

function TOverviewPyramid.TierFrameCount(ATier: Integer): Integer;
begin
  Result := FTierFrames[ATier];
end;

function TOverviewPyramid.BinCount: Integer;
begin
  Result := FBins;
end;

function TOverviewPyramid.DownsampleFactor(ATier: Integer): Integer;
begin
  Result := 1 shl ATier;
end;

function TOverviewPyramid.Value(ATier, AFrame, ABin: Integer): Single;
begin
  Result := FTiers[ATier][Int64(AFrame) * FBins + ABin];
end;

procedure TOverviewPyramid.TileForTimeRange(AFullFrameStart, AFullFrameEnd,
  AZoom: Integer; out ATierFrameStart, ATierFrameCount: Integer);
var
  TEnd: Integer;
begin
  if AZoom < 0 then AZoom := 0;
  if AZoom > High(FTierFrames) then AZoom := High(FTierFrames);
  if AFullFrameStart < 0 then AFullFrameStart := 0;
  if AFullFrameEnd < AFullFrameStart then AFullFrameEnd := AFullFrameStart;

  ATierFrameStart := AFullFrameStart shr AZoom;
  TEnd := AFullFrameEnd shr AZoom;
  if ATierFrameStart > FTierFrames[AZoom] - 1 then ATierFrameStart := FTierFrames[AZoom] - 1;
  if TEnd > FTierFrames[AZoom] - 1 then TEnd := FTierFrames[AZoom] - 1;
  if TEnd < ATierFrameStart then TEnd := ATierFrameStart;
  ATierFrameCount := TEnd - ATierFrameStart + 1;
end;

end.
