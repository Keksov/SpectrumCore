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
     reassignment): EnsureRange, EnsureColumns, EnsureColumnsMaxPooled, ComputePeaks; a patch of a
     mapped analysis equals the patch of the copy, and a second analysis sharing the old version
     stays mapped and unpatched; decodedBytes counts private copies only.
  4. Optional: argv[2] — a large WAV (a copy of the Forest render): every sample of every channel
     compared, mapped against WavLoadChannel.

  Usage: SpectrumCoreWavMapTests <fixturesDir> [bigWav]
  Exit 0 = all passed; 1 = a failure; 2 = usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  SysUtils, Classes, Math,
  SpectrumCoreWavReader, SpectrumCoreWavMap, SpectrumCoreSampleSource,
  SpectrumCoreAnalysisConfig, SpectrumCoreFftwAnalysis;

var
  Pass: Integer = 0;
  Fail: Integer = 0;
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
    Ok(AName + ': maps', Map <> nil);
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
    if Copy.IsLazy then
      Ok(Name + ': copy unmapped, mapped mapped', (not Copy.IsMapped) and Mapped.IsMapped)
    else
      { the eager pass reads the source once in the constructor and keeps none of it }
      Ok(Name + ': eager - neither keeps the samples, nothing stays mapped',
        (not Copy.IsMapped) and (not Mapped.IsMapped) and (WavMapCount = 0));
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
    Ok(Format('a mapped analysis adds no decodedBytes (%d -> %d), mappedBytes %d',
      [Before, DecodedSamplesBytes, MappedSamplesBytes]),
      (DecodedSamplesBytes = Before) and (MappedSamplesBytes > 0));
    Copy := TFftwAnalysis.Create(Cfg(FixturesDir + 'chirp_20_8000_3s.wav', admMagnitude, 2048, 512, 1, 0));
    try
      Ok(Format('a copy analysis adds its channel (%d bytes)', [DecodedSamplesBytes - Before]),
        DecodedSamplesBytes - Before = Copy.SampleCount * SizeOf(Single));
    finally
      Copy.Free;
    end;
  finally
    Mapped.Free;
  end;
  Ok('analyses closed: nothing mapped, no copies', (WavMapCount = 0) and (DecodedSamplesBytes = Before));
end;

procedure TestPatch;
var
  Fixture, PatchPath: string;
  Info: TWavInfo;
  F: File;
  S: TWavSpec;
  D: TBytes;
  Copy, Mapped, Other, Fresh: TFftwAnalysis;
  N: Integer;
  Written: Int64;
begin
  WriteLn('-- patch of a mapped analysis --');
  Fixture := FixturesDir + 'stereo_440_880_1s.wav';
  WavOpen(Fixture, F, Info);
  CloseFile(F);
  S := Spec(1, Info.Channels, 16);
  S.SampleRate := Info.SampleRate;
  D := Pcm16Payload(4000, Info.Channels, 11);
  PatchPath := TempDir + 'patch.wav';
  WriteWav(PatchPath, S, @D[0], Length(D));

  Copy := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 1), ContentSamplesKey('copy', 1));
  Mapped := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 1), ContentSamplesKey('map', 1), True);
  Other := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 1), ContentSamplesKey('map', 1), True);
  Fresh := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 1));
  try
    Ok('two analyses share one mapped source', Mapped.IsMapped and Other.IsMapped and (WavMapCount = 1));
    Written := Copy.PatchSamples(PatchPath, 10000, PatchSamplesKey('copy2', 1));
    Ok('copy patched', Written = 4000);
    Written := Mapped.PatchSamples(PatchPath, 10000, PatchSamplesKey('map2', 1));
    Ok('mapped patched', Written = 4000);
    Ok('the patched analysis now holds a private copy (WMM1.1; overlay is WMM1.2)', not Mapped.IsMapped);
    Ok('the other analysis of the old version stays mapped', Other.IsMapped);
    Copy.EnsureRange(0, Copy.FrameCount);
    Mapped.EnsureRange(0, Mapped.FrameCount);
    N := CountMatrixDiff(Copy, Mapped, Copy.FrameCount);
    Ok(Format('patched mapped = patched copy, bitwise (%d differ)', [N]), N = 0);
    Other.EnsureRange(0, Other.FrameCount);
    Fresh.EnsureRange(0, Fresh.FrameCount);
    N := CountMatrixDiff(Other, Fresh, Other.FrameCount);
    Ok(Format('the old version does not see the patch (%d differ from a fresh open)', [N]), N = 0);
    N := CountMatrixDiff(Other, Mapped, Other.FrameCount);
    Ok(Format('and the patch did change the spectrum (%d cells)', [N]), N > 0);
  finally
    Fresh.Free;
    Other.Free;
    Mapped.Free;
    Copy.Free;
  end;

  { sole holder: the mapped source becomes the copy in place (case 3) }
  Mapped := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 0), '', True);
  Copy := TFftwAnalysis.Create(Cfg(Fixture, admMagnitude, 2048, 512, 1, 0));
  try
    Mapped.PatchSamples(PatchPath, 123, '');
    Copy.PatchSamples(PatchPath, 123, '');
    Mapped.EnsureRange(0, Mapped.FrameCount);
    Copy.EnsureRange(0, Copy.FrameCount);
    N := CountMatrixDiff(Copy, Mapped, Copy.FrameCount);
    Ok(Format('sole holder: patched mapped = patched copy (%d differ), unmapped after', [N]),
      (N = 0) and (not Mapped.IsMapped) and (WavMapCount = 0));
  finally
    Copy.Free;
    Mapped.Free;
  end;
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
  WriteLn(Format('wav-map tests: %d/%d passed', [Pass, Pass + Fail]));
  if Fail > 0 then
    Halt(1);
end.
