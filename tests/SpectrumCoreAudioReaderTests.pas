program SpectrumCoreAudioReaderTests;
{
  WA1.1 tests for the unified SpectrumCoreAudioReader:
    - format detection (wav/flac/ogg by magic; mp3/opus by extension fallback),
    - flac decodes bit-exact to the equivalent 16-bit WAV (lossless),
    - ogg/vorbis, mp3, opus decode with a sane rate/length + non-trivial RMS
      (lossy: no exact compare);
    - a WAV that is refused is not left open (F-0166).

  Usage: SpectrumCoreAudioReaderTests <fixturesDir>
  Needs the uos DLLs (LibSndFile-64 / LibMpg123-64 / LibOpusFile-64) beside the exe
  (the build script copies them).
  Exit 0 = all passed; 1 = a failure; 2 = usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  SysUtils, Classes, SpectrumCoreWavReader, SpectrumCoreAudioReader;

var
  Pass: Integer = 0;
  Fail: Integer = 0;
  FixturesDir: string;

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

function Fx(const AName: string): string;
begin
  Result := FixturesDir + AName;
end;

procedure TestDetect;
begin
  Ok('detect wav (magic)', DetectAudioFormat(Fx('sine440_1s_mono_44k.wav')) = afkWav);
  Ok('detect flac (magic)', DetectAudioFormat(Fx('sine440_1s_mono_44k.flac')) = afkSndfile);
  Ok('detect ogg/vorbis (magic)', DetectAudioFormat(Fx('sine440_1s_mono_44k.ogg')) = afkSndfile);
  Ok('detect mp3 (ext fallback)', DetectAudioFormat('nofile.mp3') = afkMp3);
  Ok('detect opus (ext fallback)', DetectAudioFormat('nofile.opus') = afkOpus);
end;

procedure TestFlacEqualsWav;
var
  WavInfo, FlacInfo: TWavInfo;
  WavCount, FlacCount: Int64;
  WavBuf, FlacBuf: PSingle;
  i: Int64;
  MaxDiff, D: Double;
begin
  WavBuf := WavLoadChannel(Fx('sine440_1s_mono_44k.wav'), 0, WavInfo, WavCount);
  FlacBuf := AudioLoadChannel(Fx('sine440_1s_mono_44k.flac'), 0, FlacInfo, FlacCount);
  try
    Ok('flac rate == wav', FlacInfo.SampleRate = WavInfo.SampleRate);
    Ok('flac sample count == wav', FlacCount = WavCount);
    MaxDiff := 0;
    if FlacCount = WavCount then
      for i := 0 to WavCount - 1 do
      begin
        D := Abs(Double((WavBuf + i)^) - Double((FlacBuf + i)^));
        if D > MaxDiff then
          MaxDiff := D;
      end;
    WriteLn(Format('  flac vs wav max abs diff = %.3e', [MaxDiff]));
    Ok('flac == wav (lossless, exact < 1e-6)', (FlacCount = WavCount) and (MaxDiff < 1e-6));
  finally
    FreeMem(WavBuf);
    FreeMem(FlacBuf);
  end;
end;

procedure TestOggDecodes;
var
  Info: TWavInfo;
  Count: Int64;
  Buf: PSingle;
begin
  Buf := AudioLoadChannel(Fx('sine440_1s_mono_44k.ogg'), 0, Info, Count);
  try
    Ok('ogg rate == 44100', Info.SampleRate = 44100);
    Ok('ogg decoded a sane length (~1 s)', (Count > 40000) and (Count < 48000));
  finally
    FreeMem(Buf);
  end;
end;

procedure TestLossyDecodes(const AName: string; AExpectedRate: LongWord;
  AMinCount, AMaxCount: Int64);
var
  Info: TWavInfo;
  Count: Int64;
  Buf: PSingle;
  i: Int64;
  SumSq, Rms: Double;
begin
  Buf := AudioLoadChannel(Fx(AName), 0, Info, Count);
  try
    Ok(AName + ' rate == ' + IntToStr(AExpectedRate), Info.SampleRate = AExpectedRate);
    Ok(AName + ' plausible length', (Count >= AMinCount) and (Count <= AMaxCount));
    SumSq := 0;
    for i := 0 to Count - 1 do
      SumSq := SumSq + Double((Buf + i)^) * Double((Buf + i)^);
    if Count > 0 then
      Rms := Sqrt(SumSq / Count)
    else
      Rms := 0;
    WriteLn(Format('  %s rms=%.3f (count=%d rate=%d)', [AName, Rms, Count, Info.SampleRate]));
    Ok(AName + ' decoded real audio (rms > 0.01)', Rms > 0.01);
  finally
    FreeMem(Buf);
  end;
end;

{ F-0166 (SCA-D9): whatever the reason of the refusal, the file is closed — it can be renamed at once —
  and the reason survives the closing. A good file opens, reads and is closed as before. }
procedure TestRefusedWavIsClosed;
var
  Good: TMemoryStream;
  Info: TWavInfo;
  Count: Int64;
  Path: string;

  procedure Refused(const AName: string; ABytes: Int64; APatchAt: Integer; APatch: Word;
    AChannel: Integer; const AReason: string);
  var
    M: TMemoryStream;
    Buf: PSingle;
    Msg: string;
  begin
    M := TMemoryStream.Create;
    try
      if ABytes > 0 then
        M.Write(Good.Memory^, ABytes);
      if APatchAt >= 0 then
      begin
        M.Position := APatchAt;
        M.WriteBuffer(APatch, 2);
      end;
      M.SaveToFile(Path);
    finally
      M.Free;
    end;
    Msg := '';
    Buf := nil;
    try
      Buf := AudioLoadChannel(Path, AChannel, Info, Count);
    except
      on E: Exception do
        Msg := E.Message;
    end;
    if Buf <> nil then
      FreeMem(Buf);
    Ok(Format('%s: refused (%s)', [AName, Msg]), Pos(AReason, Msg) > 0);
    Ok(AName + ': the file is not held', RenameFile(Path, Path + '.moved') and RenameFile(Path + '.moved', Path));
  end;

begin
  Path := IncludeTrailingPathDelimiter(GetTempDir(False)) + Format('spectrumcore-refused-%d.wav', [GetProcessID]);
  Good := TMemoryStream.Create;
  try
    Good.LoadFromFile(Fx('sine440_1s_mono_44k.wav')); { fmt at 12, data at 36: a plain 44-byte header }
    Refused('24-bit', Good.Size, 34, 24, 0, '24-bit not supported');
    Refused('a channel the file has not', Good.Size, -1, 0, 5, 'channel 5 out of range');
    Refused('a cut header', 20, -1, 0, 0, 'unexpected end of file');
    Refused('no data chunk', 36, -1, 0, 0, 'could not locate data chunk');
    Refused('an empty file', 0, -1, 0, 0, 'unexpected end of file');
    Good.SaveToFile(Path);
    FreeMem(AudioLoadChannel(Path, 0, Info, Count));
    Ok('a good file: read whole and not held', (Count = Info.SampleCount) and (Count = 44100) and
      DeleteFile(Path));
  finally
    Good.Free;
    DeleteFile(Path);
  end;
end;

begin
  if ParamCount < 1 then
  begin
    WriteLn(StdErr, 'usage: SpectrumCoreAudioReaderTests <fixturesDir>');
    Halt(2);
  end;
  FixturesDir := IncludeTrailingPathDelimiter(ParamStr(1));

  WriteLn('SpectrumCore audio reader tests');
  TestDetect;
  TestFlacEqualsWav;
  TestOggDecodes;
  TestLossyDecodes('sine440_1s_mono_44k.mp3', 44100, 40000, 48000);
  TestLossyDecodes('sine440_1s_mono_44k.opus', 48000, 45000, 52000);
  TestRefusedWavIsClosed;

  WriteLn(Format('audio reader tests: %d/%d passed', [Pass, Pass + Fail]));
  if Fail > 0 then
    ExitCode := 1
  else
    ExitCode := 0;
end.
