unit SpectrumCoreTileCache;
{
  Budgeted LRU tile cache (S4.3).

  Caches computed tiles (float buffers) keyed by an integer id, bounded by a byte
  budget. On insertion, least-recently-used tiles are evicted until the total is
  within budget (at least the most-recent tile is always kept). A cache miss means
  the caller recomputes the tile (from the streaming STFT / overview pyramid) and
  re-inserts it -- so an evicted tile is reproduced correctly on the next request.

  Total memory is bounded by the budget regardless of how many distinct tiles are
  requested, which keeps long-file / time-slider browsing within a fixed footprint.
}

{$mode objfpc}{$H+}

interface

type
  TTileFloatArray = array of Single;

  TTileCache = class
  private
    FBudget: Int64;
    FTotal: Int64;
    FEvictions: Int64;
    FKeys: array of Int64;            { ordered LRU (front) -> MRU (back) }
    FData: array of TTileFloatArray;
    FBytes: array of Int64;
    function FindIndex(AKey: Int64): Integer;
    procedure RemoveAt(AIndex: Integer);
    procedure EvictToBudget;
  public
    constructor Create(ABudgetBytes: Int64);
    function TryGet(AKey: Int64; out AData: TTileFloatArray): Boolean;
    procedure Put(AKey: Int64; const AData: array of Single);
    { A new budget for the tiles already held: the oldest are evicted when it shrinks. }
    procedure SetBudget(ABudgetBytes: Int64);
    function Count: Integer;
    property TotalBytes: Int64 read FTotal;
    property Budget: Int64 read FBudget;
    property Evictions: Int64 read FEvictions;
  end;

implementation

constructor TTileCache.Create(ABudgetBytes: Int64);
begin
  inherited Create;
  if ABudgetBytes < 1 then ABudgetBytes := 1;
  FBudget := ABudgetBytes;
  FTotal := 0;
  FEvictions := 0;
end;

procedure TTileCache.SetBudget(ABudgetBytes: Int64);
begin
  if ABudgetBytes < 1 then ABudgetBytes := 1;
  FBudget := ABudgetBytes;
  EvictToBudget;
end;

function TTileCache.Count: Integer;
begin
  Result := Length(FKeys);
end;

function TTileCache.FindIndex(AKey: Int64): Integer;
var
  i: Integer;
begin
  for i := 0 to High(FKeys) do
    if FKeys[i] = AKey then Exit(i);
  Result := -1;
end;

procedure TTileCache.RemoveAt(AIndex: Integer);
var
  i, n: Integer;
begin
  n := Length(FKeys);
  for i := AIndex to n - 2 do
  begin
    FKeys[i] := FKeys[i + 1];
    FData[i] := FData[i + 1];
    FBytes[i] := FBytes[i + 1];
  end;
  SetLength(FKeys, n - 1);
  SetLength(FData, n - 1);
  SetLength(FBytes, n - 1);
end;

procedure TTileCache.EvictToBudget;
begin
  while (FTotal > FBudget) and (Length(FKeys) > 1) do
  begin
    FTotal := FTotal - FBytes[0];   { evict the least-recently-used (front) }
    RemoveAt(0);
    Inc(FEvictions);
  end;
end;

function TTileCache.TryGet(AKey: Int64; out AData: TTileFloatArray): Boolean;
var
  idx, i, n: Integer;
  K: Int64;
  B: Int64;
  D: TTileFloatArray;
begin
  AData := nil;
  idx := FindIndex(AKey);
  if idx < 0 then Exit(False);

  { return a copy so the caller cannot mutate the cached tile }
  SetLength(AData, Length(FData[idx]));
  if Length(AData) > 0 then
    Move(FData[idx][0], AData[0], Length(AData) * SizeOf(Single));

  { bump to MRU (move entry to the back) }
  if idx <> High(FKeys) then
  begin
    K := FKeys[idx]; D := FData[idx]; B := FBytes[idx];
    n := Length(FKeys);
    for i := idx to n - 2 do
    begin
      FKeys[i] := FKeys[i + 1];
      FData[i] := FData[i + 1];
      FBytes[i] := FBytes[i + 1];
    end;
    FKeys[n - 1] := K; FData[n - 1] := D; FBytes[n - 1] := B;
  end;
  Result := True;
end;

procedure TTileCache.Put(AKey: Int64; const AData: array of Single);
var
  idx, i, n: Integer;
  Bytes: Int64;
  Copy: TTileFloatArray;
begin
  idx := FindIndex(AKey);
  if idx >= 0 then
  begin
    FTotal := FTotal - FBytes[idx];
    RemoveAt(idx);
  end;

  SetLength(Copy, Length(AData));
  for i := 0 to High(AData) do
    Copy[i] := AData[i];
  Bytes := Int64(Length(AData)) * SizeOf(Single);

  n := Length(FKeys);
  SetLength(FKeys, n + 1);
  SetLength(FData, n + 1);
  SetLength(FBytes, n + 1);
  FKeys[n] := AKey;
  FData[n] := Copy;
  FBytes[n] := Bytes;
  FTotal := FTotal + Bytes;

  EvictToBudget;
end;

end.
