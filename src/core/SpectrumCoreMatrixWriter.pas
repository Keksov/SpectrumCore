unit SpectrumCoreMatrixWriter;
{
  Binary spectrum-matrix writer + JSON manifest sidecar (S3.1).

  Layout: little-endian float32, channel-major then row-major per channel:
    data[((ch*frames) + frame)*bins + bin]
  (channels = 1 for mode=combined). No padding, no in-blob header. The companion
  <base>.json manifest carries dims, all active analysis parameters, the resolved
  binFrequenciesHz / frameTimesSec, value semantics, and the SHA-256 of the blob.

  Byte layout + field semantics are specified in cli/spec/matrix-output-contract.md.
}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, SpectrumCoreAnalysisConfig;

procedure WriteSpectrumMatrix(const ABasePath: string;
  AChannels, AFrames, ABins: Integer; AData: PSingle;
  const AConfig: TSpectrumAnalysisConfig; ASampleRate: LongWord;
  const ABinFreqs: array of Double; const AFrameTimes: array of Double;
  const AValueSemantics, AInputPath: string);

{ Reads a .bin blob back into a freshly allocated Single buffer (caller FreeMem).
  ACount = number of float32 values. }
function ReadSpectrumMatrixBlob(const ABlobPath: string; out ACount: Int64): PSingle;

implementation

uses
  Classes, SpectrumCoreSha256;

function F6(AValue: Double): string;
begin
  Str(AValue:0:6, Result);
end;

function JsonEscape(const AValue: string): string;
begin
  Result := StringReplace(AValue, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '\"', [rfReplaceAll]);
end;

function DoubleArrayJson(const A: array of Double; ACount: Integer): string;
var
  i: Integer;
  SB: TStringList;
begin
  { DelimitedText joins with the delimiter and no trailing separator }
  SB := TStringList.Create;
  try
    SB.StrictDelimiter := True;
    SB.Delimiter := ',';
    for i := 0 to ACount - 1 do
      SB.Add(F6(A[i]));
    Result := '[' + SB.DelimitedText + ']';
  finally
    SB.Free;
  end;
end;

procedure WriteSpectrumMatrix(const ABasePath: string;
  AChannels, AFrames, ABins: Integer; AData: PSingle;
  const AConfig: TSpectrumAnalysisConfig; ASampleRate: LongWord;
  const ABinFreqs: array of Double; const AFrameTimes: array of Double;
  const AValueSemantics, AInputPath: string);
var
  BlobPath, ManifestPath, BlobName, Sha: string;
  Count: Int64;
  ByteLen: Int64;
  BlobF: File;
  M: TStringList;
begin
  BlobPath := ABasePath + '.bin';
  ManifestPath := ABasePath + '.json';
  BlobName := ExtractFileName(BlobPath);

  Count := Int64(AChannels) * AFrames * ABins;
  ByteLen := Count * SizeOf(Single);

  AssignFile(BlobF, BlobPath);
  Rewrite(BlobF, 1);
  try
    if ByteLen > 0 then
      BlockWrite(BlobF, AData^, ByteLen);
  finally
    CloseFile(BlobF);
  end;

  if ByteLen > 0 then
    Sha := Sha256Hex(AData^, ByteLen)
  else
    Sha := Sha256Hex(BlobName[1], 0);

  M := TStringList.Create;
  try
    M.Add('{');
    M.Add('  "schemaVersion": 1,');
    M.Add('  "blob": "' + JsonEscape(BlobName) + '",');
    M.Add('  "valueType": "float32",');
    M.Add('  "byteOrder": "little-endian",');
    M.Add('  "layout": "channel-major",');
    M.Add('  "channels": ' + IntToStr(AChannels) + ',');
    M.Add('  "frames": ' + IntToStr(AFrames) + ',');
    M.Add('  "bins": ' + IntToStr(ABins) + ',');
    M.Add('  "sampleRate": ' + IntToStr(ASampleRate) + ',');
    M.Add('  "windowSize": ' + IntToStr(AConfig.WindowSize) + ',');
    M.Add('  "hopSize": ' + IntToStr(AConfig.HopSize) + ',');
    M.Add('  "overlap": ' + F6(AConfig.Overlap) + ',');
    M.Add('  "winFunc": "' + AnalysisWindowFuncName(AConfig.WindowFunc) + '",');
    M.Add('  "data": "' + AnalysisDataModeName(AConfig.DataMode) + '",');
    M.Add('  "scale": "' + AnalysisIntensityScaleName(AConfig.IntensityScale) + '",');
    M.Add('  "fscale": "' + AnalysisFrequencyScaleName(AConfig.FrequencyScale) + '",');
    M.Add('  "mode": "' + AnalysisChannelModeName(AConfig.ChannelMode) + '",');
    M.Add('  "channelIdx": ' + IntToStr(AConfig.ChannelIdx) + ',');
    M.Add('  "startHz": ' + F6(EffectiveStartFrequencyHz(AConfig)) + ',');
    M.Add('  "stopHz": ' + F6(EffectiveStopFrequencyHz(AConfig, ASampleRate)) + ',');
    M.Add('  "gain": ' + F6(AConfig.Gain) + ',');
    M.Add('  "frequencyGain": ' + F6(AConfig.FrequencyGain) + ',');
    M.Add('  "drange": ' + F6(AConfig.DynamicRangeDb) + ',');
    M.Add('  "limit": ' + F6(AConfig.LimitDb) + ',');
    M.Add('  "saturation": ' + F6(AConfig.Saturation) + ',');
    M.Add('  "valueSemantics": "' + JsonEscape(AValueSemantics) + '",');
    M.Add('  "inputFile": "' + JsonEscape(AInputPath) + '",');
    M.Add('  "binFrequenciesHz": ' + DoubleArrayJson(ABinFreqs, ABins) + ',');
    M.Add('  "frameTimesSec": ' + DoubleArrayJson(AFrameTimes, AFrames) + ',');
    M.Add('  "sha256": "' + Sha + '"');
    M.Add('}');
    M.LineBreak := #10;
    M.SaveToFile(ManifestPath);
  finally
    M.Free;
  end;
end;

function ReadSpectrumMatrixBlob(const ABlobPath: string; out ACount: Int64): PSingle;
var
  F: File;
  ByteLen: Int64;
begin
  AssignFile(F, ABlobPath);
  FileMode := 0;
  Reset(F, 1);
  try
    ByteLen := FileSize(F);
    ACount := ByteLen div SizeOf(Single);
    Result := GetMem(ByteLen);
    if ByteLen > 0 then
      BlockRead(F, Result^, ByteLen);
  finally
    CloseFile(F);
  end;
end;

end.
