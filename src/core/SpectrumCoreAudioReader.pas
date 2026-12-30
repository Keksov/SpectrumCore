unit SpectrumCoreAudioReader;
{
  Unified audio input for SpectrumCore (worker-audio-formats plan, WA1.1).

  Returns one mono channel as a GetMem'd PSingle array, mirroring
  SpectrumCoreWavReader.WavLoadChannel exactly (same TWavInfo + count contract),
  so the analysis core and the worker can swap WavLoadChannel -> AudioLoadChannel
  with no behavioural change for WAV.

  Dispatch:
    - WAV (RIFF/RF64)        -> SpectrumCoreWavReader (dependency-free, exact, no DLL)
    - flac / ogg(vorbis)     -> libsndfile  via uos_libsndfile
    - mp3                    -> libmpg123   via uos_mpg123   (decoded to float32)
    - opus                   -> libopusfile via uos_opusfile (always 48 kHz output)

  Empirically (WA1.1 probe): the vendored LibSndFile-64.dll decodes flac (0x17xxxx)
  and ogg/vorbis (0x20xxxx) but NOT mp3 or ogg/opus, hence the per-format split.

  Runtime: libsndfile is loaded dynamically (sf_Load); the win64 DLL must sit beside
  the host exe (the worker / test build copies it). The WAV path needs no DLL.
  On Linux and macOS the decoders are the system's (packages): see LibraryFile.

  Paths (F-0164): a path is a string in the program's own code page (UTF-8 in the worker, the
  system's in the one-shot CLI). On Windows libsndfile gets it as UTF-16 (sf_wchar_open), because
  its sf_open reads bytes in the system code page only; libopusfile's op_open_file always reads
  UTF-8 (F-0170). Characters outside the system's code page never reach the one-shot CLI at all.
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils, SpectrumCoreWavReader;

type
  TAudioFormatKind = (afkWav, afkSndfile, afkMp3, afkOpus, afkUnknown);

  EAudioError = class(Exception);

{ Detect the input format by content (magic bytes) with an extension fallback. }
function DetectAudioFormat(const APath: string): TAudioFormatKind;

{ Extract a single channel as a PSingle array (caller must FreeMem result).
  Mirrors WavLoadChannel: fills AInfo (SampleRate/Channels/SampleCount/Format) and
  ASampleCount (frames actually produced). Reads the whole file into memory. }
function AudioLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;

implementation

uses
  Math, ctypes, {$IFDEF MSWINDOWS}DynLibs,{$ENDIF} uos_libsndfile, uos_mpg123, uos_opusfile;

const
{$IFDEF UNIX}
  NO_LIBRARY = 'audio: could not load %s (install its package: ./bootstrap.sh of the workspace names it)';
{$ELSE}
  NO_LIBRARY = 'audio: could not load %s (place it beside the exe)';
{$ENDIF}

{$IFDEF UNIX}
{ Beside the program, then Homebrew (dyld does not look there by a bare name), then the system search. }
function LibraryFile(const AName: string): string;
{$IFDEF DARWIN}
const
  SYSTEM_DIRS: array[0..1] of string = ('/opt/homebrew/lib/', '/usr/local/lib/');
var
  Dir: string;
{$ENDIF}
begin
  Result := ExtractFilePath(ParamStr(0)) + AName;
  if FileExists(Result) then
    Exit;
{$IFDEF DARWIN}
  for Dir in SYSTEM_DIRS do
  begin
    Result := Dir + AName;
    if FileExists(Result) then
      Exit;
  end;
{$ENDIF}
  Result := AName;
end;

function SNDFILE_DLL: string;
begin
  Result := LibraryFile(libsf);
end;

function MPG123_DLL: string;
begin
  Result := LibraryFile(libmp);
end;

function OPUS_DLL: string;
begin
  Result := LibraryFile(libop);
end;
{$ENDIF}

const
{$IFDEF MSWINDOWS}
  SNDFILE_DLL = 'LibSndFile-64.dll';
  MPG123_DLL  = 'LibMpg123-64.dll';
  OPUS_DLL    = 'LibOpusFile-64.dll';
{$ENDIF}
  OPUS_RATE   = 48000;  { libopusfile always decodes to 48 kHz }

var
  GSndfileLoaded: Boolean = False;
  GMpg123Ready:   Boolean = False;
  GOpusLoaded:    Boolean = False;

{$IFDEF MSWINDOWS}
{ SCA-D5: not in bindings/uos (extracted by a script, not edited by hand), so it is bound here. }
var
  sf_wchar_open: function(APath: PWideChar; AMode: cint; AInfo: PSF_INFO): TSNDFILE_HANDLE; cdecl = nil;
{$ENDIF}

function EnsureSndfile: Boolean;
begin
  if not GSndfileLoaded then
  begin
    GSndfileLoaded := sf_Load(SNDFILE_DLL);
{$IFDEF MSWINDOWS}
    if GSndfileLoaded then
    begin
      Pointer(sf_wchar_open) := GetProcedureAddress(sf_Handle, 'sf_wchar_open');
      if sf_wchar_open = nil then
      begin
        GSndfileLoaded := False;
        raise EAudioError.CreateFmt('audio: %s has no sf_wchar_open', [SNDFILE_DLL]);
      end;
    end;
{$ENDIF}
  end;
  Result := GSndfileLoaded;
end;

function OpenSndfile(const APath: string; var AInfo: TSF_INFO): TSNDFILE_HANDLE;
begin
{$IFDEF MSWINDOWS}
  Result := sf_wchar_open(PWideChar(UnicodeString(APath)), SFM_READ, @AInfo);
{$ELSE}
  Result := sf_open(APath, SFM_READ, AInfo);
{$ENDIF}
end;

function ReadMagic(const APath: string; out AMagic: array of Byte; ACount: Integer): Integer;
var
  F: File;
  Got: Integer;
begin
  Result := 0;
  AssignFile(F, APath);
  FileMode := 0;
  {$I-} Reset(F, 1); {$I+}
  if IOResult <> 0 then
    Exit;
  BlockRead(F, AMagic[0], ACount, Got);
  CloseFile(F);
  Result := Got;
end;

function HasTag(const ABuf: array of Byte; ALen: Integer; const ATag: string): Boolean;
var
  i, j: Integer;
  Match: Boolean;
begin
  Result := False;
  for i := 0 to ALen - Length(ATag) do
  begin
    Match := True;
    for j := 1 to Length(ATag) do
      if ABuf[i + j - 1] <> Byte(ATag[j]) then
      begin
        Match := False;
        Break;
      end;
    if Match then
      Exit(True);
  end;
end;

function DetectAudioFormat(const APath: string): TAudioFormatKind;
var
  Buf: array[0..63] of Byte;
  Got: Integer;
  Ext: string;
begin
  Got := ReadMagic(APath, Buf, SizeOf(Buf));
  if Got >= 4 then
  begin
    { RIFF / RF64 -> WAV }
    if ((Buf[0] = Ord('R')) and (Buf[1] = Ord('I')) and (Buf[2] = Ord('F')) and (Buf[3] = Ord('F')))
    or ((Buf[0] = Ord('R')) and (Buf[1] = Ord('F')) and (Buf[2] = Ord('6')) and (Buf[3] = Ord('4'))) then
      Exit(afkWav);
    { fLaC -> flac (libsndfile) }
    if (Buf[0] = Ord('f')) and (Buf[1] = Ord('L')) and (Buf[2] = Ord('a')) and (Buf[3] = Ord('C')) then
      Exit(afkSndfile);
    { OggS -> ogg container: Opus if it carries OpusHead, else vorbis (libsndfile) }
    if (Buf[0] = Ord('O')) and (Buf[1] = Ord('g')) and (Buf[2] = Ord('g')) and (Buf[3] = Ord('S')) then
    begin
      if HasTag(Buf, Got, 'OpusHead') then
        Exit(afkOpus)
      else
        Exit(afkSndfile);
    end;
    { ID3 tag or MPEG frame sync -> mp3 }
    if (Buf[0] = Ord('I')) and (Buf[1] = Ord('D')) and (Buf[2] = Ord('3')) then
      Exit(afkMp3);
    if (Buf[0] = $FF) and ((Buf[1] and $E0) = $E0) then
      Exit(afkMp3);
  end;

  { Extension fallback }
  Ext := LowerCase(ExtractFileExt(APath));
  if Ext = '.wav' then Exit(afkWav);
  if (Ext = '.flac') or (Ext = '.ogg') or (Ext = '.oga') then Exit(afkSndfile);
  if Ext = '.mp3' then Exit(afkMp3);
  if Ext = '.opus' then Exit(afkOpus);
  Result := afkUnknown;
end;

function SndfileLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
const
  FRAME_BATCH = 4096;
var
  Info: TSF_INFO;
  H: TSNDFILE_HANDLE;
  Buf: array of cfloat;
  Out_: PSingle;
  Total: Int64;
  Got: Tuos_count_t;
  i: Integer;
begin
  Result := nil;
  if not EnsureSndfile then
    raise EAudioError.CreateFmt(NO_LIBRARY, [SNDFILE_DLL]);

  FillChar(Info, SizeOf(Info), 0);
  H := OpenSndfile(APath, Info);
  if H = nil then
    raise EAudioError.CreateFmt('audio: libsndfile could not open %s', [APath]);
  try
    if (AChannelIdx < 0) or (AChannelIdx >= Info.channels) then
      raise EAudioError.CreateFmt('audio: channel %d out of range (file has %d)',
        [AChannelIdx, Info.channels]);

    FillChar(AInfo, SizeOf(AInfo), 0);
    AInfo.SampleRate    := LongWord(Info.samplerate);
    AInfo.Channels      := Info.channels;
    AInfo.SampleCount   := Int64(Info.frames);
    AInfo.Format        := wfFloat32;
    AInfo.BytesPerFrame := Info.channels * SizeOf(Single);
    AInfo.DataOffset    := 0;

    if Info.frames <= 0 then
    begin
      ASampleCount := 0;
      Result := GetMem(SizeOf(Single)); { non-nil, empty }
      Exit;
    end;

    Out_ := GetMem(Int64(Info.frames) * SizeOf(Single));
    SetLength(Buf, FRAME_BATCH * Info.channels);

    Total := 0;
    repeat
      Got := sf_readf_float(H, @Buf[0], FRAME_BATCH);
      if Got <= 0 then
        Break;
      for i := 0 to Integer(Got) - 1 do
        (Out_ + Total + i)^ := Single(Buf[i * Info.channels + AChannelIdx]);
      Inc(Total, Got);
    until Total >= Int64(Info.frames);

    ASampleCount := Total;
    Result := Out_;
  finally
    sf_close(H);
  end;
end;

{ SF11.7: decode ALL channels of a libsndfile input in a single pass into one PSingle
  buffer per channel (caller owns each). Same decode cost as SndfileLoadChannel but
  keeps every channel, so a stereo file is decoded once instead of once per channel. }
type
  TChannelBuffers = array of PSingle;

function SndfileLoadAllChannels(const APath: string;
  out AInfo: TWavInfo; out ASampleCount: Int64): TChannelBuffers;
const
  FRAME_BATCH = 4096;
var
  Info: TSF_INFO;
  H: TSNDFILE_HANDLE;
  Buf: array of cfloat;
  Total: Int64;
  Got: Tuos_count_t;
  i, c, N: Integer;
begin
  Result := nil;
  if not EnsureSndfile then
    raise EAudioError.CreateFmt(NO_LIBRARY, [SNDFILE_DLL]);

  FillChar(Info, SizeOf(Info), 0);
  H := OpenSndfile(APath, Info);
  if H = nil then
    raise EAudioError.CreateFmt('audio: libsndfile could not open %s', [APath]);
  try
    N := Info.channels;
    if N < 1 then
      raise EAudioError.CreateFmt('audio: %s has no channels', [APath]);

    FillChar(AInfo, SizeOf(AInfo), 0);
    AInfo.SampleRate    := LongWord(Info.samplerate);
    AInfo.Channels      := N;
    AInfo.SampleCount   := Int64(Info.frames);
    AInfo.Format        := wfFloat32;
    AInfo.BytesPerFrame := N * SizeOf(Single);
    AInfo.DataOffset    := 0;

    SetLength(Result, N);
    if Info.frames <= 0 then
    begin
      ASampleCount := 0;
      for c := 0 to N - 1 do
        Result[c] := GetMem(SizeOf(Single)); { non-nil, empty }
      Exit;
    end;

    for c := 0 to N - 1 do
      Result[c] := GetMem(Int64(Info.frames) * SizeOf(Single));
    SetLength(Buf, FRAME_BATCH * N);

    Total := 0;
    repeat
      Got := sf_readf_float(H, @Buf[0], FRAME_BATCH);
      if Got <= 0 then
        Break;
      for i := 0 to Integer(Got) - 1 do
        for c := 0 to N - 1 do
          (Result[c] + Total + i)^ := Single(Buf[i * N + c]);
      Inc(Total, Got);
    until Total >= Int64(Info.frames);

    ASampleCount := Total;
  finally
    sf_close(H);
  end;
end;

{ SF11.7: 1-file shared-decode cache. A stereo file's two channel opens arrive
  back-to-back (serial stdio); the first decodes all channels and stashes the siblings
  here, the second takes its channel from the cache -> the FLAC is decoded once. Peak
  memory is unchanged (each analysis keeps its channel anyway); only the not-yet-taken
  sibling buffers are held transiently, bounded to one file, freed on the next miss. }
var
  GDecodeCachePath:  string = '';
  GDecodeCacheBufs:  TChannelBuffers = nil;
  GDecodeCacheInfo:  TWavInfo;
  GDecodeCacheCount: Int64 = 0;

procedure FreeDecodeCache;
var
  i: Integer;
begin
  for i := 0 to High(GDecodeCacheBufs) do
    if GDecodeCacheBufs[i] <> nil then
      FreeMem(GDecodeCacheBufs[i]);
  GDecodeCacheBufs := nil;
  GDecodeCachePath := '';
  GDecodeCacheCount := 0;
end;

function DecodeCacheAllTaken: Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to High(GDecodeCacheBufs) do
    if GDecodeCacheBufs[i] <> nil then
      Exit(False);
end;

function SndfileLoadChannelCached(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
begin
  { Cache hit for this file + a channel not yet taken -> transfer ownership out. }
  if (GDecodeCachePath = APath) and (AChannelIdx >= 0) and
     (AChannelIdx <= High(GDecodeCacheBufs)) and (GDecodeCacheBufs[AChannelIdx] <> nil) then
  begin
    Result := GDecodeCacheBufs[AChannelIdx];
    GDecodeCacheBufs[AChannelIdx] := nil;
    AInfo := GDecodeCacheInfo;
    ASampleCount := GDecodeCacheCount;
    if DecodeCacheAllTaken then
      FreeDecodeCache;
    Exit;
  end;

  { Miss: drop any previous cache, decode all channels once, take the requested one. }
  FreeDecodeCache;
  GDecodeCacheBufs := SndfileLoadAllChannels(APath, GDecodeCacheInfo, GDecodeCacheCount);
  GDecodeCachePath := APath;
  if (AChannelIdx < 0) or (AChannelIdx > High(GDecodeCacheBufs)) then
  begin
    FreeDecodeCache;
    raise EAudioError.CreateFmt('audio: channel %d out of range', [AChannelIdx]);
  end;
  Result := GDecodeCacheBufs[AChannelIdx];
  GDecodeCacheBufs[AChannelIdx] := nil;
  AInfo := GDecodeCacheInfo;
  ASampleCount := GDecodeCacheCount;
  if DecodeCacheAllTaken then
    FreeDecodeCache;
end;

function EnsureMpg123: Boolean;
begin
  if not GMpg123Ready then
  begin
    if not mp_IsLoaded then
      if not mp_load(MPG123_DLL) then
        Exit(False);
    if mpg123_init() <> MPG123_OK then
      Exit(False);
    GMpg123Ready := True;
  end;
  Result := True;
end;

{$IFDEF UNIX}
{ The rate is a C long, 64 bits here. The binding (extracted by a script, not edited by hand) gives it 32, and
  mpg123_getformat writes over the neighbour variable: "mpg123_format (float32) failed" on Linux. }
type
  TMpg123GetFormat = function(AHandle: Tmpg123_handle; var ARate: clong; var AChannels, AEncoding: cint): cint; cdecl;
  TMpg123Format = function(AHandle: Tmpg123_handle; ARate: clong; AChannels, AEncodings: cint): cint; cdecl;

function mpg123_getformat(AHandle: Tmpg123_handle; out ARate: Cardinal; out AChannels, AEncoding: Integer): Integer;
var
  Rate: clong;
begin
  Rate := 0;
  AChannels := 0;
  AEncoding := 0;
  Result := TMpg123GetFormat(uos_mpg123.mpg123_getformat)(AHandle, Rate, AChannels, AEncoding);
  ARate := Cardinal(Rate);
end;

function mpg123_format(AHandle: Tmpg123_handle; ARate: Cardinal; AChannels, AEncodings: Integer): Integer;
begin
  Result := TMpg123Format(uos_mpg123.mpg123_format)(AHandle, ARate, AChannels, AEncodings);
end;
{$ENDIF}

{ mp3 via libmpg123: decode the whole file to float32 at native rate, extract one channel. }
function Mp3LoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
const
  READ_FRAMES = 4096;
var
  Err: Integer;
  MH: Tmpg123_handle;
  Rate: Cardinal;
  Channels, Encoding: Integer;
  ReadBuf: array of cfloat;
  Done: size_t;
  Rc, FramesGot, i, BytesPerFrame: Integer;
  Accum: array of Single;
  Total, Capacity: Int64;
begin
  Result := nil;
  if not EnsureMpg123 then
    raise EAudioError.CreateFmt(NO_LIBRARY, [MPG123_DLL]);

  Err := 0;
  MH := mpg123_new(nil, Err);
  if MH = nil then
    raise EAudioError.Create('audio: mpg123_new failed');
  try
    { force float32 output (libmpg123 defaults to signed-16) }
    mpg123_param(MH, MPG123_ADD_FLAGS, MPG123_FORCE_FLOAT, 0.0);
    if mpg123_open(MH, PChar(APath)) <> MPG123_OK then
      raise EAudioError.CreateFmt('audio: mpg123_open failed for %s', [APath]);
    if mpg123_getformat(MH, Rate, Channels, Encoding) <> MPG123_OK then
      raise EAudioError.Create('audio: mpg123_getformat failed');
    { lock output to float32 at native rate/channels }
    mpg123_format_none(MH);
    if mpg123_format(MH, Rate, Channels, MPG123_ENC_FLOAT_32) <> MPG123_OK then
      raise EAudioError.Create('audio: mpg123_format (float32) failed');

    if (AChannelIdx < 0) or (AChannelIdx >= Channels) then
      raise EAudioError.CreateFmt('audio: channel %d out of range (file has %d)', [AChannelIdx, Channels]);

    BytesPerFrame := Channels * SizeOf(Single);
    SetLength(ReadBuf, READ_FRAMES * Channels);
    Total := 0;
    Capacity := 0;
    repeat
      Done := 0;
      Rc := mpg123_read(MH, @ReadBuf[0], READ_FRAMES * Channels * SizeOf(Single), Done);
      FramesGot := Integer(Done) div BytesPerFrame;
      if FramesGot > 0 then
      begin
        if Total + FramesGot > Capacity then
        begin
          Capacity := (Total + FramesGot) * 2 + READ_FRAMES;
          SetLength(Accum, Capacity);
        end;
        for i := 0 to FramesGot - 1 do
          Accum[Total + i] := Single(ReadBuf[i * Channels + AChannelIdx]);
        Inc(Total, FramesGot);
      end;
    until (Rc = MPG123_DONE)
       or ((Rc <> MPG123_OK) and (Rc <> MPG123_NEW_FORMAT))
       or (FramesGot = 0);

    FillChar(AInfo, SizeOf(AInfo), 0);
    AInfo.SampleRate    := Rate;
    AInfo.Channels      := Channels;
    AInfo.SampleCount   := Total;
    AInfo.Format        := wfFloat32;
    AInfo.BytesPerFrame := BytesPerFrame;
    AInfo.DataOffset    := 0;

    Result := GetMem((Total + 1) * SizeOf(Single));
    if Total > 0 then
      Move(Accum[0], Result^, Total * SizeOf(Single));
    ASampleCount := Total;
  finally
    mpg123_close(MH);
    mpg123_delete(MH);
  end;
end;

function EnsureOpus: Boolean;
begin
  if not GOpusLoaded then
    GOpusLoaded := of_load(OPUS_DLL);
  Result := GOpusLoaded;
end;

{ opus via libopusfile: decode the whole file to float32 (always 48 kHz), extract one channel. }
function OpusLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
const
  READ_FRAMES = 5760;  { 120 ms at 48 kHz, libopusfile's recommended chunk }
var
  Err: cint;
  OF_: TOpusFile;
  Utf8Path: UTF8String;
  Channels: cint;
  Buf: array of cfloat;
  Got, i: cint;
  Accum: array of Single;
  Total, Capacity: Int64;
begin
  Result := nil;
  if not EnsureOpus then
    raise EAudioError.CreateFmt(NO_LIBRARY, [OPUS_DLL]);

  Err := 0;
  { Its Windows build decodes the name as UTF-8 itself; in the worker APath already is (SST-D8). }
  Utf8Path := UTF8Encode(UnicodeString(APath));
  OF_ := op_open_file(PAnsiChar(Utf8Path), Err);
  if (OF_ = nil) or (Err <> 0) then
    raise EAudioError.CreateFmt('audio: op_open_file failed for %s (err %d)', [APath, Err]);
  try
    Channels := op_channel_count(OF_, nil);
    if (AChannelIdx < 0) or (AChannelIdx >= Channels) then
      raise EAudioError.CreateFmt('audio: channel %d out of range (file has %d)', [AChannelIdx, Channels]);

    SetLength(Buf, READ_FRAMES * Channels);
    Total := 0;
    Capacity := 0;
    repeat
      Got := op_read_float(OF_, @Buf[0], Length(Buf), nil);  { samples per channel }
      if Got > 0 then
      begin
        if Total + Got > Capacity then
        begin
          Capacity := (Total + Got) * 2 + READ_FRAMES;
          SetLength(Accum, Capacity);
        end;
        for i := 0 to Got - 1 do
          Accum[Total + i] := Single(Buf[i * Channels + AChannelIdx]);
        Inc(Total, Got);
      end;
    until Got <= 0;
    if Got < 0 then
      raise EAudioError.CreateFmt('audio: op_read_float error %d', [Got]);

    FillChar(AInfo, SizeOf(AInfo), 0);
    AInfo.SampleRate    := OPUS_RATE;
    AInfo.Channels      := Channels;
    AInfo.SampleCount   := Total;
    AInfo.Format        := wfFloat32;
    AInfo.BytesPerFrame := Channels * SizeOf(Single);
    AInfo.DataOffset    := 0;

    Result := GetMem((Total + 1) * SizeOf(Single));
    if Total > 0 then
      Move(Accum[0], Result^, Total * SizeOf(Single));
    ASampleCount := Total;
  finally
    op_free(OF_);
  end;
end;

function AudioLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
var
  Kind: TAudioFormatKind;
begin
  Kind := DetectAudioFormat(APath);
  case Kind of
    afkWav:
      Result := WavLoadChannel(APath, AChannelIdx, AInfo, ASampleCount);
    afkSndfile:
      { SF11.7: shared-decode cache so a stereo flac/ogg is decoded once, not per channel. }
      Result := SndfileLoadChannelCached(APath, AChannelIdx, AInfo, ASampleCount);
    afkMp3:
      Result := Mp3LoadChannel(APath, AChannelIdx, AInfo, ASampleCount);
    afkOpus:
      Result := OpusLoadChannel(APath, AChannelIdx, AInfo, ASampleCount);
  else
    raise EAudioError.CreateFmt('audio: unrecognized format for %s', [APath]);
  end;
end;

initialization
  { The C decoder DLLs (mpg123/opusfile/libsndfile) assume IEEE-default masked FP
    exceptions; FPC unmasks Invalid/Overflow/ZeroDivide by default, which makes
    their float synthesis trip EInvalidOp. Mask them so decoding behaves like C. }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide,
    exOverflow, exUnderflow, exPrecision]);

finalization
  FreeDecodeCache;  { SF11.7: release any stashed sibling-channel buffers on unload }

end.
