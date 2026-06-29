unit SpectrumCoreAudioReader;
{
  Unified audio input for SpectrumCore (worker-audio-formats plan, WA1.1).

  Returns one mono channel as a GetMem'd PSingle array, mirroring
  SpectrumCoreWavReader.WavLoadChannel exactly (same TWavInfo + count contract),
  so the analysis core and the worker can swap WavLoadChannel -> AudioLoadChannel
  with no behavioural change for WAV.

  Dispatch:
    - WAV (RIFF/RF64)        -> SpectrumCoreWavReader (dependency-free, exact, no DLL)
    - flac / ogg(vorbis)     -> libsndfile via the uos binding (uos_libsndfile)
    - mp3 / opus             -> NOT yet wired here (mpg123 / opusfile land in WA1.3);
                                AudioLoadChannel raises EAudioError for now.

  Empirically (WA1.1 probe): the vendored LibSndFile-64.dll decodes flac (0x17xxxx)
  and ogg/vorbis (0x20xxxx) but NOT mp3 or ogg/opus, hence the per-format split.

  Runtime: libsndfile is loaded dynamically (sf_Load); the win64 DLL must sit beside
  the host exe (the worker / test build copies it). The WAV path needs no DLL.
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
  ctypes, uos_libsndfile;

const
  SNDFILE_DLL = 'LibSndFile-64.dll';

var
  GSndfileLoaded: Boolean = False;

function EnsureSndfile: Boolean;
begin
  if not GSndfileLoaded then
    GSndfileLoaded := sf_Load(SNDFILE_DLL);
  Result := GSndfileLoaded;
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
    raise EAudioError.CreateFmt('audio: could not load %s (place it beside the exe)', [SNDFILE_DLL]);

  FillChar(Info, SizeOf(Info), 0);
  H := sf_open(APath, SFM_READ, Info);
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
      Result := SndfileLoadChannel(APath, AChannelIdx, AInfo, ASampleCount);
    afkMp3:
      raise EAudioError.Create('audio: mp3 decode is not wired yet (mpg123 lands in WA1.3)');
    afkOpus:
      raise EAudioError.Create('audio: opus decode is not wired yet (opusfile lands in WA1.3)');
  else
    raise EAudioError.CreateFmt('audio: unrecognized format for %s', [APath]);
  end;
end;

end.
