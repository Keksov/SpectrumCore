unit SpectrumCoreWavMap;
{
  wav-memory-map WMM1.1 (F-0138, WMM-D1/WMM-D5): a WAV file mapped into memory, read-only.

  Why: an analysis used to hold its channel as a private Single copy of the whole track
  (WavLoadChannel: 254 MB for the 25-minute Forest render), one copy per solo set — the worker
  grew by that much with every graph (T-05, 2026-12-05). A mapped view costs no private memory:
  the pages are the file's, the system drops and re-reads them instead of swapping.

  Contract:
    - the header is parsed by the real WavOpen (same chunk walk, same format rules), so a file is
      mapped exactly as WavLoadChannel would have read it; the sample count is clamped to the whole
      frames the file actually holds, as WavLoadChannel's read loop does;
    - the file is opened GENERIC_READ with FILE_SHARE_READ | FILE_SHARE_DELETE through the ...W
      API: the host may still unlink it (cache pruning) while an analysis reads the view;
    - one mapping per file, refcounted: both channels and every analysis of the file share it;
      the view is unmapped when the last holder releases it.

  Only WAVs whose frames are densely packed (BlockAlign = channels x sample size) are mapped; any
  other file returns nil from WavMapAcquire and the caller reads it the old way.

  WMM-D5: the OS calls live only here. SpectrumCore is built for win64 only; elsewhere
  WAV_MAP_AVAILABLE is False at compile time and WavMapAcquire always returns nil.
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils, SpectrumCoreWavReader;

const
{$IFDEF MSWINDOWS}
  WAV_MAP_AVAILABLE = True;
{$ELSE}
  WAV_MAP_AVAILABLE = False;
  {$NOTE SpectrumCoreWavMap: no memory map on this OS - analyses keep a private copy of the channel (WMM-D5)}
{$ENDIF}

type
  PWavMap = ^TWavMap;
  TWavMap = record
    Key: string;          { normalized path: one mapping per file }
    Info: TWavInfo;       { SampleCount = whole frames present in the file }
    Data: PByte;          { first byte of the data payload inside the view }
    DataBytes: Int64;     { Info.SampleCount * Info.BytesPerFrame }
    SampleBytes: Integer; { bytes of one sample of one channel (2 or 4) }
    RefCount: Integer;
    FileHandle: THandle;
    MapHandle: THandle;
    View: Pointer;
  end;

{ A reference to APath's mapping, mapping the file on first use. nil when the file is not a WAV
  this unit maps (not RIFF/WAVE, unsupported format, frames not densely packed, no audio data) —
  the caller reads it through the decoder instead. Raises EWavError when the file is a mappable
  WAV but the system refuses to open or map it. }
function WavMapAcquire(const APath: string): PWavMap;
{ Give back one reference; the last one unmaps the view and closes the file. }
procedure WavMapRelease(AMap: PWavMap);
{ WMM1.2: one more reference to a mapping already held (a patch overlay reads the same view). }
procedure WavMapAddRef(AMap: PWavMap);
{ Bytes of audio data in the views held right now, each file counted once. }
function WavMappedBytes: Int64;
{ Number of files mapped right now. }
function WavMapCount: Integer;

implementation

{$IFDEF MSWINDOWS}
uses
  Windows;
{$ENDIF}

var
  GMaps: array of PWavMap;

function MapKey(const APath: string): string;
begin
  Result := ExpandFileName(APath);
{$IFDEF MSWINDOWS}
  Result := LowerCase(Result);
{$ENDIF}
end;

function MapIndex(const AKey: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(GMaps) do
    if GMaps[I]^.Key = AKey then
      Exit(I);
  Result := -1;
end;

{ The header as WavLoadChannel sees it; False when the file is not a WAV WavOpen accepts. }
function ReadHeader(const APath: string; out AInfo: TWavInfo): Boolean;
var
  F: File;
begin
  FillChar(AInfo, SizeOf(AInfo), 0);
  FillChar(F, SizeOf(F), 0);
  TFileRec(F).Mode := fmClosed;
  try
    try
      Result := WavOpen(APath, F, AInfo);
    except
      on EWavError do
        Result := False;
      on EInOutError do
        Result := False;
    end;
  finally
    if TFileRec(F).Mode <> fmClosed then
      CloseFile(F);
  end;
end;

{$IFDEF MSWINDOWS}
function MapFile(const APath, AKey: string; const AInfo: TWavInfo): PWavMap;
var
  FileH, MapH: THandle;
  View: Pointer;
  SizeLow, SizeHigh: DWORD;
  FileSize, Available, Frames: Int64;
  SampleBytes: Integer;
begin
  Result := nil;
  if AInfo.Format = wfPCM16 then
    SampleBytes := 2
  else
    SampleBytes := 4;
  { WavReadFrames reads a batch as channels x samples packed back to back; a padded frame would
    be read differently there than at its own offset here. Leave such a file to the decoder. }
  if (AInfo.Channels <= 0) or (AInfo.BytesPerFrame <> AInfo.Channels * SampleBytes) then
    Exit;
  if AInfo.DataOffset < 0 then
    Exit;

  FileH := CreateFileW(PWideChar(UnicodeString(APath)), GENERIC_READ,
    FILE_SHARE_READ or FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if FileH = INVALID_HANDLE_VALUE then
    raise EWavError.CreateFmt('WavMap: cannot open %s (error %d)', [APath, GetLastError]);
  MapH := 0;
  View := nil;
  try
    SizeLow := GetFileSize(FileH, @SizeHigh);
    if (SizeLow = INVALID_FILE_SIZE) and (GetLastError <> NO_ERROR) then
      raise EWavError.CreateFmt('WavMap: cannot size %s (error %d)', [APath, GetLastError]);
    FileSize := (Int64(SizeHigh) shl 32) or SizeLow;
    Available := FileSize - AInfo.DataOffset;
    if Available < 0 then
      Available := 0;
    Frames := Available div AInfo.BytesPerFrame;
    if Frames > AInfo.SampleCount then
      Frames := AInfo.SampleCount;
    if Frames <= 0 then
    begin
      { Nothing to map (an empty file cannot be mapped at all): the decoder reports it. }
      CloseHandle(FileH);
      Exit;
    end;
    MapH := CreateFileMappingW(FileH, nil, PAGE_READONLY, 0, 0, nil);
    if MapH = 0 then
      raise EWavError.CreateFmt('WavMap: cannot map %s (error %d)', [APath, GetLastError]);
    View := MapViewOfFile(MapH, FILE_MAP_READ, 0, 0, 0);
    if View = nil then
      raise EWavError.CreateFmt('WavMap: cannot view %s (error %d)', [APath, GetLastError]);
  except
    if View <> nil then
      UnmapViewOfFile(View);
    if MapH <> 0 then
      CloseHandle(MapH);
    CloseHandle(FileH);
    raise;
  end;

  New(Result);
  Result^.Key := AKey;
  Result^.Info := AInfo;
  Result^.Info.SampleCount := Frames;
  Result^.Data := PByte(View) + AInfo.DataOffset;
  Result^.DataBytes := Frames * AInfo.BytesPerFrame;
  Result^.SampleBytes := SampleBytes;
  Result^.RefCount := 1;
  Result^.FileHandle := FileH;
  Result^.MapHandle := MapH;
  Result^.View := View;
end;

procedure UnmapFile(AMap: PWavMap);
begin
  UnmapViewOfFile(AMap^.View);
  CloseHandle(AMap^.MapHandle);
  CloseHandle(AMap^.FileHandle);
end;
{$ENDIF}

function WavMapAcquire(const APath: string): PWavMap;
var
  Key: string;
  Idx: Integer;
  Info: TWavInfo;
begin
  Result := nil;
  if not WAV_MAP_AVAILABLE then
    Exit;
  Key := MapKey(APath);
  Idx := MapIndex(Key);
  if Idx >= 0 then
  begin
    Inc(GMaps[Idx]^.RefCount);
    Exit(GMaps[Idx]);
  end;
  if not ReadHeader(APath, Info) then
    Exit;
{$IFDEF MSWINDOWS}
  Result := MapFile(APath, Key, Info);
{$ENDIF}
  if Result <> nil then
  begin
    SetLength(GMaps, Length(GMaps) + 1);
    GMaps[High(GMaps)] := Result;
  end;
end;

procedure WavMapRelease(AMap: PWavMap);
var
  Idx, J: Integer;
begin
  if AMap = nil then
    Exit;
  Dec(AMap^.RefCount);
  if AMap^.RefCount > 0 then
    Exit;
  Idx := -1;
  for J := 0 to High(GMaps) do
    if GMaps[J] = AMap then
    begin
      Idx := J;
      Break;
    end;
  if Idx >= 0 then
  begin
    for J := Idx to High(GMaps) - 1 do
      GMaps[J] := GMaps[J + 1];
    SetLength(GMaps, Length(GMaps) - 1);
  end;
{$IFDEF MSWINDOWS}
  UnmapFile(AMap);
{$ENDIF}
  Dispose(AMap);
end;

procedure WavMapAddRef(AMap: PWavMap);
begin
  if AMap <> nil then
    Inc(AMap^.RefCount);
end;

function WavMappedBytes: Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(GMaps) do
    Inc(Result, GMaps[I]^.DataBytes);
end;

function WavMapCount: Integer;
begin
  Result := Length(GMaps);
end;

end.
