program SpectrumCoreTileDiskCacheProbe;
{
  Round-trip probe for SpectrumCoreTileDiskCache (wave-spectrum-cache WC2.1).
  Writes a tile blob, reads it back (dims + values exact), checks a rewrite is a no-op,
  and checks a different key misses. Prints PASS / FAILURES and sets the exit code.
}
{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils,
  SpectrumCoreTileDiskCache;

var
  Failures: Integer = 0;

procedure Check(ACond: Boolean; const AMsg: string);
begin
  if ACond then
    WriteLn('ok   - ', AMsg)
  else
  begin
    WriteLn('FAIL - ', AMsg);
    Inc(Failures);
  end;
end;

var
  Dir, K1, K2: string;
  Vals, Got: TTileBlobArray;
  Ef, Bc, I: Integer;
  ValuesEqual: Boolean;
begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'sctdc-probe-' + IntToStr(GetProcessID);
  K1 := TileBlobKey('contentA', 'paramsA', 'z3-f0-c100-b4');
  K2 := TileBlobKey('contentB', 'paramsA', 'z3-f0-c100-b4');

  SetLength(Vals, 12);
  for I := 0 to 11 do
    Vals[I] := (I * 1.5) - 3.0;

  Check(not ReadTileBlob(Dir, K1, Ef, Bc, Got), 'read before write is a miss');
  Check(WriteTileBlob(Dir, K1, 3, 4, Vals), 'write blob succeeds');
  Check(WriteTileBlob(Dir, K1, 3, 4, Vals), 'rewriting the same key is a no-op success');
  Check(ReadTileBlob(Dir, K1, Ef, Bc, Got), 'read back is a hit');
  Check((Ef = 3) and (Bc = 4), 'dims round-trip (3x4)');

  ValuesEqual := Length(Got) = 12;
  if ValuesEqual then
    for I := 0 to 11 do
      if Got[I] <> Vals[I] then
        ValuesEqual := False;
  Check(ValuesEqual, 'values round-trip exactly');

  Check(not ReadTileBlob(Dir, K2, Ef, Bc, Got), 'a different key is a miss');

  DeleteFile(IncludeTrailingPathDelimiter(Dir) + TileBlobFileName(K1));
  RemoveDir(Dir);

  if Failures = 0 then
  begin
    WriteLn('PASS');
    Halt(0);
  end
  else
  begin
    WriteLn('FAILURES: ', Failures);
    Halt(1);
  end;
end.
