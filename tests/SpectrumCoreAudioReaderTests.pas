program SpectrumCoreAudioReaderTests;
{
  WA1.1 tests for the unified SpectrumCoreAudioReader:
    - format detection (wav/flac/ogg by magic; mp3/opus by extension fallback),
    - flac decodes bit-exact to the equivalent 16-bit WAV (lossless),
    - ogg/vorbis decodes with a sane rate/length (lossy: no exact compare),
    - mp3/opus dispatch raises until WA1.3.

  Usage: SpectrumCoreAudioReaderTests <fixturesDir>
  Needs LibSndFile-64.dll beside the exe (the build script copies it).
  Exit 0 = all passed; 1 = a failure; 2 = usage.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  SysUtils, SpectrumCoreWavReader, SpectrumCoreAudioReader;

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

procedure TestUnwiredRaise;
var
  Info: TWavInfo;
  Count: Int64;
  Buf: PSingle;
  Raised: Boolean;
begin
  Raised := False;
  Buf := nil;
  try
    Buf := AudioLoadChannel('nofile.mp3', 0, Info, Count);
  except
    on E: EAudioError do
      Raised := True;
  end;
  if Buf <> nil then
    FreeMem(Buf);
  Ok('mp3 dispatch raises (pending WA1.3)', Raised);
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
  TestUnwiredRaise;

  WriteLn(Format('audio reader tests: %d/%d passed', [Pass, Pass + Fail]));
  if Fail > 0 then
    ExitCode := 1
  else
    ExitCode := 0;
end.
