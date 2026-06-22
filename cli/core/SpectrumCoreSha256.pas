unit SpectrumCoreSha256;
{
  Minimal, dependency-free SHA-256 (FIPS 180-4) for the matrix manifest.

  Self-contained so both the one-shot CLI and the native-linked worker can use it
  without pulling fcl-hash. Verified against the standard "abc" test vector in the
  CLI unit tests.
}

{$mode objfpc}{$H+}
{$Q-}{$R-}

interface

function Sha256Hex(const AData; ALen: PtrUInt): string;

implementation

uses
  SysUtils;

function RotR(AValue: LongWord; ABits: Byte): LongWord; inline;
begin
  Result := (AValue shr ABits) or (AValue shl (32 - ABits));
end;

const
  K: array[0..63] of LongWord = (
    $428a2f98, $71374491, $b5c0fbcf, $e9b5dba5, $3956c25b, $59f111f1, $923f82a4, $ab1c5ed5,
    $d807aa98, $12835b01, $243185be, $550c7dc3, $72be5d74, $80deb1fe, $9bdc06a7, $c19bf174,
    $e49b69c1, $efbe4786, $0fc19dc6, $240ca1cc, $2de92c6f, $4a7484aa, $5cb0a9dc, $76f988da,
    $983e5152, $a831c66d, $b00327c8, $bf597fc7, $c6e00bf3, $d5a79147, $06ca6351, $14292967,
    $27b70a85, $2e1b2138, $4d2c6dfc, $53380d13, $650a7354, $766a0abb, $81c2c92e, $92722c85,
    $a2bfe8a1, $a81a664b, $c24b8b70, $c76c51a3, $d192e819, $d6990624, $f40e3585, $106aa070,
    $19a4c116, $1e376c08, $2748774c, $34b0bcb5, $391c0cb3, $4ed8aa4a, $5b9cca4f, $682e6ff3,
    $748f82ee, $78a5636f, $84c87814, $8cc70208, $90befffa, $a4506ceb, $bef9a3f7, $c67178f2);

function Sha256Hex(const AData; ALen: PtrUInt): string;
var
  H0, H1, H2, H3, H4, H5, H6, H7: LongWord;
  Msg: array of Byte;
  TotalLen: PtrUInt;
  BitLen: QWord;
  i, t, BlockBase, Blocks, Bi: PtrUInt;
  W: array[0..63] of LongWord;
  a, b, c, d, e, f, g, h, T1, T2, s0, s1, ch, maj, ep0, ep1: LongWord;
  P: PByte;
begin
  P := @AData;
  BitLen := QWord(ALen) * 8;

  TotalLen := ALen + 1 + 8;
  if (TotalLen mod 64) <> 0 then
    TotalLen := TotalLen + (64 - (TotalLen mod 64));
  SetLength(Msg, TotalLen);
  if ALen > 0 then
    Move(P^, Msg[0], ALen);
  Msg[ALen] := $80;
  for i := ALen + 1 to TotalLen - 9 do
    Msg[i] := 0;
  for i := 0 to 7 do
    Msg[TotalLen - 1 - i] := Byte((BitLen shr (8 * i)) and $FF);

  H0 := $6a09e667; H1 := $bb67ae85; H2 := $3c6ef372; H3 := $a54ff53a;
  H4 := $510e527f; H5 := $9b05688c; H6 := $1f83d9ab; H7 := $5be0cd19;

  Blocks := TotalLen div 64;
  for Bi := 0 to Blocks - 1 do
  begin
    BlockBase := Bi * 64;
    for t := 0 to 15 do
      W[t] := (LongWord(Msg[BlockBase + t * 4]) shl 24)
           or (LongWord(Msg[BlockBase + t * 4 + 1]) shl 16)
           or (LongWord(Msg[BlockBase + t * 4 + 2]) shl 8)
           or  LongWord(Msg[BlockBase + t * 4 + 3]);
    for t := 16 to 63 do
    begin
      s0 := RotR(W[t - 15], 7) xor RotR(W[t - 15], 18) xor (W[t - 15] shr 3);
      s1 := RotR(W[t - 2], 17) xor RotR(W[t - 2], 19) xor (W[t - 2] shr 10);
      W[t] := W[t - 16] + s0 + W[t - 7] + s1;
    end;

    a := H0; b := H1; c := H2; d := H3; e := H4; f := H5; g := H6; h := H7;
    for t := 0 to 63 do
    begin
      ep1 := RotR(e, 6) xor RotR(e, 11) xor RotR(e, 25);
      ch := (e and f) xor ((not e) and g);
      T1 := h + ep1 + ch + K[t] + W[t];
      ep0 := RotR(a, 2) xor RotR(a, 13) xor RotR(a, 22);
      maj := (a and b) xor (a and c) xor (b and c);
      T2 := ep0 + maj;
      h := g; g := f; f := e; e := d + T1; d := c; c := b; b := a; a := T1 + T2;
    end;

    Inc(H0, a); Inc(H1, b); Inc(H2, c); Inc(H3, d);
    Inc(H4, e); Inc(H5, f); Inc(H6, g); Inc(H7, h);
  end;

  Result := LowerCase(
    IntToHex(H0, 8) + IntToHex(H1, 8) + IntToHex(H2, 8) + IntToHex(H3, 8) +
    IntToHex(H4, 8) + IntToHex(H5, 8) + IntToHex(H6, 8) + IntToHex(H7, 8));
end;

end.
