program SpectrumCoreUosSmoke;
{
  F0.2 smoke: prove the uos libsndfile binding compiles into a SpectrumCore program,
  dynamically loads the vendored win64 libsndfile DLL, and decodes a real audio file
  (e.g. FLAC) to float PCM -- without the uos engine or portaudio.

  Usage: SpectrumCoreUosSmoke <audiofile> [sndfileDll]
  Exit 0 = decoded (rate/channels/frames > 0); 1 = empty/invalid; 2 = usage; 3/4 = load/open.
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, ctypes, uos_libsndfile;

var
  Path, Dll: string;
  Info: TSF_INFO;
  H: TSNDFILE_HANDLE;
  Buf: array of cfloat;
  Frames: Tuos_count_t;
begin
  if ParamCount < 1 then
  begin
    WriteLn(StdErr, 'usage: SpectrumCoreUosSmoke <audiofile> [sndfileDll]');
    Halt(2);
  end;
  Path := ParamStr(1);
  if ParamCount >= 2 then Dll := ParamStr(2) else Dll := {$IFDEF MSWINDOWS}'LibSndFile-64.dll'{$ELSE}libsf{$ENDIF};

  if not sf_Load(Dll) then
  begin
    WriteLn(StdErr, 'ERROR: sf_Load failed for: ', Dll);
    Halt(3);
  end;

  FillChar(Info, SizeOf(Info), 0);
  H := sf_open(Path, SFM_READ, Info);
  if H = nil then
  begin
    WriteLn(StdErr, 'ERROR: sf_open failed for: ', Path);
    sf_Unload;
    Halt(4);
  end;

  WriteLn(Format('uos libsndfile smoke: %s', [ExtractFileName(Path)]));
  WriteLn(Format('  samplerate=%d channels=%d frames=%d format=0x%x',
    [Info.samplerate, Info.channels, Int64(Info.frames), Info.format]));

  SetLength(Buf, 4096 * Info.channels);
  Frames := sf_readf_float(H, @Buf[0], 4096);
  WriteLn(Format('  decoded %d frames (sample[0]=%.6f)', [Int64(Frames), Double(Buf[0])]));

  sf_close(H);
  sf_Unload;

  if (Info.samplerate > 0) and (Info.channels > 0) and (Frames > 0) then
  begin
    WriteLn('  OK');
    ExitCode := 0;
  end
  else
  begin
    WriteLn(StdErr, 'ERROR: empty/invalid decode');
    ExitCode := 1;
  end;
end.
