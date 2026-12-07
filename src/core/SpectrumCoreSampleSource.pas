unit SpectrumCoreSampleSource;
{
  wav-memory-map WMM1.1 (F-0138, WMM-D2): where an analysis reads its channel from.

  Every reader of an analysis' samples (the STFT frames, lazy and parallel; the eager reassignment
  pass; EAC; waveform peaks; the patch copy) asks a TSampleSource for "ACount samples from AStart
  into a Single buffer" instead of indexing one pointer to the whole channel. Two sources:
    - TCopySampleSource   — the channel decoded into private memory (the old path: flac/ogg/mp3/
                            opus, user files, a patched channel); Direct exposes the copy itself,
                            so its readers pay nothing extra;
    - TMappedSampleSource — one channel of a memory-mapped WAV (SpectrumCoreWavMap): converted to
                            Single on read with the very expression WavReadFrames uses, so the
                            values are bit-for-bit the ones WavLoadChannel would have produced.

  TSampleBlockReader is what a loop holds: it hands out a pointer to a window of samples and keeps
  a block of converted samples, sliding it forward so overlapping STFT windows convert each sample
  once, not once per frame (the probe: 750 ms per-window conversion vs 500 ms sliding). One reader
  per thread; a source itself is read-only and may be read by many threads at once.
}

{$mode objfpc}{$H+}
interface

uses
  SysUtils, SpectrumCoreWavReader, SpectrumCoreWavMap;

type
  TSampleSource = class
  protected
    FSampleCount: Int64;
    FInfo: TWavInfo;
  public
    { Copy ACount samples starting at AStart into ADest. The range must lie in [0, SampleCount). }
    procedure Read(AStart: Int64; ACount: Integer; ADest: PSingle); virtual; abstract;
    { The whole channel as Single in private memory, or nil when there is no such copy. }
    function Direct: PSingle; virtual;
    { Private memory this source holds for samples (a mapped view holds none). }
    function PrivateBytes: Int64; virtual; abstract;
    function IsMapped: Boolean; virtual;
    property SampleCount: Int64 read FSampleCount;
    property Info: TWavInfo read FInfo;
  end;

  TCopySampleSource = class(TSampleSource)
  private
    FSamples: PSingle;
  public
    { Takes ownership of ASamples (GetMem'd, ACount Singles). }
    constructor Create(ASamples: PSingle; ACount: Int64; const AInfo: TWavInfo);
    { A private copy of every sample of ASource. }
    constructor CreateCopyOf(ASource: TSampleSource);
    destructor Destroy; override;
    procedure Read(AStart: Int64; ACount: Integer; ADest: PSingle); override;
    function Direct: PSingle; override;
    function PrivateBytes: Int64; override;
    property Samples: PSingle read FSamples;
  end;

  TMappedSampleSource = class(TSampleSource)
  private
    FMap: PWavMap;
    FChannel: Integer;
    FFirst: PByte;       { channel's sample of frame 0 }
    FStride: Integer;    { bytes from one frame to the next }
  public
    { Holds AMap's reference (acquired by the caller) and releases it on Destroy. }
    constructor Create(AMap: PWavMap; AChannel: Integer);
    destructor Destroy; override;
    procedure Read(AStart: Int64; ACount: Integer; ADest: PSingle); override;
    function PrivateBytes: Int64; override;
    function IsMapped: Boolean; override;
    property Map: PWavMap read FMap;
    property Channel: Integer read FChannel;
  end;

  { wav-memory-map WMM1.2 (WMM-D3): a patched version of a mapped channel — the mapping of the base
    plus the patched stretches in buffers of their own, sorted and disjoint (a new patch is merged
    with every stretch it touches). Reads are the base with the stretches laid over it, so private
    memory grows by the patched length, not by the channel. The overlay holds its own reference to
    the mapping: it outlives the analyses of the base version. }
  TOverlayPatch = record
    Start: Int64;
    Count: Integer;
    Samples: PSingle;
  end;

  TOverlaySampleSource = class(TSampleSource)
  private
    FBase: TMappedSampleSource;
    FPatches: array of TOverlayPatch;
  public
    { An overlay with no patches over AMap's channel AChannel (adds its own reference to AMap). }
    constructor Create(AMap: PWavMap; AChannel: Integer);
    { The same base and a copy of every patch of AOther. }
    constructor CreateCloneOf(AOther: TOverlaySampleSource);
    destructor Destroy; override;
    { Lay ACount samples of ASamples over [AStart, AStart + ACount). }
    procedure AddPatch(AStart: Int64; ACount: Integer; ASamples: PSingle);
    procedure Read(AStart: Int64; ACount: Integer; ADest: PSingle); override;
    function PrivateBytes: Int64; override;
    function IsMapped: Boolean; override;
    function PatchCount: Integer;
  end;

  TSampleBlockReader = class
  private
    FSource: TSampleSource;
    FDirect: PSingle;
    FBuf: array of Single;
    FBufStart: Int64;
    FBufLen: Integer;
    FBlock: Integer;
  public
    { ABlock: how many samples a refill converts at most, beyond the window asked for. }
    constructor Create(ASource: TSampleSource; ABlock: Integer = 65536);
    { A pointer to ACount samples starting at AStart, valid until the next call. AHorizon is the
      end (exclusive) of the samples the caller will still ask for in this pass — a refill reads
      ahead up to it (at most ABlock samples); pass AStart + ACount when nothing follows nearby. }
    function Window(AStart: Int64; ACount: Integer; AHorizon: Int64): PSingle;
  end;

{ The source of APath's channel AChannelIdx: mapped when AMapInput asks for it and the file is a
  WAV SpectrumCoreWavMap maps; otherwise decoded into a private copy (AudioLoadChannel). Raises the
  decoder's errors; nil only when the decoder returns no samples. }
function OpenSampleSource(const APath: string; AChannelIdx: Integer;
  AMapInput: Boolean): TSampleSource;

implementation

uses
  SpectrumCoreAudioReader;

{ TSampleSource }

function TSampleSource.Direct: PSingle;
begin
  Result := nil;
end;

function TSampleSource.IsMapped: Boolean;
begin
  Result := False;
end;

{ TCopySampleSource }

constructor TCopySampleSource.Create(ASamples: PSingle; ACount: Int64; const AInfo: TWavInfo);
begin
  inherited Create;
  FSamples := ASamples;
  FSampleCount := ACount;
  FInfo := AInfo;
end;

constructor TCopySampleSource.CreateCopyOf(ASource: TSampleSource);
const
  CHUNK = 1 shl 20;
var
  Pos: Int64;
  N: Integer;
begin
  inherited Create;
  FSampleCount := ASource.SampleCount;
  FInfo := ASource.Info;
  FSamples := GetMem(FSampleCount * SizeOf(Single));
  if ASource.Direct <> nil then
    Move(ASource.Direct^, FSamples^, FSampleCount * SizeOf(Single))
  else
  begin
    Pos := 0;
    while Pos < FSampleCount do
    begin
      N := CHUNK;
      if Pos + N > FSampleCount then
        N := Integer(FSampleCount - Pos);
      ASource.Read(Pos, N, FSamples + Pos);
      Inc(Pos, N);
    end;
  end;
end;

destructor TCopySampleSource.Destroy;
begin
  if FSamples <> nil then
    FreeMem(FSamples);
  FSamples := nil;
  inherited Destroy;
end;

procedure TCopySampleSource.Read(AStart: Int64; ACount: Integer; ADest: PSingle);
begin
  if ACount > 0 then
    Move((FSamples + AStart)^, ADest^, Int64(ACount) * SizeOf(Single));
end;

function TCopySampleSource.Direct: PSingle;
begin
  Result := FSamples;
end;

function TCopySampleSource.PrivateBytes: Int64;
begin
  Result := FSampleCount * SizeOf(Single);
end;

{ TMappedSampleSource }

constructor TMappedSampleSource.Create(AMap: PWavMap; AChannel: Integer);
begin
  inherited Create;
  FMap := AMap;
  FChannel := AChannel;
  FInfo := AMap^.Info;
  FSampleCount := AMap^.Info.SampleCount;
  FStride := AMap^.Info.BytesPerFrame;
  FFirst := AMap^.Data + Int64(AChannel) * AMap^.SampleBytes;
end;

destructor TMappedSampleSource.Destroy;
begin
  WavMapRelease(FMap);
  FMap := nil;
  inherited Destroy;
end;

procedure TMappedSampleSource.Read(AStart: Int64; ACount: Integer; ADest: PSingle);
var
  P: PByte;
  I: Integer;
begin
  P := FFirst + AStart * FStride;
  case FInfo.Format of
    wfPCM16:
      for I := 0 to ACount - 1 do
      begin
        { The expression of WavReadFrames: the same value, bit for bit. }
        ADest[I] := PSmallInt(P)^ * Single(1.0 / 32768.0);
        Inc(P, FStride);
      end;
    wfFloat32:
      for I := 0 to ACount - 1 do
      begin
        { The bits as stored (WavReadFrames moves them; a float assignment could touch a NaN). }
        PLongWord(ADest)[I] := PLongWord(P)^;
        Inc(P, FStride);
      end;
  end;
end;

function TMappedSampleSource.PrivateBytes: Int64;
begin
  Result := 0;
end;

function TMappedSampleSource.IsMapped: Boolean;
begin
  Result := True;
end;

{ TOverlaySampleSource }

constructor TOverlaySampleSource.Create(AMap: PWavMap; AChannel: Integer);
begin
  inherited Create;
  WavMapAddRef(AMap);
  FBase := TMappedSampleSource.Create(AMap, AChannel);
  FInfo := FBase.Info;
  FSampleCount := FBase.SampleCount;
end;

constructor TOverlaySampleSource.CreateCloneOf(AOther: TOverlaySampleSource);
var
  I: Integer;
begin
  Create(AOther.FBase.Map, AOther.FBase.Channel);
  SetLength(FPatches, Length(AOther.FPatches));
  for I := 0 to High(FPatches) do
  begin
    FPatches[I] := AOther.FPatches[I];
    FPatches[I].Samples := GetMem(Int64(FPatches[I].Count) * SizeOf(Single));
    Move(AOther.FPatches[I].Samples^, FPatches[I].Samples^, Int64(FPatches[I].Count) * SizeOf(Single));
  end;
end;

destructor TOverlaySampleSource.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FPatches) do
    FreeMem(FPatches[I].Samples);
  SetLength(FPatches, 0);
  FBase.Free; { releases this overlay's reference to the mapping }
  inherited Destroy;
end;

procedure TOverlaySampleSource.AddPatch(AStart: Int64; ACount: Integer; ASamples: PSingle);
var
  I, First, Last, J, Removed: Integer;
  NewEnd, UnionStart, UnionEnd: Int64;
  Buf: PSingle;
begin
  if ACount <= 0 then
    Exit;
  if (AStart < 0) or (AStart + ACount > FSampleCount) then
    raise Exception.CreateFmt('overlay: patch [%d, %d) outside the channel (%d samples)',
      [AStart, AStart + ACount, FSampleCount]);
  NewEnd := AStart + ACount;
  { The stretches the new one overlaps or touches: contiguous in the sorted, disjoint list. }
  First := -1;
  Last := -1;
  for I := 0 to High(FPatches) do
    if (FPatches[I].Start <= NewEnd) and (FPatches[I].Start + FPatches[I].Count >= AStart) then
    begin
      if First < 0 then
        First := I;
      Last := I;
    end;
  UnionStart := AStart;
  UnionEnd := NewEnd;
  if First >= 0 then
  begin
    if FPatches[First].Start < UnionStart then
      UnionStart := FPatches[First].Start;
    if FPatches[Last].Start + FPatches[Last].Count > UnionEnd then
      UnionEnd := FPatches[Last].Start + FPatches[Last].Count;
  end;
  if UnionEnd - UnionStart > High(Integer) then
    raise Exception.Create('overlay: merged patch too long');

  { The merged stretch = what the overlay reads there now, with the new samples written over it. }
  Buf := GetMem((UnionEnd - UnionStart) * SizeOf(Single));
  Read(UnionStart, Integer(UnionEnd - UnionStart), Buf);
  Move(ASamples^, (Buf + (AStart - UnionStart))^, Int64(ACount) * SizeOf(Single));

  if First >= 0 then
  begin
    for I := First to Last do
      FreeMem(FPatches[I].Samples);
    Removed := Last - First; { First's slot is reused }
    for J := Last + 1 to High(FPatches) do
      FPatches[J - Removed] := FPatches[J];
    SetLength(FPatches, Length(FPatches) - Removed);
  end
  else
  begin
    First := Length(FPatches);
    for I := 0 to High(FPatches) do
      if FPatches[I].Start > AStart then
      begin
        First := I;
        Break;
      end;
    SetLength(FPatches, Length(FPatches) + 1);
    for J := High(FPatches) downto First + 1 do
      FPatches[J] := FPatches[J - 1];
  end;
  FPatches[First].Start := UnionStart;
  FPatches[First].Count := Integer(UnionEnd - UnionStart);
  FPatches[First].Samples := Buf;
end;

procedure TOverlaySampleSource.Read(AStart: Int64; ACount: Integer; ADest: PSingle);
var
  I: Integer;
  Stop, PatchStart, PatchEnd, S, E: Int64;
begin
  FBase.Read(AStart, ACount, ADest);
  Stop := AStart + ACount;
  for I := 0 to High(FPatches) do
  begin
    PatchStart := FPatches[I].Start;
    PatchEnd := PatchStart + FPatches[I].Count;
    if PatchEnd <= AStart then
      Continue;
    if PatchStart >= Stop then
      Break;
    S := PatchStart;
    if S < AStart then
      S := AStart;
    E := PatchEnd;
    if E > Stop then
      E := Stop;
    Move((FPatches[I].Samples + (S - PatchStart))^, (ADest + (S - AStart))^, (E - S) * SizeOf(Single));
  end;
end;

function TOverlaySampleSource.PrivateBytes: Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FPatches) do
    Inc(Result, Int64(FPatches[I].Count) * SizeOf(Single));
end;

function TOverlaySampleSource.IsMapped: Boolean;
begin
  Result := True;
end;

function TOverlaySampleSource.PatchCount: Integer;
begin
  Result := Length(FPatches);
end;

{ TSampleBlockReader }

constructor TSampleBlockReader.Create(ASource: TSampleSource; ABlock: Integer);
begin
  inherited Create;
  FSource := ASource;
  FDirect := ASource.Direct;
  if ABlock < 1 then
    ABlock := 1;
  FBlock := ABlock;
  FBufStart := 0;
  FBufLen := 0;
end;

function TSampleBlockReader.Window(AStart: Int64; ACount: Integer; AHorizon: Int64): PSingle;
var
  Len, Keep: Integer;
  Ahead: Int64;
begin
  if FDirect <> nil then
    Exit(FDirect + AStart);
  if (FBufLen > 0) and (AStart >= FBufStart) and
     (AStart + ACount <= FBufStart + FBufLen) then
    Exit(@FBuf[AStart - FBufStart]);

  { Refill from AStart: the window, plus read-ahead toward the horizon (bounded by the block). }
  Ahead := AHorizon;
  if Ahead > FSource.SampleCount then
    Ahead := FSource.SampleCount;
  Ahead := Ahead - AStart;
  if Ahead > Int64(ACount) + FBlock then
    Ahead := Int64(ACount) + FBlock;
  if Ahead < ACount then
    Ahead := ACount;
  Len := Integer(Ahead);
  if Len > Length(FBuf) then
    SetLength(FBuf, Len);

  { The tail of the old block that the new one starts inside is moved, not converted again. }
  Keep := 0;
  if (FBufLen > 0) and (AStart > FBufStart) and (AStart < FBufStart + FBufLen) then
  begin
    Keep := Integer(FBufStart + FBufLen - AStart);
    if Keep > Len then
      Keep := Len;
    Move(FBuf[AStart - FBufStart], FBuf[0], Int64(Keep) * SizeOf(Single));
  end;
  if Len > Keep then
    FSource.Read(AStart + Keep, Len - Keep, @FBuf[Keep]);
  FBufStart := AStart;
  FBufLen := Len;
  Result := @FBuf[0];
end;

function OpenSampleSource(const APath: string; AChannelIdx: Integer;
  AMapInput: Boolean): TSampleSource;
var
  Map: PWavMap;
  Samples: PSingle;
  Info: TWavInfo;
  Count: Int64;
begin
  if AMapInput then
  begin
    Map := WavMapAcquire(APath);
    if Map <> nil then
    begin
      if (AChannelIdx < 0) or (AChannelIdx >= Map^.Info.Channels) then
      begin
        Info := Map^.Info;
        WavMapRelease(Map);
        { The message WavLoadChannel gives for the same request. }
        raise EWavError.CreateFmt('WavReader: channel %d out of range (file has %d)',
          [AChannelIdx, Info.Channels]);
      end;
      Exit(TMappedSampleSource.Create(Map, AChannelIdx));
    end;
  end;
  Samples := AudioLoadChannel(APath, AChannelIdx, Info, Count);
  if Samples = nil then
    Exit(nil);
  Result := TCopySampleSource.Create(Samples, Count, Info);
end;

end.
