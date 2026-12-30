program SpectrumCoreWavMapTests;
{
  wav-memory-map WMM1.1 (F-0138, QA-I115) locks.

  1. Samples. WAVs synthesized in a temp folder — PCM16 mono with an odd frame count, PCM16
     stereo, float32 stereo (with a NaN, -0 and a denormal), chunks before fmt and an odd-sized
     chunk with its pad byte before data, WAVE_FORMAT_EXTENSIBLE PCM16 (3 channels) and float32, a
     data chunk that declares more than the file holds and ends on a partial frame — every channel
     read through the mapping (whole, and through TSampleBlockReader windows) is bit-for-bit the
     channel WavLoadChannel decodes. Files the mapping must leave to the decoder (padded frames,
     24-bit, flac) come back unmapped from OpenSampleSource and still decode.
  2. Registry. Two channels and two spellings of one path share one mapping; mappedBytes counts
     the file once; the last release unmaps; a mapped file can be deleted and is still read.
  3. Analysis. For the repo fixtures, an analysis reading the mapped WAV equals the one reading
     the decoded copy bit for bit in every data mode (magnitude, phase, uphase, pitch,
     reassignment): EnsureRange, EnsureColumns, EnsureColumnsMaxPooled, ComputePeaks. WMM1.2: a patch
     of a mapped analysis is an overlay: its spectrum is the full open of the patched WAV in every
     copy-on-write case, private memory grows by the patch; the overlay matches an array model.
     F-0163: the pitch (EAC) values are computed on demand — equal to a serial TPitchEac pass bit for
     bit, and a patch reaches them, in the base and in an analysis of the same samples with another
     window. F-0165: reassignment gathers a tone's energy into one bin with every window of the
     enumeration (rect and dolph excepted: no worse than the plain mode). SSC1.2: a reassignment
     analysis holds the samples and no table of plain magnitudes; its point and area queries give the
     magnitudes of the plain mode bit for bit, its tiles never compute them, and a patch is refused.
     F-0171: its peaks are the plain mode's bit for bit — the waveform is drawn from the samples.
     SWS2.1: the threaded pass equals the serial one it replaced (kept here) bit for bit at any number
     of threads and any block; an error of a thread reaches the caller and leaves nothing behind.
  4. Optional: argv[2] — a large WAV (a copy of the Forest render): every sample of every channel
     compared, mapped against WavLoadChannel.

  Without a memory map (WAV_MAP_AVAILABLE is False: Linux, macOS) an analysis keeps a private copy of
  the channel: there the values are checked the same, and what only a mapping has is skipped by name.

  Usage: SpectrumCoreWavMapTests <fixturesDir> [bigWav]
  Exit 0 = all passed; 1 = a failure; 2 = usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, Classes, Math,
  SpectrumCoreWavReader, SpectrumCoreWavMap, SpectrumCoreSampleSource,
  SpectrumCoreAnalysisConfig, SpectrumCoreFftwAnalysis, SpectrumCorePitchEac, SpectrumCoreFftw3f;

var
  Pass: Integer = 0;
  Fail: Integer = 0;
  Skipped: Integer = 0;
  FixturesDir: string;
  TempDir: string;

procedure Ok(const AName: string; ACond: Boolean);
begin
  if ACond then
  begin
    Inc(Pass);
    WriteLn('  ok:   ', AName);
  end
  else
  begin
    Inc(Fail);
    WriteLn('  FAIL: ', AName);
  end;
end;

{ True when the check that follows makes sense here: it is about the mapping itself. }
function HasMapping(const AName: string): Boolean;
begin
  Result := WAV_MAP_AVAILABLE;
  if Result then
    Exit;
  Inc(Skipped);
  WriteLn('  skip: ', AName, ' (no memory map on this system)');
end;

procedure OkMapping(const AName: string; ACond: Boolean);
begin
  if HasMapping(AName) then
    Ok(AName, ACond);
end;

function SameBits(A, B: Single): Boolean; inline;
begin
  Result := PLongWord(@A)^ = PLongWord(@B)^;
end;

{ ---------- WAV synthesis ---------- }

type
  TWavSpec = record
    FormatTag: Word;        { 1 PCM, 3 float }
    Extensible: Boolean;
    Channels: Integer;
    SampleRate: LongWord;
    Bits: Integer;
    BlockAlignOverride: Integer;  { 0 = channels * bits/8 }
    ChunksBeforeFmt: Boolean;     { LIST (odd, padded) before fmt }
    OddChunkBeforeData: Boolean;  { an odd-sized chunk + pad byte between fmt and data }
    DeclaredDataExtra: Integer;   { data chunk declares this many bytes more than written }
  end;

procedure WriteU32(S: TStream; V: LongWord);
begin
  S.WriteBuffer(V, 4);
end;

procedure WriteU16(S: TStream; V: Word);
begin
  S.WriteBuffer(V, 2);
end;

procedure WriteTag(S: TStream; const ATag: string);
begin
  S.WriteBuffer(ATag[1], 4);
end;

procedure WriteChunk(S: TStream; const ATag: string; ASize: Integer; AFill: Byte);
var
  I: Integer;
  B: Byte;
begin
  WriteTag(S, ATag);
  WriteU32(S, ASize);
  B := AFill;
  for I := 0 to ASize - 1 do
    S.WriteBuffer(B, 1);
  if (ASize and 1) <> 0 then
  begin
    B := 0;
    S.WriteBuffer(B, 1);
  end;
end;

{ Writes a WAV whose data payload is exactly AData (ADataBytes bytes). }
procedure WriteWav(const APath: string; const ASpec: TWavSpec; AData: Pointer; ADataBytes: Integer);
var
  S: TFileStream;
  BlockAlign, FmtSize: Integer;
  Guid: array[0..15] of Byte;
  I: Integer;
begin
  BlockAlign := ASpec.BlockAlignOverride;
  if BlockAlign = 0 then
    BlockAlign := ASpec.Channels * (ASpec.Bits div 8);
  S := TFileStream.Create(APath, fmCreate);
  try
    WriteTag(S, 'RIFF');
    WriteU32(S, 0); { RIFF size: WavOpen ignores it }
    WriteTag(S, 'WAVE');
    if ASpec.ChunksBeforeFmt then
      WriteChunk(S, 'LIST', 7, Ord('L'));
    if ASpec.Extensible then
      FmtSize := 40
    else
      FmtSize := 16;
    WriteTag(S, 'fmt ');
    WriteU32(S, FmtSize);
    if ASpec.Extensible then
      WriteU16(S, $FFFE)
    else
      WriteU16(S, ASpec.FormatTag);
    WriteU16(S, ASpec.Channels);
    WriteU32(S, ASpec.SampleRate);
    WriteU32(S, ASpec.SampleRate * LongWord(BlockAlign));
    WriteU16(S, BlockAlign);
    WriteU16(S, ASpec.Bits);
    if ASpec.Extensible then
    begin
      WriteU16(S, 22);            { cbSize }
      WriteU16(S, ASpec.Bits);    { valid bits }
      WriteU32(S, 0);             { channel mask }
      FillChar(Guid, SizeOf(Guid), 0);
      Guid[0] := Lo(ASpec.FormatTag);
      Guid[1] := Hi(ASpec.FormatTag);
      for I := 2 to 15 do
        Guid[I] := I; { the rest of the KSDATAFORMAT GUID does not matter to WavOpen }
      S.WriteBuffer(Guid, 16);
    end;
    if ASpec.OddChunkBeforeData then
      WriteChunk(S, 'junk', 5, Ord('j'));
    WriteTag(S, 'data');
    WriteU32(S, ADataBytes + ASpec.DeclaredDataExtra);
    if ADataBytes > 0 then
      S.WriteBuffer(AData^, ADataBytes);
  finally
    S.Free;
  end;
end;

function Spec(AFormatTag: Word; AChannels, ABits: Integer): TWavSpec;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.FormatTag := AFormatTag;
  Result.Channels := AChannels;
  Result.Bits := ABits;
  Result.SampleRate := 44100;
end;

{ Deterministic PCM16 payload, with the extremes in it. }
function Pcm16Payload(AFrames, AChannels: Integer; ASeed: LongWord): TBytes;
var
  I: Integer;
  P: PSmallInt;
  X: LongWord;
begin
  SetLength(Result, AFrames * AChannels * 2);
  P := PSmallInt(@Result[0]);
  X := ASeed;
  for I := 0 to AFrames * AChannels - 1 do
  begin
    X := X * 1664525 + 1013904223;
    P[I] := SmallInt(X shr 16);
  end;
  P[0] := -32768;
  if AFrames * AChannels > 1 then
    P[1] := 32767;
end;

function Float32Payload(AFrames, AChannels: Integer; ASeed: LongWord): TBytes;
var
  I: Integer;
  P: PSingle;
  W: PLongWord;
  X: LongWord;
begin
  SetLength(Result, AFrames * AChannels * 4);
  P := PSingle(@Result[0]);
  W := PLongWord(@Result[0]);
  X := ASeed;
  for I := 0 to AFrames * AChannels - 1 do
  begin
    X := X * 1664525 + 1013904223;
    P[I] := (Integer(X shr 8) - (1 shl 23)) / (1 shl 23);
  end;
  W[0] := $7FC01234;  { a NaN with a payload }
  W[1] := $80000000;  { -0 }
  W[2] := $00000001;  { the smallest denormal }
end;

{ ---------- 1. samples ---------- }

procedure CompareChannelBits(const AName, APath: string; AChannel: Integer);
var
  Info: TWavInfo;
  Count: Int64;
  Ref: PSingle;
  Map: PWavMap;
  Src: TMappedSampleSource;
  Got: array of Single;
  Reader: TSampleBlockReader;
  W: PSingle;
  I, Diff, K, Len: Integer;
  Pos: Int64;
  X: LongWord;
begin
  Ref := WavLoadChannel(APath, AChannel, Info, Count);
  try
    Map := WavMapAcquire(APath);
    OkMapping(AName + ': maps', Map <> nil);
    if Map = nil then
      Exit;
    Src := TMappedSampleSource.Create(Map, AChannel);
    try
      Ok(Format('%s ch%d: sample count %d = WavLoadChannel %d', [AName, AChannel, Src.SampleCount, Count]),
        Src.SampleCount = Count);
      Ok(AName + ': rate and channels', (Src.Info.SampleRate = Info.SampleRate) and
        (Src.Info.Channels = Info.Channels) and (Src.Info.Format = Info.Format));
      if Src.SampleCount <> Count then
        Exit;
      SetLength(Got, Count);
      if Count > 0 then
        Src.Read(0, Count, @Got[0]);
      Diff := 0;
      for I := 0 to Count - 1 do
        if not SameBits(Got[I], Ref[I]) then
          Inc(Diff);
      Ok(Format('%s ch%d: whole channel bitwise (%d samples, %d differ)', [AName, AChannel, Count, Diff]),
        Diff = 0);

      { Windows through a reader: random starts/lengths, sequential and jumping, with read-ahead. }
      Reader := TSampleBlockReader.Create(Src, 97);
      try
        Diff := 0;
        X := 12345 + LongWord(AChannel);
        Pos := 0;
        for K := 0 to 400 do
        begin
          X := X * 1664525 + 1013904223;
          Len := 1 + Integer(X shr 8) mod 300;
          if Len > Count then
            Len := Count;
          if (K mod 3) = 0 then
            Pos := Int64(X shr 4) mod (Count - Len + 1)
          else
          begin
            Pos := Pos + Integer(X shr 20) mod 64;
            if Pos + Len > Count then
              Pos := 0;
          end;
          W := Reader.Window(Pos, Len, Pos + Len + Integer(X shr 12) mod 500);
          for I := 0 to Len - 1 do
            if not SameBits(W[I], Ref[Pos + I]) then
              Inc(Diff);
        end;
        Ok(Format('%s ch%d: 401 reader windows bitwise (%d differ)', [AName, AChannel, Diff]), Diff = 0);
      finally
        Reader.Free;
      end;
    finally
      Src.Free; { releases the map }
    end;
  finally
    FreeMem(Ref);
  end;
end;

procedure CompareFile(const AName, APath: string);
var
  F: File;
  Info: TWavInfo;
  C: Integer;
begin
  WavOpen(APath, F, Info);
  CloseFile(F);
  for C := 0 to Info.Channels - 1 do
    CompareChannelBits(AName, APath, C);
  Ok(AName + ': nothing left mapped', WavMapCount = 0);
end;

procedure TestSamples;
var
  S: TWavSpec;
  D: TBytes;
  P: string;
begin
  WriteLn('-- samples: mapped vs WavLoadChannel --');
  S := Spec(1, 1, 16);
  D := Pcm16Payload(1001, 1, 1);
  P := TempDir + 'pcm16_mono_odd.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('pcm16 mono, 1001 frames', P);

  S := Spec(1, 2, 16);
  D := Pcm16Payload(4097, 2, 2);
  P := TempDir + 'pcm16_stereo.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('pcm16 stereo', P);

  S := Spec(3, 2, 32);
  D := Float32Payload(3001, 2, 3);
  P := TempDir + 'float32_stereo.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('float32 stereo (NaN, -0, denormal)', P);

  S := Spec(1, 2, 16);
  S.ChunksBeforeFmt := True;
  S.OddChunkBeforeData := True;
  D := Pcm16Payload(2049, 2, 4);
  P := TempDir + 'pcm16_chunks.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('pcm16, LIST before fmt + odd chunk before data', P);

  S := Spec(1, 3, 16);
  S.Extensible := True;
  D := Pcm16Payload(1500, 3, 5);
  P := TempDir + 'ext_pcm16_3ch.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('EXTENSIBLE pcm16, 3 channels', P);

  S := Spec(3, 2, 32);
  S.Extensible := True;
  S.OddChunkBeforeData := True;
  D := Float32Payload(1777, 2, 6);
  P := TempDir + 'ext_float32.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('EXTENSIBLE float32 + odd chunk', P);

  { data declares 1000 bytes more than the file holds, and the file ends one byte into a frame }
  S := Spec(1, 2, 16);
  S.DeclaredDataExtra := 1000;
  D := Pcm16Payload(3333, 2, 7);
  SetLength(D, Length(D) + 1);
  D[High(D)] := $5A;
  P := TempDir + 'pcm16_truncated.wav';
  WriteWav(P, S, @D[0], Length(D));
  CompareFile('pcm16, data longer than the file, partial last frame', P);
end;

procedure TestNotMapped;
var
  S: TWavSpec;
  D: TBytes;
  P: string;
  Src: TSampleSource;
  Info: TWavInfo;
  Count: Int64;
  Ref: PSingle;
  Raised: Boolean;
begin
  WriteLn('-- files left to the decoder --');
  { 16-bit mono with 4-byte frames: WavReadFrames reads it packed, an offset read would not }
  S := Spec(1, 1, 16);
  S.BlockAlignOverride := 4;
  D := Pcm16Payload(1000, 2, 8);
  P := TempDir + 'padded.wav';
  WriteWav(P, S, @D[0], Length(D));
  Ok('padded frames: not mapped', WavMapAcquire(P) = nil);
  Src := OpenSampleSource(P, 0, True);
  try
    Ref := WavLoadChannel(P, 0, Info, Count);
    try
      Ok('padded frames: decoded copy, same count', (not Src.IsMapped) and (Src.SampleCount = Count));
    finally
      FreeMem(Ref);
    end;
  finally
    Src.Free;
  end;

  S := Spec(1, 1, 24);
  D := Pcm16Payload(300, 1, 9);
  P := TempDir + 'pcm24.wav';
  WriteWav(P, S, @D[0], Length(D));
  Ok('24-bit: not mapped', WavMapAcquire(P) = nil);
  Raised := False;
  try
    OpenSampleSource(P, 0, True).Free;
  except
    on EWavError do
      Raised := True;
  end;
  Ok('24-bit: the decoder''s error, as before', Raised);

  Src := OpenSampleSource(FixturesDir + 'sine440_1s_mono_44k.flac', 0, True);
  try
    Ok('flac: decoded copy', (Src <> nil) and (not Src.IsMapped) and (Src.SampleCount > 0));
  finally
    Src.Free;
  end;

  Raised := False;
  try
    OpenSampleSource(FixturesDir + 'sine440_1s_mono_44k.wav', 1, True).Free;
  except
    on E: EWavError do
      Raised := Pos('out of range', E.Message) > 0;
  end;
  Ok('mapped: channel out of range raises as WavLoadChannel does', Raised);
  Ok('nothing left mapped', WavMapCount = 0);
end;

{ ---------- 2. registry ---------- }

procedure TestRegistry;
var
  S: TWavSpec;
  D: TBytes;
  P: string;
  A, B, C: TSampleSource;
  Before, After: array of Single;
  I, Diff: Integer;
begin
  WriteLn('-- registry --');
  if not HasMapping('the registry') then
    Exit;
  S := Spec(1, 2, 16);
  D := Pcm16Payload(5000, 2, 10);
  P := TempDir + 'shared.wav';
  WriteWav(P, S, @D[0], Length(D));
  A := OpenSampleSource(P, 0, True);
  B := OpenSampleSource(P, 1, True);
  C := OpenSampleSource(UpperCase(P), 0, True);
  try
    Ok('both channels mapped', A.IsMapped and B.IsMapped and C.IsMapped);
    Ok(Format('one mapping for two channels and two spellings (count %d)', [WavMapCount]), WavMapCount = 1);
    Ok(Format('mappedBytes = the data once (%d)', [WavMappedBytes]), WavMappedBytes = Length(D));
    Ok('a mapped source holds no private bytes', A.PrivateBytes + B.PrivateBytes = 0);
    C.Free;
    C := nil;
    A.Free;
    A := nil;
    Ok('still mapped while one holder is left', WavMapCount = 1);

    { WMM-D6 (worker side): the file can be deleted while mapped, and is still read. }
    SetLength(Before, 5000);
    SetLength(After, 5000);
    B.Read(0, 5000, @Before[0]);
    Ok('a mapped file can be deleted', DeleteFile(P));
    Ok('the name is gone', not FileExists(P));
    B.Read(0, 5000, @After[0]);
    Diff := 0;
    for I := 0 to 4999 do
      if not SameBits(Before[I], After[I]) then
        Inc(Diff);
    Ok(Format('reads after the delete are the same (%d differ)', [Diff]), Diff = 0);
  finally
    A.Free;
    B.Free;
    C.Free;
  end;
  Ok('the last release unmaps', (WavMapCount = 0) and (WavMappedBytes = 0));
end;

{ ---------- 3. analysis ---------- }

function Cfg(const APath: string; AMode: TAnalysisDataMode; AWindow, AHop, AZeroPad, AChannel: Integer): TSpectrumAnalysisConfig;
begin
  Result := DefaultSpectrumAnalysisConfig;
  Result.InputPath := APath;
  Result.WindowSize := AWindow;
  Result.HopSize := AHop;
  Result.ZeroPaddingFactor := AZeroPad;
  Result.ChannelIdx := AChannel;
  Result.DataMode := AMode;
end;

{ Counts cells where the two analyses differ, over frames [0, AFrames) — magnitude plus the mode's value. }
function CountMatrixDiff(A, B: TFftwAnalysis; AFrames: Integer): Integer;
var
  F, Bin: Integer;
begin
  Result := 0;
  for F := 0 to AFrames - 1 do
    for Bin := 0 to A.SpectrumSize - 1 do
    begin
      if not SameBits(A.DataValueAt(F, Bin), B.DataValueAt(F, Bin)) then
        Inc(Result);
      if (A.Config.DataMode <> admReassignment) and
         not SameBits(A.MagnitudeAt(F, Bin), B.MagnitudeAt(F, Bin)) then
        Inc(Result);
    end;
end;

function CountPeaksDiff(A, B: TFftwAnalysis; AStart, AEnd: Int64; ABuckets: Integer): Integer;
var
  MinA, MaxA, RmsA, MinB, MaxB, RmsB: TFftwSingleArray;
  I: Integer;
begin
  A.ComputePeaks(AStart, AEnd, ABuckets, MinA, MaxA, RmsA);
  B.ComputePeaks(AStart, AEnd, ABuckets, MinB, MaxB, RmsB);
  if Length(MinA) <> Length(MinB) then
    Exit(MaxInt);
  Result := 0;
  for I := 0 to High(MinA) do
    if not (SameBits(MinA[I], MinB[I]) and SameBits(MaxA[I], MaxB[I]) and SameBits(RmsA[I], RmsB[I])) then
      Inc(Result);
end;

const
  MODE_NAMES: array[TAnalysisDataMode] of string = ('magnitude', 'reassignment', 'phase', 'uphase', 'pitch');

procedure CompareAnalyses(const AFixture: string; AMode: TAnalysisDataMode; AZeroPad, AChannel: Integer);
var
  Copy, Mapped: TFftwAnalysis;
  Name: string;
  N, Cols: Integer;
begin
  Name := Format('%s ch%d %s zp%d', [AFixture, AChannel, MODE_NAMES[AMode], AZeroPad]);
  Copy := TFftwAnalysis.Create(Cfg(FixturesDir + AFixture, AMode, 2048, 512, AZeroPad, AChannel));
  Mapped := TFftwAnalysis.Create(Cfg(FixturesDir + AFixture, AMode, 2048, 512, AZeroPad, AChannel), '', True);
  try
    { SSC-D3: reassignment holds its samples as every other mode does }
    Ok(Name + ': copy unmapped, mapped mapped', (not Copy.IsMapped) and (Mapped.IsMapped = WAV_MAP_AVAILABLE));
    Ok(Name + ': same frames', (Copy.FrameCount = Mapped.FrameCount) and (Copy.SampleCount = Mapped.SampleCount));
    Copy.EnsureRange(0, Copy.FrameCount);
    Mapped.EnsureRange(0, Mapped.FrameCount);
    N := CountMatrixDiff(Copy, Mapped, Copy.FrameCount);
    Ok(Format('%s: EnsureRange all %d frames bitwise (%d differ)', [Name, Copy.FrameCount, N]), N = 0);
    if Copy.IsLazy then
    begin
      Cols := Copy.EnsureColumns(3, 5, 40);
      Mapped.EnsureColumns(3, 5, 40);
      N := CountMatrixDiff(Copy, Mapped, Cols);
      Ok(Format('%s: EnsureColumns stride 5 (%d cols, %d differ)', [Name, Cols, N]), N = 0);
      Cols := Copy.EnsureColumns(0, 1, 7);
      Mapped.EnsureColumns(0, 1, 7);
      N := CountMatrixDiff(Copy, Mapped, Cols);
      Ok(Format('%s: EnsureColumns stride 1 (%d cols, %d differ)', [Name, Cols, N]), N = 0);
      Cols := Copy.EnsureColumnsMaxPooled(1, 2, 30, 4);
      Mapped.EnsureColumnsMaxPooled(1, 2, 30, 4);
      N := CountMatrixDiff(Copy, Mapped, Cols);
      Ok(Format('%s: EnsureColumnsMaxPooled (%d cols, %d differ)', [Name, Cols, N]), N = 0);
      N := CountPeaksDiff(Copy, Mapped, 0, Copy.SampleCount, 500);
      Ok(Format('%s: peaks, 500 buckets (%d differ)', [Name, N]), N = 0);
      N := CountPeaksDiff(Copy, Mapped, 100, 20100, 70000);
      Ok(Format('%s: peaks, more buckets than samples (%d differ)', [Name, N]), N = 0);
      N := CountPeaksDiff(Copy, Mapped, 0, Copy.SampleCount, 1);
      Ok(Format('%s: peaks, one bucket over everything (%d differ)', [Name, N]), N = 0);
    end;
  finally
    Mapped.Free;
    Copy.Free;
  end;
end;

procedure TestAnalysisEquivalence;
var
  Mode: TAnalysisDataMode;
  Copy: TFftwAnalysis;
  Mapped: TFftwAnalysis;
  Before: Int64;
begin
  WriteLn('-- analysis: mapped vs copy --');
  for Mode := Low(TAnalysisDataMode) to High(TAnalysisDataMode) do
    CompareAnalyses('chirp_20_8000_3s.wav', Mode, 1, 0);
  CompareAnalyses('stereo_440_880_1s.wav', admMagnitude, 2, 0);
  CompareAnalyses('stereo_440_880_1s.wav', admMagnitude, 2, 1);
  CompareAnalyses('stereo_440_880_1s.wav', admPhase, 1, 1);
  CompareAnalyses('melodic_contour_pitch_eac_4s.wav', admPitchEAC, 1, 0);
  CompareAnalyses('transient_burst_reassignment_2s.wav', admReassignment, 2, 0);
  CompareAnalyses('impulse_train_2s.wav', admMagnitude, 4, 0);

  { decodedBytes = private copies only (WMM-D7) }
  Before := DecodedSamplesBytes;
  Mapped := TFftwAnalysis.Create(Cfg(FixturesDir + 'chirp_20_8000_3s.wav', admMagnitude, 2048, 512, 1, 0), '', True);
  try
    OkMapping(Format('a mapped analysis adds no decodedBytes (%d -> %d), mappedBytes %d',
      [Before, DecodedSamplesBytes, MappedSamplesBytes]),
      (DecodedSamplesBytes = Before) and (MappedSamplesBytes > 0));
    Copy := TFftwAnalysis.Create(Cfg(FixturesDir + 'chirp_20_8000_3s.wav', admMagnitude, 2048, 512, 1, 0));
    try
      OkMapping(Format('a copy analysis adds its channel (%d bytes)', [DecodedSamplesBytes - Before]),
        DecodedSamplesBytes - Before = Copy.SampleCount * SizeOf(Single));
    finally
      Copy.Free;
    end;
  finally
    Mapped.Free;
  end;
  Ok('analyses closed: nothing mapped, no copies', (WavMapCount = 0) and (DecodedSamplesBytes = Before));
end;

{ The WAV ASrc with AChunk (a PCM16 payload of the same layout) written over frames from AStartFrame. }
function SpliceWav(const ASrc, ADst: string; AStartFrame: Int64; const AChunk: TBytes): Boolean;
var
  M: TMemoryStream;
  F: File;
  Info: TWavInfo;
begin
  WavOpen(ASrc, F, Info);
  CloseFile(F);
  Result := Info.Format = wfPCM16;
  M := TMemoryStream.Create;
  try
    M.LoadFromFile(ASrc);
    M.Position := Info.DataOffset + AStartFrame * Info.BytesPerFrame;
    M.WriteBuffer(AChunk[0], Length(AChunk));
    M.SaveToFile(ADst);
  finally
    M.Free;
  end;
end;

function SpectrumDiff(A, B: TFftwAnalysis): Integer;
begin
  A.EnsureRange(0, A.FrameCount);
  B.EnsureRange(0, B.FrameCount);
  Result := CountMatrixDiff(A, B, A.FrameCount);
end;

{ WMM1.2 (WMM-D3): the patch of a mapped analysis is an overlay — its spectrum is the full open of the
  patched WAV, bit for bit, in every case of the copy-on-write; private memory grows by the patch. }
procedure TestPatch;
const
  CH = 1;
var
  Fixture, Chunk1, Chunk2, Truth1Path, Truth2Path: string;
  Info: TWavInfo;
  F: File;
  S: TWavSpec;
  D1, D2: TBytes;
  Sole, A, B, Old, Fresh, Truth1, Truth2, CopyA, CopyB: TFftwAnalysis;
  Before, Grown: Int64;
  N: Integer;

  function Open(const APath, AKey: string; AMap: Boolean): TFftwAnalysis;
  begin
    Result := TFftwAnalysis.Create(Cfg(APath, admMagnitude, 2048, 512, 1, CH), AKey, AMap);
  end;

begin
  WriteLn('-- patch of a mapped analysis: overlay (WMM1.2) --');
  Fixture := FixturesDir + 'stereo_440_880_1s.wav';
  WavOpen(Fixture, F, Info);
  CloseFile(F);
  S := Spec(1, Info.Channels, 16);
  S.SampleRate := Info.SampleRate;
  D1 := Pcm16Payload(4000, Info.Channels, 11);
  D2 := Pcm16Payload(3000, Info.Channels, 12);
  Chunk1 := TempDir + 'chunk1.wav';
  WriteWav(Chunk1, S, @D1[0], Length(D1));
  Chunk2 := TempDir + 'chunk2.wav';
  WriteWav(Chunk2, S, @D2[0], Length(D2));
  Truth1Path := TempDir + 'truth1.wav';
  Truth2Path := TempDir + 'truth2.wav';
  Ok('fixture is PCM16 (the patched WAV is spliced by bytes)', SpliceWav(Fixture, Truth1Path, 10000, D1));
  { the second patch overlaps the first: frames 12500..15500 over 10000..14000 }
  SpliceWav(Truth1Path, Truth2Path, 12500, D2);

  Before := DecodedSamplesBytes;
  Truth1 := Open(Truth1Path, '', False);
  Truth2 := Open(Truth2Path, '', False);
  Fresh := Open(Fixture, '', False);
  Before := DecodedSamplesBytes; { the three reference copies above are not part of the growth }
  try
    { 1. The sole holder (case 3): the mapping becomes an overlay in place. }
    Sole := Open(Fixture, ContentSamplesKey('s', CH), True);
    try
      Sole.PatchSamples(Chunk1, 10000, PatchSamplesKey('s2', CH));
      Grown := DecodedSamplesBytes - Before;
      OkMapping(Format('sole holder: still mapped, private memory +%d bytes (the patch: 4000 x 4 = 16000)', [Grown]),
        Sole.IsMapped and (Grown = 4000 * 4));
      N := SpectrumDiff(Sole, Truth1);
      Ok(Format('sole holder: spectrum = full open of the patched WAV (%d differ)', [N]), N = 0);
    finally
      Sole.Free;
    end;
    Ok('sole holder closed: its overlay and mapping are gone', (WavMapCount = 0) and (DecodedSamplesBytes = Before));

    { 2. Shared with other analyses of the old version (case 4): a new overlay on the same mapping. }
    A := Open(Fixture, ContentSamplesKey('t', CH), True);
    B := Open(Fixture, ContentSamplesKey('t', CH), True);
    Old := Open(Fixture, ContentSamplesKey('t', CH), True);
    try
      A.PatchSamples(Chunk1, 10000, PatchSamplesKey('t2', CH));
      Grown := DecodedSamplesBytes - Before;
      OkMapping(Format('shared: +%d bytes (the patch only), one mapping (%d)', [Grown, WavMapCount]),
        (Grown = 4000 * 4) and (WavMapCount = 1) and A.IsMapped);
      N := SpectrumDiff(A, Truth1);
      Ok(Format('shared: the patched analysis = full open of the patched WAV (%d differ)', [N]), N = 0);
      N := SpectrumDiff(B, Fresh);
      Ok(Format('shared: another analysis of the old version does not see the patch (%d differ)', [N]), N = 0);
      N := SpectrumDiff(B, A);
      Ok(Format('shared: control - the patch changes the spectrum (%d cells)', [N]), N > 0);

      { 3. The second analysis of the same new version (case 2): joins the overlay, no new memory. }
      B.PatchSamples(Chunk1, 10000, PatchSamplesKey('t2', CH));
      Grown := DecodedSamplesBytes - Before;
      Ok(Format('same version: B joins A''s overlay (+%d bytes, keys %s = %s)', [Grown, B.SamplesKey, A.SamplesKey]),
        ((Grown = 4000 * 4) or not WAV_MAP_AVAILABLE) and (B.SamplesKey = A.SamplesKey));
      N := SpectrumDiff(B, Truth1);
      Ok(Format('same version: B = full open of the patched WAV (%d differ)', [N]), N = 0);
      N := SpectrumDiff(Old, Fresh);
      Ok(Format('same version: the old version still unpatched (%d differ)', [N]), N = 0);

      { 4. A second, overlapping patch of a shared overlay (case 4 on an overlay): a clone with the
        merged stretch 10000..15500; B keeps the first version. }
      A.PatchSamples(Chunk2, 12500, PatchSamplesKey('t3', CH));
      Grown := DecodedSamplesBytes - Before;
      OkMapping(Format('second patch: +%d bytes (B''s overlay 16000 + A''s merged 5500 x 4 = 22000)', [Grown]),
        Grown = 16000 + 22000);
      N := SpectrumDiff(A, Truth2);
      Ok(Format('second patch: A = full open of the twice-patched WAV (%d differ)', [N]), N = 0);
      N := SpectrumDiff(B, Truth1);
      Ok(Format('second patch: B still the first version (%d differ)', [N]), N = 0);
      B.PatchSamples(Chunk2, 12500, PatchSamplesKey('t3', CH));
      Grown := DecodedSamplesBytes - Before;
      OkMapping(Format('second patch: B joins, the first version''s overlay is freed (+%d bytes)', [Grown]), Grown = 22000);
      { case 1: the same patch again, in place — the same bytes }
      B.PatchSamples(Chunk2, 12500, PatchSamplesKey('t3', CH));
      N := SpectrumDiff(B, Truth2) + SpectrumDiff(A, Truth2);
      Ok(Format('in place again: A and B = the twice-patched WAV (%d differ), +%d bytes', [N, DecodedSamplesBytes - Before]),
        (N = 0) and ((DecodedSamplesBytes - Before = 22000) or not WAV_MAP_AVAILABLE));
    finally
      Old.Free;
      B.Free;
      A.Free;
    end;
    Ok('all closed: nothing mapped, no overlay', (WavMapCount = 0) and (DecodedSamplesBytes = Before));

    { The old path is unchanged for a decoded copy (a user's file): case 4 copies the channel. }
    CopyA := Open(Fixture, ContentSamplesKey('c', CH), False);
    CopyB := Open(Fixture, ContentSamplesKey('c', CH), False);
    try
      Grown := DecodedSamplesBytes - Before;
      CopyA.PatchSamples(Chunk1, 10000, PatchSamplesKey('c2', CH));
      Grown := DecodedSamplesBytes - Before - Grown;
      N := SpectrumDiff(CopyA, Truth1);
      Ok(Format('decoded copy: case 4 still copies the channel (+%d = %d x 4), spectrum = patched WAV (%d differ)',
        [Grown, CopyA.SampleCount, N]), (Grown = CopyA.SampleCount * 4) and (N = 0) and not CopyA.IsMapped);
    finally
      CopyB.Free;
      CopyA.Free;
    end;
  finally
    Fresh.Free;
    Truth2.Free;
    Truth1.Free;
  end;
end;

{ F-0163 (SCA-D2, SCA-D3): the pitch values are computed for the requested frames, from the samples as
  they are now. Before, the constructor computed them for the whole file and a patch never reached them. }
procedure TestPitchOnDemand;
const
  WIN = 2048;
  SIB_WIN = 512;
  HOP = 512;
  PATCH_AT = 40000;
  PATCH_LEN = 30000;
var
  Fixture, Chunk, TruthPath: string;
  Info: TWavInfo;
  F: File;
  S: TWavSpec;
  D: TBytes;
  A, Sib, Truth, TruthSib, Fresh: TFftwAnalysis;
  Eac: TPitchEac;
  Reader: TSampleBlockReader;
  Src: TSampleSource;
  Row: array of Single;
  N, Fr, Bin, Cols: Integer;

  function Open(const APath, AKey: string; AWindow: Integer): TFftwAnalysis;
  begin
    Result := TFftwAnalysis.Create(Cfg(APath, admPitchEAC, AWindow, HOP, 1, 0), AKey, True);
  end;

begin
  WriteLn('-- pitch on demand (F-0163) --');
  Fixture := FixturesDir + 'melodic_contour_pitch_eac_4s.wav';
  WavOpen(Fixture, F, Info);
  CloseFile(F);
  S := Spec(1, Info.Channels, 16);
  S.SampleRate := Info.SampleRate;
  D := Pcm16Payload(PATCH_LEN, Info.Channels, 21);
  Chunk := TempDir + 'pitch_chunk.wav';
  WriteWav(Chunk, S, @D[0], Length(D));
  TruthPath := TempDir + 'pitch_truth.wav';
  Ok('pitch fixture is PCM16', SpliceWav(Fixture, TruthPath, PATCH_AT, D));

  Fresh := Open(Fixture, '', WIN);
  Truth := Open(TruthPath, '', WIN);
  TruthSib := Open(TruthPath, '', SIB_WIN);
  A := Open(Fixture, ContentSamplesKey('pitch', 0), WIN);
  Sib := Open(Fixture, ContentSamplesKey('pitch', 0), SIB_WIN);
  try
    { the reference: one serial pass of the algorithm over the file }
    Src := OpenSampleSource(Fixture, 0, True);
    Reader := TSampleBlockReader.Create(Src);
    Eac := TPitchEac.Create(WIN, Fresh.Config.WindowFunc);
    try
      SetLength(Row, Eac.HalfBins);
      Fresh.EnsureRange(0, Fresh.FrameCount);
      N := 0;
      for Fr := 0 to Fresh.FrameCount - 1 do
      begin
        Eac.ComputeFrame(Reader.Window(Int64(Fr) * HOP, WIN, Src.SampleCount), @Row[0]);
        for Bin := 0 to High(Row) do
          if not SameBits(Row[Bin], Fresh.PitchEacAt(Fr, Bin)) then
            Inc(N);
        if not SameBits(0.0, Fresh.PitchEacAt(Fr, Fresh.SpectrumSize - 1)) then
          Inc(N);
      end;
      Ok(Format('all %d frames = a serial EAC pass (%d differ)', [Fresh.FrameCount, N]), N = 0);
      { decimated columns: column c is frame 3 + 5c }
      Cols := Fresh.EnsureColumns(3, 5, 40);
      N := 0;
      for Fr := 0 to Cols - 1 do
      begin
        Eac.ComputeFrame(Reader.Window(Int64(3 + 5 * Fr) * HOP, WIN, Src.SampleCount), @Row[0]);
        for Bin := 0 to High(Row) do
          if not SameBits(Row[Bin], Fresh.PitchEacAt(Fr, Bin)) then
            Inc(N);
      end;
      Ok(Format('EnsureColumns: %d columns = their own frames (%d differ)', [Cols, N]), (Cols = 40) and (N = 0));
      Fresh.ClearRange;
    finally
      Eac.Free;
      Reader.Free;
      Src.Free;
    end;

    N := SpectrumDiff(A, Fresh);
    Ok(Format('before the patch: = the fresh open (%d differ)', [N]), N = 0);
    A.PatchSamples(Chunk, PATCH_AT, PatchSamplesKey('pitch2', 0));
    Sib.PatchSamples(Chunk, PATCH_AT, PatchSamplesKey('pitch2', 0));
    N := SpectrumDiff(A, Truth);
    Ok(Format('after the patch: = the full open of the patched WAV (%d differ)', [N]), N = 0);
    N := SpectrumDiff(Sib, TruthSib);
    Ok(Format('another window over the same samples: = the full open of the patched WAV (%d differ)', [N]), N = 0);
    A.EnsureRange(0, A.FrameCount);
    Fresh.EnsureRange(0, Fresh.FrameCount);
    N := 0;
    for Fr := 0 to A.FrameCount - 1 do
      for Bin := 0 to A.SpectrumSize - 1 do
        if not SameBits(A.PitchEacAt(Fr, Bin), Fresh.PitchEacAt(Fr, Bin)) then
          Inc(N);
    Ok(Format('control - the patch changes the pitch (%d cells)', [N]), N > 0);
  finally
    Sib.Free;
    A.Free;
    TruthSib.Free;
    Truth.Free;
    Fresh.Free;
  end;
end;

{ Median over the inner frames of the share of a frame's energy that sits in its strongest bin. }
function MainBinShare(const APath: string; AWindow: TAnalysisWindowFunc; AMode: TAnalysisDataMode): Double;
const
  EDGE = 8; { frames the reassignment in time can move energy out of }
var
  C: TSpectrumAnalysisConfig;
  A: TFftwAnalysis;
  Shares: array of Double;
  F, Bin, I, J: Integer;
  E, Peak, Sum, T: Double;
begin
  C := Cfg(APath, AMode, 2048, 512, 1, 0);
  C.WindowFunc := AWindow;
  A := TFftwAnalysis.Create(C);
  try
    A.EnsureRange(0, A.FrameCount);
    SetLength(Shares, A.FrameCount - 2 * EDGE);
    for F := 0 to High(Shares) do
    begin
      Peak := 0;
      Sum := 0;
      for Bin := 0 to A.SpectrumSize - 1 do
      begin
        E := Sqr(Double(A.DataValueAt(F + EDGE, Bin)));
        Sum := Sum + E;
        if E > Peak then
          Peak := E;
      end;
      if Sum > 0 then
        Shares[F] := Peak / Sum
      else
        Shares[F] := 0;
    end;
  finally
    A.Free;
  end;
  for I := 1 to High(Shares) do
  begin
    T := Shares[I];
    J := I - 1;
    while (J >= 0) and (Shares[J] > T) do
    begin
      Shares[J + 1] := Shares[J];
      Dec(J);
    end;
    Shares[J + 1] := T;
  end;
  Result := Shares[Length(Shares) div 2];
end;

{ F-0165 (SCA-D7, SCA-D8): the frequency correction works for every window of the enumeration — a tone
  between two bins ends up in one. rect and dolph have steps at the edges, where a derivative of the
  table says nothing: they must only be no worse than the plain mode.
  SCA-D12: the tables of cauchy and poisson are cut to zero by a step of 5-6 %, so the mirror (negative)
  frequency of a real tone leaks as far as the tone and pushes some bins to the neighbour, more or
  less by the phase of the frame. Measured over 24 phases: 93.7-100 %, median 98.4 and 98.3 %; for a
  tone without the mirror frequency 100 % at every phase. Hence 95 % of the median for these two. }
procedure TestReassignmentWindows;
const
  FRAMES = 44100;
  TONE_HZ = 100.3 * 44100.0 / 2048.0;
var
  S: TWavSpec;
  D: TBytes;
  P: PSmallInt;
  Path: string;
  W: TAnalysisWindowFunc;
  I: Integer;
  Plain, Reassigned, Least: Double;
begin
  WriteLn('-- reassignment: every window (F-0165) --');
  S := Spec(1, 1, 16);
  SetLength(D, FRAMES * 2);
  P := PSmallInt(@D[0]);
  for I := 0 to FRAMES - 1 do
    P[I] := Round(20000 * Sin(2.0 * Pi * TONE_HZ * I / S.SampleRate));
  Path := TempDir + 'between_bins.wav';
  WriteWav(Path, S, @D[0], Length(D));
  for W := Low(TAnalysisWindowFunc) to High(TAnalysisWindowFunc) do
  begin
    Plain := MainBinShare(Path, W, admMagnitude);
    Reassigned := MainBinShare(Path, W, admReassignment);
    if W in [awfRect, awfDolph] then
      Ok(Format('%s (edges are steps): %.1f%% -> %.1f%%, no worse', [AnalysisWindowFuncName(W), 100 * Plain, 100 * Reassigned]),
        Reassigned >= Plain - 0.001)
    else
    begin
      if W in [awfCauchy, awfPoisson] then
        Least := 0.95
      else
        Least := 0.99;
      Ok(Format('%s: %.1f%% -> %.1f%% of a frame in one bin (at least %.0f%%)',
        [AnalysisWindowFuncName(W), 100 * Plain, 100 * Reassigned, 100 * Least]), Reassigned >= Least);
    end;
  end;
end;

{ SSC1.2 (SSC-D2..D4): a reassignment analysis keeps one table, its own. The plain magnitudes of
  point-query and area-query are computed for the asked frames from the held samples. }
procedure TestReassignmentOnDemandMagnitudes;
const
  STEREO = 'stereo_440_880_1s.wav';
  BURST = 'transient_burst_reassignment_2s.wav';
var
  R, M, Joined: TFftwAnalysis;
  PR, PM: TFftwPointQuery;
  AR, AM: TFftwAreaQuery;
  Values: array of Single;
  Map: Boolean;
  Zp, F, Bin, N, Cells, NonZero: Integer;
  Heap: PtrUInt;
  Table, Grown, Before: Int64;
  Message, Key: string;

  function Open(const AFixture: string; AMode: TAnalysisDataMode; AZeroPad, AChannel: Integer; const AKey: string): TFftwAnalysis;
  begin
    Result := TFftwAnalysis.Create(Cfg(FixturesDir + AFixture, AMode, 2048, 512, AZeroPad, AChannel), AKey, Map);
  end;

begin
  WriteLn('-- reassignment: plain magnitudes on demand (SSC1.2) --');
  Before := DecodedSamplesBytes;
  for Map := False to True do
    for Zp := 1 to 2 do
    begin
      R := Open(BURST, admReassignment, Zp, 0, '');
      M := Open(BURST, admMagnitude, Zp, 0, '');
      try
        N := 0;
        Cells := 0;
        NonZero := 0;
        for F := 0 to R.FrameCount - 1 do
          for Bin := 0 to (R.SpectrumSize - 1) div 97 do
          begin
            PR := R.PointQuery(R.FrameTime(F), R.BinHz(Bin * 97));
            PM := M.PointQuery(M.FrameTime(F), M.BinHz(Bin * 97));
            Inc(Cells);
            if PM.Magnitude <> 0 then
              Inc(NonZero);
            if (PR.FrameIndex <> PM.FrameIndex) or (PR.BinIndex <> PM.BinIndex) or
               (not SameBits(PR.Magnitude, PM.Magnitude)) or (not SameBits(PR.Db, PM.Db)) or
               (not SameBits(PR.Normalized, PM.Normalized)) or
               (not SameBits(PR.Value, R.ReassignedMagnitudeAt(PR.FrameIndex, PR.BinIndex))) then
              Inc(N);
          end;
        Ok(Format('point-query, map %s, zp%d: %d points (%d not zero) = the plain mode bitwise (%d differ)',
          [BoolToStr(Map, True), Zp, Cells, NonZero, N]), (N = 0) and (NonZero > 0));
        AR := R.AreaQuery(0.2, 1.4, 100, 9000);
        AM := M.AreaQuery(0.2, 1.4, 100, 9000);
        Ok(Format('area-query, map %s, zp%d: %d cells, mean %g and max %g = the plain mode bitwise',
          [BoolToStr(Map, True), Zp, AR.CellCount, AR.MeanMagnitude, AR.MaxMagnitude]),
          (AR.CellCount = AM.CellCount) and (AR.MaxMagnitude > 0) and
          SameBits(AR.MeanMagnitude, AM.MeanMagnitude) and SameBits(AR.MaxMagnitude, AM.MaxMagnitude) and
          (not SameBits(AR.MeanValue, AM.MeanValue)));
      finally
        M.Free;
        R.Free;
      end;
    end;

  { one table, not two; and a tile's EnsureRange computes nothing }
  Map := True;
  Heap := GetHeapStatus.TotalAllocated;
  R := Open(BURST, admReassignment, 2, 0, '');
  try
    Table := Int64(R.FrameCount) * R.SpectrumSize * SizeOf(Single);
    Grown := Int64(GetHeapStatus.TotalAllocated) - Int64(Heap);
    if not WAV_MAP_AVAILABLE then
      Dec(Grown, R.SampleCount * SizeOf(Single)); { the private copy }
    Ok(Format('an open reassignment analysis allocates one table (%d of %d bytes)', [Grown, Table]),
      (Grown >= Table) and (Grown < Table + Table div 4));
    SetLength(Values, R.SpectrumSize);
    for Bin := 0 to High(Values) do
      Values[Bin] := R.DataValueAt(20, Bin);
    Heap := GetHeapStatus.TotalAllocated;
    R.EnsureRange(0, R.FrameCount);
    Ok('EnsureRange (tiles, export) computes no magnitudes', GetHeapStatus.TotalAllocated = Heap);
    R.AreaQuery(0, 2, 0, 22050);
    Ok('the magnitudes of a query are freed with it', GetHeapStatus.TotalAllocated = Heap);
    N := 0;
    for Bin := 0 to High(Values) do
      if not SameBits(Values[Bin], R.DataValueAt(20, Bin)) then
        Inc(N);
    Ok(Format('the reassigned table outlives the queries (%d differ)', [N]), N = 0);
    Message := '';
    try
      R.PatchSamples(FixturesDir + BURST, 0, PatchSamplesKey('r2', 0));
    except
      on E: Exception do
        Message := E.Message;
    end;
    Ok('a patch is refused as before: ' + Message,
      Message = 'patch-analysis: this analysis keeps no samples (eager mode)');
    Ok('and it stays a reassignment analysis on the mapped file', (not R.IsLazy) and
      (R.IsMapped = WAV_MAP_AVAILABLE) and (WavMapCount = Ord(WAV_MAP_AVAILABLE)));
  finally
    R.Free;
  end;

  { the held samples are shared like any others, and the last analysis gives them back }
  Map := False;
  Key := ContentSamplesKey('reassign', 1);
  R := Open(STEREO, admReassignment, 1, 1, Key);
  M := nil;
  Joined := nil;
  try
    Ok('the samples are held under the key', SharedSamplesHeld(Key));
    Grown := DecodedSamplesBytes;
    M := Open(STEREO, admMagnitude, 1, 1, Key);
    Joined := Open(STEREO, admReassignment, 2, 1, Key);
    Ok(Format('three analyses, one copy of the channel (%d bytes)', [Grown - Before]),
      (DecodedSamplesBytes = Grown) and (Grown - Before = R.SampleCount * SizeOf(Single)));
  finally
    Joined.Free;
    M.Free;
    R.Free;
  end;
  Ok('closed: nothing held, nothing mapped',
    (not SharedSamplesHeld(Key)) and (DecodedSamplesBytes = Before) and (WavMapCount = 0));
end;

{ F-0171 (RWV-D2): the waveform is drawn from the samples, so a reassignment analysis answers the same
  peaks as the plain mode. Two empty answers would compare equal, hence the count and the level first. }
procedure TestReassignmentPeaks;
const
  FIXTURES: array[0..2] of string = ('chirp_20_8000_3s.wav', 'stereo_440_880_1s.wav', 'stereo_440_880_1s.wav');
  CHANNELS: array[0..2] of Integer = (0, 0, 1);
  BUCKETS: array[0..2] of Integer = (500, 777, 1);
var
  R, M: TFftwAnalysis;
  PeakMin, PeakMax, PeakRms: TFftwSingleArray;
  Map: Boolean;
  C, K, I, N: Integer;
  First, Last: Int64;
  Top: Single;
  Name: string;
begin
  WriteLn('-- reassignment: peaks (F-0171) --');
  for Map := False to True do
    for C := 0 to High(FIXTURES) do
    begin
      Name := Format('%s ch%d %s', [FIXTURES[C], CHANNELS[C], BoolToStr(Map, 'mapped', 'copy')]);
      R := TFftwAnalysis.Create(Cfg(FixturesDir + FIXTURES[C], admReassignment, 2048, 512, 1, CHANNELS[C]), '', Map);
      M := TFftwAnalysis.Create(Cfg(FixturesDir + FIXTURES[C], admMagnitude, 2048, 512, 1, CHANNELS[C]), '', Map);
      try
        for K := 0 to High(BUCKETS) do
        begin
          { the whole file, then a stretch of it }
          First := 0;
          Last := R.SampleCount;
          if K = 1 then
          begin
            First := 1003;
            Last := 30011;
          end;
          R.ComputePeaks(First, Last, BUCKETS[K], PeakMin, PeakMax, PeakRms);
          Top := 0;
          for I := 0 to High(PeakMax) do
            if PeakMax[I] > Top then
              Top := PeakMax[I];
          Ok(Format('%s: %d of %d buckets, top %.3f', [Name, Length(PeakMin), BUCKETS[K], Top]),
            (Length(PeakMin) = BUCKETS[K]) and (Length(PeakMax) = BUCKETS[K]) and
            (Length(PeakRms) = BUCKETS[K]) and (Top > 0.01));
          N := CountPeaksDiff(R, M, First, Last, BUCKETS[K]);
          Ok(Format('%s: %d buckets are the plain mode''s (%d differ)', [Name, BUCKETS[K], N]), N = 0);
        end;
      finally
        M.Free;
        R.Free;
      end;
    end;
end;

{ SWS2.1 (SWS-D5, SWS-D9): the threaded reassignment pass against the serial one it replaced. }

type
  { Noise and two tones in memory; Read raises when it is asked for the sample FailAt. }
  TProbeSource = class(TSampleSource)
  public
    Samples: array of Single;
    FailAt: Int64;  { -1 = never }
    constructor Create(ACount: Integer);
    procedure Read(AStart: Int64; ACount: Integer; ADest: PSingle); override;
    function PrivateBytes: Int64; override;
  end;

constructor TProbeSource.Create(ACount: Integer);
var
  I: Integer;
  X: LongWord;
begin
  inherited Create;
  FSampleCount := ACount;
  FailAt := -1;
  SetLength(Samples, ACount);
  X := 2463534242;
  for I := 0 to ACount - 1 do
  begin
    X := X xor (X shl 13);
    X := X xor (X shr 17);
    X := X xor (X shl 5);
    Samples[I] := 0.4 * Sin(I * 0.05) + 0.2 * Sin(I * 0.9) + 0.3 * ((X and $FFFF) / 65536 - 0.5);
  end;
end;

procedure TProbeSource.Read(AStart: Int64; ACount: Integer; ADest: PSingle);
begin
  if (FailAt >= AStart) and (FailAt < AStart + ACount) then
    raise Exception.Create('probe: read failed');
  Move(Samples[AStart], ADest^, Int64(ACount) * SizeOf(Single));
end;

function TProbeSource.PrivateBytes: Int64;
begin
  Result := Int64(Length(Samples)) * SizeOf(Single);
end;

{ The pass as it was before SWS2.1, kept word for word as the reference: one thread, every addition
  straight into the table, in the order of source frames and bins. }
procedure SerialReassignedTable(ASource: TSampleSource; const AWindow, ATimeWindow,
  ADerivativeWindow: array of Single; AHopSize, AFftLength, AFrameCount: Integer; ADest: PSingle);
var
  Reader: TSampleBlockReader;
  Frame, InBuf, InWindow, Cell: PSingle;
  OutBuf: PFftwfComplex;
  Plan: TFftwfPlan;
  SpectrumBins, DerivativeBins: array of TFftwfComplex;
  WindowSize, SpectrumSize, FrameIdx, BinIdx, CorrectedFrame, CorrectedBin: Integer;
  Power, FreqCorrection, TimeCorrection, DenomRe, DenomIm, NumRe, NumIm, Epsilon: Double;
  Sum: Single;

  procedure RunWindow(const AShape: array of Single);
  var
    I: Integer;
  begin
    for I := 0 to WindowSize - 1 do
      InWindow[I] := Frame[I] * AShape[I];
    fftwf_execute(Plan);
  end;

begin
  Epsilon := 1e-16;
  WindowSize := Length(AWindow);
  SpectrumSize := (AFftLength div 2) + 1;
  FillChar(ADest^, Int64(AFrameCount) * SpectrumSize * SizeOf(Single), 0);
  SetLength(SpectrumBins, SpectrumSize);
  SetLength(DerivativeBins, SpectrumSize);
  InBuf := PSingle(FftwfAlloc(AFftLength * SizeOf(Single)));
  OutBuf := PFftwfComplex(FftwfAlloc(SpectrumSize * SizeOf(TFftwfComplex)));
  Plan := fftwf_plan_dft_r2c_1d(AFftLength, InBuf, OutBuf, FFTWF_ESTIMATE);
  Reader := TSampleBlockReader.Create(ASource);
  try
    FillChar(InBuf^, AFftLength * SizeOf(Single), 0);
    InWindow := InBuf + (AFftLength - WindowSize) div 2;
    for FrameIdx := 0 to AFrameCount - 1 do
    begin
      Frame := Reader.Window(Int64(FrameIdx) * AHopSize, WindowSize, ASource.SampleCount);
      RunWindow(AWindow);
      Move(OutBuf^, SpectrumBins[0], SpectrumSize * SizeOf(TFftwfComplex));
      RunWindow(ADerivativeWindow);
      Move(OutBuf^, DerivativeBins[0], SpectrumSize * SizeOf(TFftwfComplex));
      RunWindow(ATimeWindow);
      for BinIdx := 0 to SpectrumSize - 1 do
      begin
        DenomRe := SpectrumBins[BinIdx].Re;
        if (BinIdx = 0) or (BinIdx = SpectrumSize - 1) then
          DenomIm := 0.0
        else
          DenomIm := SpectrumBins[BinIdx].Im;
        Power := (DenomRe * DenomRe) + (DenomIm * DenomIm);
        if Power < Epsilon then
          Continue;
        NumRe := DerivativeBins[BinIdx].Re;
        if (BinIdx = 0) or (BinIdx = SpectrumSize - 1) then
          NumIm := 0.0
        else
          NumIm := DerivativeBins[BinIdx].Im;
        FreqCorrection := -(AFftLength / (2.0 * Pi)) *
          ((-NumRe * DenomIm + NumIm * DenomRe) / Power);
        CorrectedBin := Floor(BinIdx + FreqCorrection + 0.5);
        if (CorrectedBin < 0) or (CorrectedBin >= SpectrumSize) then
          Continue;
        NumRe := OutBuf[BinIdx].Re;
        if (BinIdx = 0) or (BinIdx = SpectrumSize - 1) then
          NumIm := 0.0
        else
          NumIm := OutBuf[BinIdx].Im;
        TimeCorrection := (NumRe * DenomRe + NumIm * DenomIm) / Power;
        CorrectedFrame := Floor(0.5 + FrameIdx + (TimeCorrection / AHopSize));
        if (CorrectedFrame < 0) or (CorrectedFrame >= AFrameCount) then
          Continue;
        Cell := ADest + Int64(CorrectedFrame) * SpectrumSize + CorrectedBin;
        Cell^ := Cell^ + Power;
      end;
    end;
  finally
    Reader.Free;
    fftwf_destroy_plan(Plan);
    FftwfRelease(OutBuf);
    FftwfRelease(InBuf);
  end;
  for FrameIdx := 0 to AFrameCount - 1 do
    for BinIdx := 0 to SpectrumSize - 1 do
    begin
      Cell := ADest + Int64(FrameIdx) * SpectrumSize + BinIdx;
      Sum := Cell^;
      if Sum <= 0.0 then
        Cell^ := 0.0
      else if (BinIdx = 0) or (BinIdx = SpectrumSize - 1) then
        Cell^ := Sqrt(Sum) / WindowSize
      else
        Cell^ := Sqrt(Sum) * 2.0 / WindowSize;
    end;
end;

{$ifdef WINDOWS}
function GetProcessHandleCount(AProcess: THandle; out ACount: LongWord): LongBool; stdcall; external 'kernel32';
{$endif}

{ Threads and events of the process are kernel handles on Windows; elsewhere only the heap is counted. }
function OpenHandles: Int64;
{$ifdef WINDOWS}
var
  Count: LongWord;
{$endif}
begin
  Result := 0;
  {$ifdef WINDOWS}
  if GetProcessHandleCount(THandle(-1), Count) then
    Result := Count;
  {$endif}
end;

procedure TestReassignmentThreads;
const
  WINDOW = 512;
  HOP = 128;
  FRAMES = 200;
  THREADS: array[0..5] of Integer = (1, 2, 3, 7, 16, 32);
  BLOCK_FRAMES: array[0..3] of Integer = (1, 7, 64, FRAMES);
var
  Source: TProbeSource;
  Shape, TimeShape, DerivativeShape, Want, Got: array of Single;
  ZeroPad, FftLength, SpectrumSize, T, B, C, Frames_, Diff, NonZero, RunIdx: Integer;
  FrameBytes: Int64;
  Heap, HeapAfter: PtrUInt;
  Handles, HandlesAfter: Int64;
  Error: string;

  procedure Compare(const AName: string; AFrames, AThreads: Integer; ABlockBytes: Int64);
  var
    I: Integer;
  begin
    { a value the pass must overwrite everywhere: the table comes from GetMem }
    for I := 0 to High(Got) do
      Got[I] := NaN;
    ComputeReassignedTable(Source, Shape, TimeShape, DerivativeShape, HOP, FftLength, AFrames,
      @Got[0], AThreads, ABlockBytes);
    Diff := 0;
    for I := 0 to AFrames * SpectrumSize - 1 do
      if not SameBits(Want[I], Got[I]) then
        Inc(Diff);
    Ok(Format('%s: equal to the serial pass (%d differ)', [AName, Diff]), Diff = 0);
  end;

begin
  WriteLn('-- reassignment: threads and blocks (SWS2.1) --');
  Source := TProbeSource.Create((FRAMES - 1) * HOP + WINDOW);
  try
    SetLength(Shape, WINDOW);
    SetLength(TimeShape, WINDOW);
    SetLength(DerivativeShape, WINDOW);
    BuildReassignmentWindows(awfHann, WINDOW, Shape, TimeShape, DerivativeShape);
    ZeroPad := 1;
    while ZeroPad <= 4 do
    begin
      FftLength := WINDOW * ZeroPad;
      SpectrumSize := (FftLength div 2) + 1;
      FrameBytes := Int64(SpectrumSize) * 16;
      SetLength(Want, FRAMES * SpectrumSize);
      SetLength(Got, FRAMES * SpectrumSize);
      SerialReassignedTable(Source, Shape, TimeShape, DerivativeShape, HOP, FftLength, FRAMES, @Want[0]);
      NonZero := 0;
      for C := 0 to High(Want) do
        if Want[C] > 0 then
          Inc(NonZero);
      Ok(Format('zp%d: the reference has %d values above zero', [ZeroPad, NonZero]), NonZero > FRAMES * 10);
      for T := 0 to High(THREADS) do
        for B := 0 to High(BLOCK_FRAMES) do
          Compare(Format('zp%d, %d threads, blocks of %d frames', [ZeroPad, THREADS[T], BLOCK_FRAMES[B]]),
            FRAMES, THREADS[T], FrameBytes * BLOCK_FRAMES[B]);
      Compare(Format('zp%d, the pass''s own threads and block', [ZeroPad]), FRAMES, 0, REASSIGN_BLOCK_BYTES);
      { fewer frames than threads; a block smaller than one frame }
      for Frames_ := 1 to 3 do
      begin
        SerialReassignedTable(Source, Shape, TimeShape, DerivativeShape, HOP, FftLength, Frames_, @Want[0]);
        Compare(Format('zp%d, %d frames, 16 threads', [ZeroPad, Frames_]), Frames_, 16, REASSIGN_BLOCK_BYTES);
        Compare(Format('zp%d, %d frames, block of 1 byte', [ZeroPad, Frames_]), Frames_, 16, 1);
      end;
      ZeroPad := ZeroPad * 2;
    end;

    { an error of a thread: the frame 150 lies in the third block of 64 frames, not in the first slot }
    Handles := 0;
    HandlesAfter := 0;
    Heap := 0;
    for T := 0 to High(THREADS) do
    begin
      for RunIdx := 0 to 2 do  { the first run warms the heap and the runtime up }
      begin
        Source.FailAt := 150 * HOP + WINDOW - 1;
        Error := '';
        try
          ComputeReassignedTable(Source, Shape, TimeShape, DerivativeShape, HOP, FftLength, FRAMES,
            @Got[0], THREADS[T], FrameBytes * 64);
        except
          on E: Exception do
            Error := E.Message;
        end;
        C := Pos('probe: read failed', Error);
        Error := '';
        HeapAfter := GetFPCHeapStatus.CurrHeapUsed;
        HandlesAfter := OpenHandles;
        if RunIdx = 0 then
        begin
          Heap := HeapAfter;
          Handles := HandlesAfter;
        end;
      end;
      Ok(Format('%d threads: the error of a frame reaches the caller', [THREADS[T]]), C > 0);
      Ok(Format('%d threads: nothing is left after the error (heap %d, handles %d)', [THREADS[T],
        Int64(HeapAfter) - Int64(Heap), HandlesAfter - Handles]),
        (HeapAfter = Heap) and (HandlesAfter = Handles));
      Source.FailAt := -1;
      SerialReassignedTable(Source, Shape, TimeShape, DerivativeShape, HOP, FftLength, FRAMES, @Want[0]);
      Compare(Format('%d threads: the next call after the error', [THREADS[T]]), FRAMES, THREADS[T], FrameBytes * 64);
    end;
  finally
    Source.Free;
  end;
end;

{ WMM1.2: TOverlaySampleSource against a plain array — 300 random patches (overlapping, touching,
  disjoint, inside one another); reads equal the model bit for bit, private memory = exactly the
  samples ever patched (stretches are merged, never duplicated); a clone is independent. }
procedure TestOverlayModel;
const
  FRAMES = 20000;
var
  S: TWavSpec;
  D: TBytes;
  P: string;
  Info: TWavInfo;
  Count: Int64;
  Base: PSingle;
  Map: PWavMap;
  O, C: TOverlaySampleSource;
  Ref, Got, Patch: array of Single;
  Covered: array of Boolean;
  X: LongWord;
  K, I, Len, Diff, BadReads, CoveredCount: Integer;
  Start: Int64;
begin
  WriteLn('-- overlay model --');
  if not HasMapping('the overlay model') then
    Exit;
  S := Spec(1, 1, 16);
  D := Pcm16Payload(FRAMES, 1, 13);
  P := TempDir + 'overlay_base.wav';
  WriteWav(P, S, @D[0], Length(D));
  Base := WavLoadChannel(P, 0, Info, Count);
  SetLength(Ref, Count);
  Move(Base^, Ref[0], Count * SizeOf(Single));
  FreeMem(Base);
  SetLength(Got, Count);
  SetLength(Covered, Count);
  Map := WavMapAcquire(P);
  O := TOverlaySampleSource.Create(Map, 0);
  WavMapRelease(Map); { the overlay holds a reference of its own }
  C := nil;
  try
    X := 777;
    BadReads := 0;
    for K := 1 to 300 do
    begin
      X := X * 1664525 + 1013904223;
      Len := 1 + Integer(X shr 8) mod 700;
      X := X * 1664525 + 1013904223;
      Start := Int64(X shr 4) mod (Count - Len + 1);
      SetLength(Patch, Len);
      for I := 0 to Len - 1 do
      begin
        X := X * 1664525 + 1013904223;
        Patch[I] := (Integer(X shr 9) - (1 shl 22)) / (1 shl 22);
        Ref[Start + I] := Patch[I];
        Covered[Start + I] := True;
      end;
      O.AddPatch(Start, Len, @Patch[0]);
      if (K mod 25) = 0 then
      begin
        O.Read(0, Count, @Got[0]);
        for I := 0 to Count - 1 do
          if not SameBits(Got[I], Ref[I]) then
          begin
            Inc(BadReads);
            Break;
          end;
      end;
    end;
    O.Read(0, Count, @Got[0]);
    Diff := 0;
    for I := 0 to Count - 1 do
      if not SameBits(Got[I], Ref[I]) then
        Inc(Diff);
    CoveredCount := 0;
    for I := 0 to Count - 1 do
      if Covered[I] then
        Inc(CoveredCount);
    Ok(Format('300 patches: reads = the model (%d differ; %d bad checkpoints)', [Diff, BadReads]),
      (Diff = 0) and (BadReads = 0));
    Ok(Format('private bytes %d = 4 x %d samples ever patched; %d stretches', [O.PrivateBytes, CoveredCount, O.PatchCount]),
      O.PrivateBytes = Int64(CoveredCount) * 4);
    Diff := 0;
    for I := 0 to 999 do
    begin
      X := X * 1664525 + 1013904223;
      Start := Int64(X shr 4) mod (Count - 64);
      O.Read(Start, 64, @Got[0]);
      for K := 0 to 63 do
        if not SameBits(Got[K], Ref[Start + K]) then
          Inc(Diff);
    end;
    Ok(Format('1000 random windows = the model (%d differ)', [Diff]), Diff = 0);

    C := TOverlaySampleSource.CreateCloneOf(O);
    SetLength(Patch, 100);
    for I := 0 to 99 do
      Patch[I] := 0.125;
    C.AddPatch(500, 100, @Patch[0]);
    O.Read(0, Count, @Got[0]);
    Diff := 0;
    for I := 0 to Count - 1 do
      if not SameBits(Got[I], Ref[I]) then
        Inc(Diff);
    Ok(Format('a clone''s patch leaves the original alone (%d differ)', [Diff]), Diff = 0);
    C.Read(500, 100, @Got[0]);
    Ok('the clone reads its own patch', SameBits(Got[0], 0.125) and SameBits(Got[99], 0.125));
  finally
    C.Free;
    O.Free;
  end;
  Ok('overlays freed: the mapping is gone', WavMapCount = 0);
end;

{ ---------- 4. a large WAV ---------- }

procedure TestBigWav(const APath: string);
const
  CHUNK = 1 shl 20;
var
  F: File;
  Info: TWavInfo;
  C: Integer;
  Ref: PSingle;
  Count, Pos, Diff: Int64;
  RefInfo: TWavInfo;
  Map: PWavMap;
  Src: TMappedSampleSource;
  Buf: array of Single;
  N, I: Integer;
begin
  WriteLn('-- large WAV: ', APath, ' --');
  if not HasMapping('the large WAV') then
    Exit;
  WavOpen(APath, F, Info);
  CloseFile(F);
  SetLength(Buf, CHUNK);
  for C := 0 to Info.Channels - 1 do
  begin
    Ref := WavLoadChannel(APath, C, RefInfo, Count);
    Map := WavMapAcquire(APath);
    Src := TMappedSampleSource.Create(Map, C);
    try
      Diff := 0;
      Pos := 0;
      while Pos < Count do
      begin
        N := CHUNK;
        if Pos + N > Count then
          N := Integer(Count - Pos);
        Src.Read(Pos, N, @Buf[0]);
        for I := 0 to N - 1 do
          if not SameBits(Buf[I], Ref[Pos + I]) then
            Inc(Diff);
        Inc(Pos, N);
      end;
      Ok(Format('large WAV ch%d: %d of %d samples differ', [C, Diff, Count]),
        (Src.SampleCount = Count) and (Diff = 0));
    finally
      Src.Free;
      FreeMem(Ref);
    end;
  end;
end;

procedure RemoveTempDir;
var
  SR: TSearchRec;
begin
  if FindFirst(TempDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then
        DeleteFile(TempDir + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(TempDir));
end;

begin
  if ParamCount < 1 then
  begin
    WriteLn('Usage: SpectrumCoreWavMapTests <fixturesDir> [bigWav]');
    Halt(2);
  end;
  FixturesDir := IncludeTrailingPathDelimiter(ParamStr(1));
  TempDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('spectrumcore-wavmap-%d', [GetProcessID]) + PathDelim;
  ForceDirectories(TempDir);
  WriteLn('wav-map tests (WAV_MAP_AVAILABLE=', WAV_MAP_AVAILABLE, '), temp ', TempDir);
  try
    TestSamples;
    TestNotMapped;
    TestRegistry;
    TestAnalysisEquivalence;
    TestPatch;
    TestPitchOnDemand;
    TestReassignmentWindows;
    TestReassignmentOnDemandMagnitudes;
    TestReassignmentPeaks;
    TestReassignmentThreads;
    TestOverlayModel;
    if ParamCount >= 2 then
      TestBigWav(ParamStr(2));
  except
    on E: Exception do
    begin
      Inc(Fail);
      WriteLn('  FAIL: exception ', E.ClassName, ': ', E.Message);
    end;
  end;
  RemoveTempDir;
  if Skipped > 0 then
    WriteLn('skipped, no memory map: ', Skipped);
  WriteLn(Format('wav-map tests: %d/%d passed', [Pass, Pass + Fail]));
  if Fail > 0 then
    Halt(1);
end.
