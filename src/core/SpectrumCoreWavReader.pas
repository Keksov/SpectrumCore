unit SpectrumCoreWavReader;
{
  Minimal RIFF/WAV PCM reader for SpectrumCore.

  Supports:
    - 16-bit integer PCM (WAVE_FORMAT_PCM, wBitsPerSample=16)
    - 32-bit float PCM   (WAVE_FORMAT_IEEE_FLOAT, wBitsPerSample=32)
    - Mono and stereo; multi-channel supported (any channel extractable)
    - Standard RIFF and RF64 containers (RF64 for files > 4 GB: ds64 chunk)

  Not supported:
    - Compressed formats (ADPCM, a-law, etc.) — exit code 3
    - Embedded ID3/LIST tags do not affect decoding (chunk scanner skips them)
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils;

type
  TWavFormat = (wfPCM16, wfFloat32);

  TWavInfo = record
    SampleRate:  LongWord;   { Hz }
    Channels:    Integer;
    SampleCount: Int64;      { per channel }
    Format:      TWavFormat;
    DataOffset:  Int64;      { byte offset to start of 'data' chunk payload }
    BytesPerFrame: Integer;  { all channels, one sample time }
  end;

  EWavError = class(Exception);

{ Open and parse WAV header. Returns TWavInfo describing the audio data.
  Raises EWavError on format problems; False when the file has no data chunk.
  AFile is open only when the result is True: on False and on any exception it is already closed
  (F-0166), and the caller must not close it again. }
function WavOpen(const APath: string; out AFile: File; out AInfo: TWavInfo): Boolean;

{ Read up to ACount interleaved frames from current position into ABuffer
  (single-precision float, all channels). Returns frames actually read. }
function WavReadFrames(var AFile: File; const AInfo: TWavInfo;
  ABuffer: PSingle; ACount: Integer): Integer;

{ Extract a single channel as PSingle array (caller must FreeMem result).
  Reads the entire audio file into memory. }
function WavLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;

implementation

const
  RIFF_MAGIC   = $46464952; { 'RIFF' LE }
  RF64_MAGIC   = $34364652; { 'RF64' LE }
  WAVE_MAGIC   = $45564157; { 'WAVE' LE }
  FMT_CHUNK    = $20746D66; { 'fmt ' LE }
  DS64_CHUNK   = $34367364; { 'ds64' LE }
  DATA_CHUNK   = $61746164; { 'data' LE }
  WFORMAT_PCM  = $0001;
  WFORMAT_FLOAT= $0003;
  WFORMAT_EXT  = $FFFE;     { WAVE_FORMAT_EXTENSIBLE — check SubFormat }

type
  TChunkHeader = packed record
    Id:   LongWord;
    Size: LongWord;
  end;

  TWaveFmtChunk = packed record
    AudioFormat:   Word;
    NumChannels:   Word;
    SampleRate:    LongWord;
    ByteRate:      LongWord;
    BlockAlign:    Word;
    BitsPerSample: Word;
  end;

procedure ReadExact(var F: File; var Buf; Count: Integer);
var
  Got: Integer;
begin
  BlockRead(F, Buf, Count, Got);
  if Got <> Count then
    raise EWavError.Create('WavReader: unexpected end of file');
end;

{ The chunk walk of WavOpen over a file just opened; True leaves it at the start of the data. }
function ReadWavHeader(var AFile: File; out AInfo: TWavInfo): Boolean;
var
  ChHdr:      TChunkHeader;
  RiffId:     LongWord;
  WaveId:     LongWord;
  RiffSize:   LongWord;
  Fmt:        TWaveFmtChunk;
  FmtSize:    LongWord;
  ChunkEnd:   Int64;
  DataSize64: Int64;
  IsRF64:     Boolean;
  ExtCode:    Word;
  SubFmt:     array[0..15] of Byte;  { GUID }
  RiffSz:     Int64;
  ValidBits:  Word;
  ChanMask:   LongWord;
  Got:        LongWord;
begin
  Result := False;
  FillChar(AInfo, SizeOf(AInfo), 0);

  ReadExact(AFile, RiffId, 4);
  IsRF64 := (RiffId = RF64_MAGIC);
  if (RiffId <> RIFF_MAGIC) and not IsRF64 then
    raise EWavError.Create('WavReader: not a RIFF/RF64 file');

  ReadExact(AFile, RiffSize, 4);   { RIFF chunk size (may be $FFFFFFFF for RF64) }
  ReadExact(AFile, WaveId, 4);
  if WaveId <> WAVE_MAGIC then
    raise EWavError.Create('WavReader: not a WAVE file');

  DataSize64  := -1;
  AInfo.DataOffset := -1;

  { Walk chunks }
  while not Eof(AFile) do
  begin
    BlockRead(AFile, ChHdr, SizeOf(ChHdr), Got);
    if Got < SizeOf(ChHdr) then
      Break;

    ChunkEnd := FilePos(AFile) + ChHdr.Size;
    if (ChHdr.Size and 1) <> 0 then
      Inc(ChunkEnd);  { chunks are word-aligned }

    case ChHdr.Id of
      DS64_CHUNK:
        begin
          { RF64 size extension: [riffSz:u64][dataSz:u64][sampleCount:u64][tableLen:u32]...}
          ReadExact(AFile, RiffSz, 8);
          ReadExact(AFile, DataSize64, 8);
          { skip rest of ds64 }
          Seek(AFile, ChunkEnd);
        end;
      FMT_CHUNK:
        begin
          FmtSize := ChHdr.Size;
          if FmtSize < 16 then
            raise EWavError.Create('WavReader: fmt chunk too small');
          ReadExact(AFile, Fmt, SizeOf(Fmt));
          Dec(FmtSize, SizeOf(Fmt));

          { Handle EXTENSIBLE: read cbSize(2) + validBits(2) + channelMask(4) + subFmt(16) }
          if Fmt.AudioFormat = WFORMAT_EXT then
          begin
            if FmtSize < 2 then
              raise EWavError.Create('WavReader: EXTENSIBLE fmt missing cbSize');
            ReadExact(AFile, ExtCode, 2); Dec(FmtSize, 2); { cbSize }
            if ExtCode >= 22 then
            begin
              ReadExact(AFile, ValidBits, 2); Dec(FmtSize, 2);
              ReadExact(AFile, ChanMask, 4);  Dec(FmtSize, 4);
              ReadExact(AFile, SubFmt, 16);   Dec(FmtSize, 16);
              { SubFmt GUID: first 2 bytes = actual format code }
              Fmt.AudioFormat := SubFmt[0] or (Word(SubFmt[1]) shl 8);
            end;
          end;

          { Determine TWavFormat }
          case Fmt.AudioFormat of
            WFORMAT_PCM:
              begin
                if Fmt.BitsPerSample <> 16 then
                  raise EWavError.CreateFmt(
                    'WavReader: PCM %d-bit not supported (only 16-bit)', [Fmt.BitsPerSample]);
                AInfo.Format := wfPCM16;
              end;
            WFORMAT_FLOAT:
              begin
                if Fmt.BitsPerSample <> 32 then
                  raise EWavError.CreateFmt(
                    'WavReader: float %d-bit not supported (only 32-bit)', [Fmt.BitsPerSample]);
                AInfo.Format := wfFloat32;
              end;
          else
            raise EWavError.CreateFmt(
              'WavReader: unsupported audio format 0x%x', [Fmt.AudioFormat]);
          end;

          AInfo.SampleRate       := Fmt.SampleRate;
          AInfo.Channels         := Fmt.NumChannels;
          AInfo.BytesPerFrame    := Fmt.BlockAlign;
          Seek(AFile, ChunkEnd);
        end;
      DATA_CHUNK:
        begin
          AInfo.DataOffset := FilePos(AFile);
          if DataSize64 >= 0 then
            AInfo.SampleCount := DataSize64 div AInfo.BytesPerFrame
          else
            AInfo.SampleCount := Int64(ChHdr.Size) div AInfo.BytesPerFrame;
          { Leave file positioned at data start }
          Result := True;
          Exit;
        end;
    else
      { Unknown chunk — skip }
      Seek(AFile, ChunkEnd);
    end;
  end;
end;

function WavOpen(const APath: string; out AFile: File; out AInfo: TWavInfo): Boolean;
begin
  AssignFile(AFile, APath);
  FileMode := 0;
  Reset(AFile, 1);
  Result := False;
  try
    Result := ReadWavHeader(AFile, AInfo);
  finally
    { F-0166 (SCA-D9): a refused file must not stay open — the worker lives on, and the file could
      not be renamed or replaced until it exited. }
    if not Result then
      CloseFile(AFile);
  end;
end;

function WavReadFrames(var AFile: File; const AInfo: TWavInfo;
  ABuffer: PSingle; ACount: Integer): Integer;
var
  BufSize: Integer;
  RawBuf:  array of Byte;
  Got, i:  Integer;
  S16Ptr:  PSmallInt;
  F32Ptr:  PSingle;
begin
  BufSize := ACount * AInfo.BytesPerFrame;
  SetLength(RawBuf, BufSize);
  BlockRead(AFile, RawBuf[0], BufSize, Got);
  Result := Got div AInfo.BytesPerFrame;

  case AInfo.Format of
    wfPCM16:
      begin
        S16Ptr := @RawBuf[0];
        for i := 0 to Result * AInfo.Channels - 1 do
        begin
          ABuffer[i] := S16Ptr[i] * Single(1.0 / 32768.0);
        end;
      end;
    wfFloat32:
      begin
        F32Ptr := @RawBuf[0];
        Move(F32Ptr^, ABuffer^, Result * AInfo.Channels * SizeOf(Single));
      end;
  end;
end;

function WavLoadChannel(const APath: string; AChannelIdx: Integer;
  out AInfo: TWavInfo; out ASampleCount: Int64): PSingle;
var
  F:       File;
  Frame:   array of Single;
  Out_:    PSingle;
  Total:   Int64;
  Read_:   Integer;
  ReadBatch: Integer;
  i:       Integer;
const
  FRAME_BATCH = 4096;
begin
  Result := nil;
  if not WavOpen(APath, F, AInfo) then
    raise EWavError.Create('WavReader: could not locate data chunk');

  Out_ := nil;
  try
    if (AChannelIdx < 0) or (AChannelIdx >= AInfo.Channels) then
      raise EWavError.CreateFmt('WavReader: channel %d out of range (file has %d)',
        [AChannelIdx, AInfo.Channels]);

    ASampleCount := AInfo.SampleCount;
    Out_ := GetMem(ASampleCount * SizeOf(Single));
    SetLength(Frame, FRAME_BATCH * AInfo.Channels);

    Total := 0;
    while Total < ASampleCount do
    begin
      ReadBatch := FRAME_BATCH;
      if Total + ReadBatch > ASampleCount then
        ReadBatch := Integer(ASampleCount - Total);
      Read_ := WavReadFrames(F, AInfo, @Frame[0], ReadBatch);
      if Read_ <= 0 then Break;

      for i := 0 to Read_ - 1 do
        (Out_ + Total + i)^ := Frame[i * AInfo.Channels + AChannelIdx];

      Inc(Total, Read_);
    end;

    ASampleCount := Total;
    Result := Out_;
    Out_ := nil; { the caller's now }
  finally
    if Out_ <> nil then
      FreeMem(Out_);
    CloseFile(F);
  end;
end;

end.
