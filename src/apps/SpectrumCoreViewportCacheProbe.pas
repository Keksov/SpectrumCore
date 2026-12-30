program SpectrumCoreViewportCacheProbe;

{$mode objfpc}{$H+}
{$apptype console}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils,
  SpectrumCoreAnalysisConfig,
  SpectrumCoreViewportCache;

function JsonFloat(const AValue: Double): string;
var
  Fs: TFormatSettings;
begin
  Fs := DefaultFormatSettings;
  Fs.DecimalSeparator := '.';
  Result := FloatToStrF(AValue, ffFixed, 18, 6, Fs);
end;

procedure WriteWhere(const AWhere: array of Int64; ACount: Integer);
var
  Index: Integer;
begin
  Write('[');
  for Index := 0 to ACount - 1 do
  begin
    if Index > 0 then
      Write(',');
    Write(AWhere[Index]);
  end;
  Write(']');
end;

var
  Cache: TViewportCache;
  BaseSignature: TViewportCacheSignature;
  ShiftedSignature: TViewportCacheSignature;
  ShiftedWhere: array of Int64;
  OldX0: Integer;
  CopyBegin: Integer;
  CopyEnd: Integer;
  Correction: Double;
begin
  InitViewportCache(Cache);

  BaseSignature := DefaultViewportCacheSignature;
  BaseSignature.DirtyToken := 7;
  BaseSignature.SamplesPerPixel := 256.0;
  BaseSignature.SampleRate := 44100;
  BaseSignature.StretchRatio := 1.0;
  BaseSignature.WindowSize := 2048;
  BaseSignature.FrequencyGain := 10.0;
  BaseSignature.DataMode := admReassignment;
  BaseSignature.FrequencyScale := afsLinear;

  ViewportCacheGrow(Cache, 8, 16, BaseSignature);
  FillViewportWhere(Cache.Where, Cache.Len, True, 0.0, BaseSignature);

  ShiftedSignature := BaseSignature;
  ShiftedSignature.StartTimeSec := 512.0 / ShiftedSignature.SampleRate;

  FindViewportCopyRange(Cache.Where, Cache.Len, Cache.Len, ShiftedSignature,
    OldX0, Correction, CopyBegin, CopyEnd);
  SetLength(ShiftedWhere, Cache.Len + 1);
  FillViewportWhere(ShiftedWhere, Cache.Len, True, Correction, ShiftedSignature);

  Write('{"ok":true');
  Write(',"matchBase":');
  if ViewportCacheMatches(Cache, BaseSignature) then
    Write('true')
  else
    Write('false');
  Write(',"matchShifted":');
  if ViewportCacheMatches(Cache, ShiftedSignature) then
    Write('true')
  else
    Write('false');
  Write(',"oldX0":', OldX0);
  Write(',"correction":', JsonFloat(Correction));
  Write(',"copyBegin":', CopyBegin);
  Write(',"copyEnd":', CopyEnd);
  Write(',"baseWhere":');
  WriteWhere(Cache.Where, Length(Cache.Where));
  Write(',"shiftedWhere":');
  WriteWhere(ShiftedWhere, Length(ShiftedWhere));
  WriteLn('}');
end.