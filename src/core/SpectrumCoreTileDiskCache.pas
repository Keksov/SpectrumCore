unit SpectrumCoreTileDiskCache;
{
  Persistent disk cache for coarse spectrogram tile blobs (wave-spectrum-cache WC2.1, WC-D5 REVISED).

  The worker computes coarse (zoomed-out / display-res) tiles lazily; after a page reload or a server
  restart the in-memory analysis is gone, so those tiles' STFT is recomputed from scratch (the "cold
  overview ~ tens of seconds" on a big schedule). This unit persists an emitted tile's float32
  [frame][bin] blob to disk, keyed by (contentHash of the .gnaural, paramsHash of the analysis params,
  tileKey of the tile geometry). On re-open a matching tile is served from disk with no STFT.

  A file's name is Sha256Hex(key), so distinct keys never collide on the filesystem; the full key
  string is ALSO stored in the header and re-checked on read, so a hash collision or a stale file is a
  MISS (recompute), never a wrong tile. Content-addressed: identical inputs -> identical file -> reuse.

  Format (little-endian; the x86_64 target is LE, matching the base64 float32 blob the worker emits):
    magic     : 4 bytes 'STB1'
    version   : uint32 = 1
    keyLen    : uint32, then keyLen key bytes (the "contentHash|paramsHash|tileKey" string)
    emitFrames: uint32
    binCount  : uint32
    values    : float32[emitFrames*binCount], row-major [frame][bin]
}

{$mode objfpc}{$H+}

interface

type
  TTileBlobArray = array of Single;

{ Compose the validation key from its parts. }
function TileBlobKey(const AContentHash, AParamsHash, ATileKey: string): string;
{ On-disk filename (no directory) for a key. Stable across runs. }
function TileBlobFileName(const AKey: string): string;
{ Write a tile blob to ACacheDir (creating it). AValues is row-major [frame][bin],
  length >= AEmitFrames*ABinCount. Content-addressed: a no-op if the file already exists.
  Returns True on success (or already-present); never raises. }
function WriteTileBlob(const ACacheDir, AKey: string;
  AEmitFrames, ABinCount: Integer; const AValues: array of Single): Boolean;
{ Read a tile blob from ACacheDir if present AND its header key matches AKey exactly. On a hit
  returns True and fills the outs; on any miss (absent / bad magic / wrong key / truncated) returns
  False. Never raises. }
function ReadTileBlob(const ACacheDir, AKey: string;
  out AEmitFrames, ABinCount: Integer; out AValues: TTileBlobArray): Boolean;

implementation

uses
  SysUtils, Classes, SpectrumCoreSha256;

const
  BLOB_MAGIC: array[0..3] of AnsiChar = ('S', 'T', 'B', '1');
  { v2: BM2.3 (F-0052) — the frequency axis of every cached tile moved (Hz->bin used
    windowSize instead of fftLength), and the blob key carries no code version, so
    v1 blobs would replay the shifted axis forever. Bump to force a recompute. }
  BLOB_VERSION: LongWord = 2; { typed const so it is addressable for WriteBuffer }
  BLOB_EXT = '.tileblob';
  MAX_KEY_BYTES = 1024 * 1024;

function TileBlobKey(const AContentHash, AParamsHash, ATileKey: string): string;
begin
  Result := AContentHash + '|' + AParamsHash + '|' + ATileKey;
end;

function TileBlobFileName(const AKey: string): string;
var
  S: AnsiString;
begin
  S := AKey;
  if S = '' then
    S := '-';
  Result := Sha256Hex(S[1], Length(S)) + BLOB_EXT;
end;

function WriteTileBlob(const ACacheDir, AKey: string;
  AEmitFrames, ABinCount: Integer; const AValues: array of Single): Boolean;
var
  FinalPath, TempPath: AnsiString;
  KeyBytes: AnsiString;
  Fs: TFileStream;
  KLen, Ef, Bc: LongWord;
  N: Integer;
begin
  Result := False;
  if (AEmitFrames <= 0) or (ABinCount <= 0) then
    Exit;
  N := AEmitFrames * ABinCount;
  if Length(AValues) < N then
    Exit;

  FinalPath := IncludeTrailingPathDelimiter(ACacheDir) + TileBlobFileName(AKey);
  { No "exists => already cached" fast path: the worker calls this only after a read
    miss, and a miss with the file present means the blob is stale (BLOB_VERSION bump,
    bad magic, truncation) — it must be replaced, or the cache misses forever (BM2.3). }

  try
    if not ForceDirectories(ACacheDir) then
      Exit;
    TempPath := FinalPath + '.' + IntToStr(GetProcessID) + '.tmp';
    Fs := TFileStream.Create(TempPath, fmCreate);
    try
      Fs.WriteBuffer(BLOB_MAGIC, 4);
      Fs.WriteBuffer(BLOB_VERSION, 4);
      KeyBytes := AKey;
      KLen := Length(KeyBytes);
      Fs.WriteBuffer(KLen, 4);
      if KLen > 0 then
        Fs.WriteBuffer(KeyBytes[1], KLen);
      Ef := AEmitFrames;
      Bc := ABinCount;
      Fs.WriteBuffer(Ef, 4);
      Fs.WriteBuffer(Bc, 4);
      Fs.WriteBuffer(AValues[0], Int64(N) * SizeOf(Single));
    finally
      Fs.Free;
    end;

    { Replace: drop the stale file (if any), then move the fresh one in. A concurrent
      writer can race us here, but both write the same bytes for the same key+version,
      so losing the race and keeping the winner's file is fine. }
    if FileExists(FinalPath) and (not DeleteFile(FinalPath)) then
    begin
      DeleteFile(TempPath);
      Exit(False);
    end;
    if not RenameFile(TempPath, FinalPath) then
    begin
      DeleteFile(TempPath);
      Exit(FileExists(FinalPath));
    end;
    Result := True;
  except
    Result := False;
  end;
end;

function ReadTileBlob(const ACacheDir, AKey: string;
  out AEmitFrames, ABinCount: Integer; out AValues: TTileBlobArray): Boolean;
var
  Path: AnsiString;
  Fs: TFileStream;
  Magic: array[0..3] of AnsiChar;
  Ver, KLen, Ef, Bc: LongWord;
  KeyBytes: AnsiString;
  N: Int64;
begin
  Result := False;
  AEmitFrames := 0;
  ABinCount := 0;
  AValues := nil;

  Path := IncludeTrailingPathDelimiter(ACacheDir) + TileBlobFileName(AKey);
  if not FileExists(Path) then
    Exit;

  try
    Fs := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      if Fs.Read(Magic, 4) <> 4 then Exit;
      if (Magic[0] <> 'S') or (Magic[1] <> 'T') or (Magic[2] <> 'B') or (Magic[3] <> '1') then Exit;
      if Fs.Read(Ver, 4) <> 4 then Exit;
      if Ver <> BLOB_VERSION then Exit;
      if Fs.Read(KLen, 4) <> 4 then Exit;
      if KLen > MAX_KEY_BYTES then Exit;
      SetLength(KeyBytes, KLen);
      if (KLen > 0) and (LongWord(Fs.Read(KeyBytes[1], KLen)) <> KLen) then Exit;
      if KeyBytes <> AnsiString(AKey) then Exit; { collision / stale -> miss }
      if Fs.Read(Ef, 4) <> 4 then Exit;
      if Fs.Read(Bc, 4) <> 4 then Exit;
      if (Ef = 0) or (Bc = 0) then Exit;
      N := Int64(Ef) * Int64(Bc);
      if N > (Fs.Size - Fs.Position) div SizeOf(Single) then Exit; { truncated }
      SetLength(AValues, N);
      if Fs.Read(AValues[0], N * SizeOf(Single)) <> N * SizeOf(Single) then
      begin
        AValues := nil;
        Exit;
      end;
      AEmitFrames := Ef;
      ABinCount := Bc;
      Result := True;
    finally
      Fs.Free;
    end;
  except
    Result := False;
    AValues := nil;
  end;
end;

end.
