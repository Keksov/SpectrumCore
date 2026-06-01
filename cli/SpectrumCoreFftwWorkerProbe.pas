program SpectrumCoreFftwWorkerProbe;
{
  Minimal long-lived JSON worker to prove:
    - FFTW integration through the native static binding
    - open-analysis / get-tile / point-query / area-query / close-analysis
    - process-boundary friendly query contract for SpectrumCore
    - analysis-affecting config that can later be reused by other outputs
}

{$mode objfpc}{$H+}
{$apptype console}

uses
  SysUtils, Math,
  fpjson, jsonparser,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreFftwAnalysis,
  SpectrumCoreFftw3f;

var
  Current: TFftwAnalysis = nil;
  JsonFs: TFormatSettings;

function EscapeJson(const S: string): string;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '\"', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '\r', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
end;

function JsonFloat(const V: Double): string;
begin
  if IsNan(V) or IsInfinite(V) then
    Result := '0'
  else
    Result := FloatToStrF(V, ffFixed, 18, 6, JsonFs);
end;

procedure WriteError(const ACmd, AMessage: string);
begin
  Write('{"ok":false');
  if ACmd <> '' then
    Write(',"cmd":"', EscapeJson(ACmd), '"');
  Write(',"error":"', EscapeJson(AMessage), '"}');
  WriteLn;
  Flush(Output);
end;

procedure WriteOpenAnalysisResponse(AAnalysis: TFftwAnalysis);
begin
  Write('{"ok":true,"cmd":"open-analysis"');
  Write(',"analysisId":"', EscapeJson(AAnalysis.AnalysisId), '"');
  Write(',"sampleRate":', AAnalysis.SampleRate);
  Write(',"windowSize":', AAnalysis.WindowSize);
  Write(',"hopSize":', AAnalysis.HopSize);
  Write(',"overlap":', JsonFloat(AAnalysis.Config.Overlap));
  Write(',"windowFunc":"', AnalysisWindowFuncName(AAnalysis.Config.WindowFunc), '"');
  Write(',"data":"', AnalysisDataModeName(AAnalysis.Config.DataMode), '"');
  Write(',"fscale":"', AnalysisFrequencyScaleName(AAnalysis.Config.FrequencyScale), '"');
  Write(',"startHz":', JsonFloat(EffectiveStartFrequencyHz(AAnalysis.Config)));
  Write(',"stopHz":', JsonFloat(EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate)));
  Write(',"gain":', JsonFloat(AAnalysis.Config.Gain));
  Write(',"frequencyGain":', JsonFloat(AAnalysis.Config.FrequencyGain));
  Write(',"drange":', JsonFloat(AAnalysis.Config.DynamicRangeDb));
  Write(',"limit":', JsonFloat(AAnalysis.Config.LimitDb));
  Write(',"binding":"');
  if FFTWF_BINDING_AVAILABLE then
    Write('native-static')
  else
    Write('unavailable');
  Write('"');
  Write(',"frameCount":', AAnalysis.FrameCount);
  Write(',"binCount":', AAnalysis.SpectrumSize);
  Write(',"durationS":', JsonFloat(AAnalysis.DurationSec));
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WritePointQueryResponse(const AAnalysisId: string; const AResult: TFftwPointQuery);
begin
  Write('{"ok":true,"cmd":"point-query"');
  Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write(',"frameIndex":', AResult.FrameIndex);
  Write(',"binIndex":', AResult.BinIndex);
  Write(',"frameTimeSec":', JsonFloat(AResult.FrameTimeSec));
  Write(',"binHz":', JsonFloat(AResult.BinHz));
  Write(',"value":', JsonFloat(AResult.Value));
  Write(',"magnitude":', JsonFloat(AResult.Magnitude));
  Write(',"db":', JsonFloat(AResult.Db));
  Write(',"displayDb":', JsonFloat(AResult.DisplayDb));
  Write(',"normalized":', JsonFloat(AResult.Normalized));
  Write(',"phase":', JsonFloat(AResult.Phase));
  Write(',"unwrappedPhase":', JsonFloat(AResult.UnwrappedPhase));
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WriteAreaQueryResponse(const AAnalysisId: string; const AResult: TFftwAreaQuery);
begin
  Write('{"ok":true,"cmd":"area-query"');
  Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write(',"frameStart":', AResult.FrameStart);
  Write(',"frameEnd":', AResult.FrameEnd);
  Write(',"binStart":', AResult.BinStart);
  Write(',"binEnd":', AResult.BinEnd);
  Write(',"cellCount":', AResult.CellCount);
  Write(',"meanValue":', JsonFloat(AResult.MeanValue));
  Write(',"meanMagnitude":', JsonFloat(AResult.MeanMagnitude));
  Write(',"peakValue":', JsonFloat(AResult.PeakValue));
  Write(',"maxMagnitude":', JsonFloat(AResult.MaxMagnitude));
  Write(',"maxDb":', JsonFloat(AResult.MaxDb));
  Write(',"peakDisplayDb":', JsonFloat(AResult.PeakDisplayDb));
  Write(',"peakNormalized":', JsonFloat(AResult.PeakNormalized));
  Write(',"peakPhase":', JsonFloat(AResult.PeakPhase));
  Write(',"peakUnwrappedPhase":', JsonFloat(AResult.PeakUnwrappedPhase));
  Write(',"peakFrameIndex":', AResult.PeakFrameIndex);
  Write(',"peakBinIndex":', AResult.PeakBinIndex);
  Write(',"peakTimeSec":', JsonFloat(AResult.PeakTimeSec));
  Write(',"peakFreqHz":', JsonFloat(AResult.PeakFreqHz));
  Write('}');
  WriteLn;
  Flush(Output);
end;

procedure WriteTileResponse(AAnalysis: TFftwAnalysis;
  AFrameStart, AFrameCount, ABinStart, ABinCount, ADisplayBinCount: Integer;
  AUseConfiguredRange: Boolean);
var
  FrameIdx: Integer;
  BinIdx: Integer;
  RangeStartHz: Double;
  RangeStopHz: Double;
  FrequencyHz: Double;
begin
  Write('{"ok":true,"cmd":"get-tile"');
  Write(',"analysisId":"', EscapeJson(AAnalysis.AnalysisId), '"');
  Write(',"frameStart":', AFrameStart);
  Write(',"frameCount":', AFrameCount);
  Write(',"binStart":', ABinStart);
  Write(',"binCount":', ADisplayBinCount);
  Write(',"sourceBinCount":', ABinCount);
  Write(',"data":"', AnalysisDataModeName(AAnalysis.Config.DataMode), '"');
  Write(',"fscale":"', AnalysisFrequencyScaleName(AAnalysis.Config.FrequencyScale), '"');
  Write(',"viewStartHz":', JsonFloat(EffectiveStartFrequencyHz(AAnalysis.Config)));
  Write(',"viewStopHz":', JsonFloat(EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate)));
  if AUseConfiguredRange then
  begin
    RangeStartHz := EffectiveStartFrequencyHz(AAnalysis.Config);
    RangeStopHz := EffectiveStopFrequencyHz(AAnalysis.Config, AAnalysis.SampleRate);
  end
  else
  begin
    RangeStartHz := AAnalysis.BinHz(ABinStart);
    RangeStopHz := AAnalysis.BinHz(ABinStart + ABinCount - 1);
  end;
  Write(',"binFrequenciesHz":[');
  for BinIdx := 0 to ADisplayBinCount - 1 do
  begin
    if BinIdx > 0 then
      Write(',');
    FrequencyHz := ProjectedFrequencyHz(AAnalysis.Config, RangeStartHz, RangeStopHz,
      BinIdx, ADisplayBinCount);
    Write(JsonFloat(FrequencyHz));
  end;
  Write(']');
  Write(',"frames":[');
  for FrameIdx := 0 to AFrameCount - 1 do
  begin
    if FrameIdx > 0 then
      Write(',');
    Write('{"frameIndex":', AFrameStart + FrameIdx);
    Write(',"timeSec":', JsonFloat(AAnalysis.FrameTime(AFrameStart + FrameIdx)));
    Write(',"bins":[');
    for BinIdx := 0 to ADisplayBinCount - 1 do
    begin
      if BinIdx > 0 then
        Write(',');
      FrequencyHz := ProjectedFrequencyHz(AAnalysis.Config, RangeStartHz, RangeStopHz,
        BinIdx, ADisplayBinCount);
      Write(JsonFloat(AAnalysis.InterpolatedDataValueAtFrequency(AFrameStart + FrameIdx,
        FrequencyHz)));
    end;
    Write(']}');
  end;
  Write(']}');
  WriteLn;
  Flush(Output);
end;

procedure WriteCloseResponse(const AAnalysisId: string);
begin
  Write('{"ok":true,"cmd":"close-analysis"');
  if AAnalysisId <> '' then
    Write(',"analysisId":"', EscapeJson(AAnalysisId), '"');
  Write('}');
  WriteLn;
  Flush(Output);
end;

function JsonValue(AObj: TJSONObject; const AName: string): TJSONData;
begin
  Result := AObj.FindPath(AName);
end;

function JsonHas(AObj: TJSONObject; const AName: string): Boolean;
begin
  Result := JsonValue(AObj, AName) <> nil;
end;

function JsonString(AObj: TJSONObject; const AName, ADefault: string): string;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsString;
end;

function JsonInteger(AObj: TJSONObject; const AName: string; ADefault: Integer): Integer;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsInteger;
end;

function JsonFloatValue(AObj: TJSONObject; const AName: string; ADefault: Double): Double;
var
  D: TJSONData;
begin
  D := JsonValue(AObj, AName);
  if D = nil then
    Result := ADefault
  else
    Result := D.AsFloat;
end;

procedure EnsureCurrent(const AAnalysisId, ACmd: string);
begin
  if Current = nil then
    raise Exception.Create('no active analysis; call open-analysis first');
  if (AAnalysisId <> '') and (AAnalysisId <> Current.AnalysisId) then
    raise Exception.CreateFmt('%s analysisId mismatch: expected %s, got %s',
      [ACmd, Current.AnalysisId, AAnalysisId]);
end;

procedure HandleOpenAnalysis(AObj: TJSONObject);
var
  NewAnalysis: TFftwAnalysis;
  Config: TSpectrumAnalysisConfig;
begin
  NewAnalysis := nil;
  try
    Config := DefaultSpectrumAnalysisConfig;
    Config.AnalysisId := JsonString(AObj, 'analysisId', 'probe');
    Config.InputPath := JsonString(AObj, 'input', '');
    Config.WindowSize := JsonInteger(AObj, 'window', Config.WindowSize);
    Config.HopSize := JsonInteger(AObj, 'hop', Config.HopSize);
    Config.ChannelIdx := JsonInteger(AObj, 'channel', Config.ChannelIdx);
    if JsonHas(AObj, 'overlap') then
      Config.Overlap := JsonFloatValue(AObj, 'overlap', Config.Overlap);
    if JsonHas(AObj, 'win_func') then
      Config.WindowFunc := ParseAnalysisWindowFunc(JsonString(AObj, 'win_func', ''))
    else if JsonHas(AObj, 'windowFunc') then
      Config.WindowFunc := ParseAnalysisWindowFunc(JsonString(AObj, 'windowFunc', ''));
    if JsonHas(AObj, 'data') then
      Config.DataMode := ParseAnalysisDataMode(JsonString(AObj, 'data', ''));
    if JsonHas(AObj, 'fscale') then
      Config.FrequencyScale := ParseAnalysisFrequencyScale(JsonString(AObj, 'fscale', ''));
    if JsonHas(AObj, 'start') then
      Config.StartFrequencyHz := JsonFloatValue(AObj, 'start', Config.StartFrequencyHz)
    else if JsonHas(AObj, 'startHz') then
      Config.StartFrequencyHz := JsonFloatValue(AObj, 'startHz', Config.StartFrequencyHz);
    if JsonHas(AObj, 'stop') then
      Config.StopFrequencyHz := JsonFloatValue(AObj, 'stop', Config.StopFrequencyHz)
    else if JsonHas(AObj, 'stopHz') then
      Config.StopFrequencyHz := JsonFloatValue(AObj, 'stopHz', Config.StopFrequencyHz);
    if JsonHas(AObj, 'gain') then
      Config.Gain := JsonFloatValue(AObj, 'gain', Config.Gain);
    if JsonHas(AObj, 'frequencyGain') then
      Config.FrequencyGain := JsonFloatValue(AObj, 'frequencyGain', Config.FrequencyGain);
    if JsonHas(AObj, 'drange') then
      Config.DynamicRangeDb := JsonFloatValue(AObj, 'drange', Config.DynamicRangeDb);
    if JsonHas(AObj, 'limit') then
      Config.LimitDb := JsonFloatValue(AObj, 'limit', Config.LimitDb);

    NewAnalysis := TFftwAnalysis.Create(Config);
    if Assigned(Current) then
      Current.Free;
    Current := NewAnalysis;
    NewAnalysis := nil;
    WriteOpenAnalysisResponse(Current);
  finally
    NewAnalysis.Free;
  end;
end;

procedure HandlePointQuery(AObj: TJSONObject);
var
  AnalysisId: string;
  ResultRec: TFftwPointQuery;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'point-query');
  ResultRec := Current.PointQuery(
    JsonFloatValue(AObj, 'timeSec', 0.0),
    JsonFloatValue(AObj, 'frequencyHz', 0.0)
  );
  WritePointQueryResponse(Current.AnalysisId, ResultRec);
end;

procedure HandleAreaQuery(AObj: TJSONObject);
var
  AnalysisId: string;
  ResultRec: TFftwAreaQuery;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'area-query');
  ResultRec := Current.AreaQuery(
    JsonFloatValue(AObj, 'timeStartSec', 0.0),
    JsonFloatValue(AObj, 'timeEndSec', 0.0),
    JsonFloatValue(AObj, 'freqStartHz', 0.0),
    JsonFloatValue(AObj, 'freqEndHz', 0.0)
  );
  WriteAreaQueryResponse(Current.AnalysisId, ResultRec);
end;

procedure HandleGetTile(AObj: TJSONObject);
var
  AnalysisId: string;
  FrameStart: Integer;
  FrameCount: Integer;
  BinStart: Integer;
  BinCount: Integer;
  DisplayBinCount: Integer;
  UseConfiguredRange: Boolean;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  EnsureCurrent(AnalysisId, 'get-tile');
  FrameStart := JsonInteger(AObj, 'frameStart', 0);
  FrameCount := JsonInteger(AObj, 'frameCount', 1);
  UseConfiguredRange := not JsonHas(AObj, 'binStart') and not JsonHas(AObj, 'binCount');
  if JsonHas(AObj, 'binStart') then
    BinStart := JsonInteger(AObj, 'binStart', 0)
  else
    BinStart := -1;
  if JsonHas(AObj, 'binCount') then
    BinCount := JsonInteger(AObj, 'binCount', Current.SpectrumSize)
  else
    BinCount := 0;
  if JsonHas(AObj, 'viewBinCount') then
    DisplayBinCount := JsonInteger(AObj, 'viewBinCount', 0)
  else
    DisplayBinCount := 0;
  Current.GetTileBounds(FrameStart, FrameCount, BinStart, BinCount);
  if DisplayBinCount <= 0 then
    DisplayBinCount := BinCount;
  WriteTileResponse(Current, FrameStart, FrameCount, BinStart, BinCount, DisplayBinCount,
    UseConfiguredRange);
end;

procedure HandleCloseAnalysis(AObj: TJSONObject);
var
  AnalysisId: string;
begin
  AnalysisId := JsonString(AObj, 'analysisId', '');
  if Assigned(Current) then
  begin
    if (AnalysisId = '') or (AnalysisId = Current.AnalysisId) then
    begin
      FreeAndNil(Current);
      WriteCloseResponse(AnalysisId);
    end
    else
      raise Exception.CreateFmt('close-analysis analysisId mismatch: expected %s, got %s',
        [Current.AnalysisId, AnalysisId]);
  end
  else
    WriteCloseResponse(AnalysisId);
end;

procedure HandlePing;
begin
  WriteLn('{"ok":true,"cmd":"ping"}');
  Flush(Output);
end;

procedure HandleQuit(var ADone: Boolean);
begin
  if Assigned(Current) then
    FreeAndNil(Current);
  WriteLn('{"ok":true,"cmd":"quit"}');
  Flush(Output);
  ADone := True;
end;

procedure ProcessLine(const ALine: string; var ADone: Boolean);
var
  Data: TJSONData;
  Obj: TJSONObject;
  Cmd: string;
begin
  Data := nil;
  Cmd := '';
  try
    Data := GetJSON(ALine);
    if (Data = nil) or (Data.JSONType <> jtObject) then
      raise Exception.Create('expected JSON object command');
    Obj := TJSONObject(Data);
    Cmd := LowerCase(JsonString(Obj, 'cmd', ''));
    if Cmd = '' then
      raise Exception.Create('cmd is required');

    if Cmd = 'open-analysis' then
      HandleOpenAnalysis(Obj)
    else if Cmd = 'point-query' then
      HandlePointQuery(Obj)
    else if Cmd = 'area-query' then
      HandleAreaQuery(Obj)
    else if Cmd = 'get-tile' then
      HandleGetTile(Obj)
    else if Cmd = 'close-analysis' then
      HandleCloseAnalysis(Obj)
    else if Cmd = 'ping' then
      HandlePing
    else if Cmd = 'quit' then
      HandleQuit(ADone)
    else
      raise Exception.CreateFmt('unknown cmd: %s', [Cmd]);
  except
    on E: Exception do
      WriteError(Cmd, E.Message);
  end;
  Data.Free;
end;

var
  Line: string;
  Done: Boolean;
begin
  JsonFs := DefaultFormatSettings;
  JsonFs.DecimalSeparator := '.';
  Done := False;
  while not EOF(Input) do
  begin
    ReadLn(Line);
    if Line = '' then
      Continue;
    ProcessLine(Line, Done);
    if Done then
      Break;
  end;
  if Assigned(Current) then
    FreeAndNil(Current);
end.