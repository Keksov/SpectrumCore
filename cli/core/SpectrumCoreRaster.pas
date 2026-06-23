unit SpectrumCoreRaster;
{
  Optional palette -> RGB stage + 24-bit BMP writer (S3.3, parity-only).

  This is NOT part of the canonical compute contract: the numeric matrix is
  canonical and the UI paints its own chrome. The raster exists only so the CLI can
  emit an image for structural comparison against ffmpeg showspectrum rasters
  (peak-track / intensity-ordering, never pixel-exact). No axes, legend, or labels.

  Input is the emitted matrix (channels x frames x bins, channel-major; the same
  buffer the binary writer uses). Values are expected in [0,1] (db/log/scaled);
  they are clamped. Image: width = frames, height = channels*bins, with each
  channel plane stacked top-to-bottom and frequency increasing upward.
}

{$mode objfpc}{$H+}

interface

type
  TPaletteKind = (palIntensity, palRainbow);

function ParsePaletteKind(const AName: string): TPaletteKind;
function PaletteKindName(AKind: TPaletteKind): string;
procedure ValueToRgb(AKind: TPaletteKind; AValue: Double; out AR, AG, AB: Byte);

procedure WriteSpectrumRasterBmp(const APath: string;
  AChannels, AFrames, ABins: Integer; AData: PSingle; AKind: TPaletteKind);

implementation

uses
  SysUtils, Math;

function ParsePaletteKind(const AName: string): TPaletteKind;
var
  L: string;
begin
  L := LowerCase(Trim(AName));
  if (L = '') or (L = 'intensity') then Exit(palIntensity);
  if L = 'rainbow' then Exit(palRainbow);
  raise Exception.CreateFmt('unsupported palette: %s', [AName]);
end;

function PaletteKindName(AKind: TPaletteKind): string;
begin
  case AKind of
    palRainbow: Result := 'rainbow';
  else
    Result := 'intensity';
  end;
end;

function Clamp01(AValue: Double): Double; inline;
begin
  if AValue < 0.0 then Result := 0.0
  else if AValue > 1.0 then Result := 1.0
  else Result := AValue;
end;

procedure HsvToRgb(AHue, ASat, AVal: Double; out AR, AG, AB: Byte);
var
  i: Integer;
  f, p, q, t, rr, gg, bb: Double;
begin
  if ASat <= 0.0 then
  begin
    rr := AVal; gg := AVal; bb := AVal;
  end
  else
  begin
    AHue := AHue / 60.0;
    i := Floor(AHue);
    f := AHue - i;
    p := AVal * (1.0 - ASat);
    q := AVal * (1.0 - ASat * f);
    t := AVal * (1.0 - ASat * (1.0 - f));
    case (i mod 6) of
      0: begin rr := AVal; gg := t;    bb := p;    end;
      1: begin rr := q;    gg := AVal; bb := p;    end;
      2: begin rr := p;    gg := AVal; bb := t;    end;
      3: begin rr := p;    gg := q;    bb := AVal; end;
      4: begin rr := t;    gg := p;    bb := AVal; end;
    else begin rr := AVal; gg := p;    bb := q;    end;
    end;
  end;
  AR := Round(rr * 255.0);
  AG := Round(gg * 255.0);
  AB := Round(bb * 255.0);
end;

procedure ValueToRgb(AKind: TPaletteKind; AValue: Double; out AR, AG, AB: Byte);
var
  v: Double;
  g: Byte;
begin
  v := Clamp01(AValue);
  case AKind of
    palRainbow:
      { blue (low) -> red (high), full saturation/value }
      HsvToRgb((1.0 - v) * 240.0, 1.0, 1.0, AR, AG, AB);
  else
    begin
      g := Round(v * 255.0);
      AR := g; AG := g; AB := g;
    end;
  end;
end;

type
  TBmpFileHeader = packed record
    bfType: Word;
    bfSize: LongWord;
    bfReserved: LongWord;
    bfOffBits: LongWord;
  end;

  TBmpInfoHeader = packed record
    biSize: LongWord;
    biWidth: LongInt;
    biHeight: LongInt;
    biPlanes: Word;
    biBitCount: Word;
    biCompression: LongWord;
    biSizeImage: LongWord;
    biXPelsPerMeter: LongInt;
    biYPelsPerMeter: LongInt;
    biClrUsed: LongWord;
    biClrImportant: LongWord;
  end;

procedure WriteSpectrumRasterBmp(const APath: string;
  AChannels, AFrames, ABins: Integer; AData: PSingle; AKind: TPaletteKind);
var
  Width, Height, RowSize, Fr, X, ImgY, Plane, Bin, Base: Integer;
  Buf: array of Byte;
  R, G, B: Byte;
  FH: TBmpFileHeader;
  IH: TBmpInfoHeader;
  OutF: File;
begin
  Width := AFrames;
  Height := AChannels * ABins;
  if (Width <= 0) or (Height <= 0) then
    raise Exception.Create('raster: empty matrix');

  RowSize := ((Width * 3 + 3) div 4) * 4;   { rows padded to 4 bytes }
  SetLength(Buf, Int64(RowSize) * Height);   { zero-filled (padding stays 0) }

  for Fr := 0 to Height - 1 do
  begin
    ImgY := Height - 1 - Fr;                  { BMP rows are bottom-up }
    Plane := ImgY div ABins;
    Bin := ABins - 1 - (ImgY mod ABins);      { frequency increases upward }
    Base := Fr * RowSize;
    for X := 0 to Width - 1 do
    begin
      ValueToRgb(AKind, AData[(Int64(Plane) * AFrames + X) * ABins + Bin], R, G, B);
      Buf[Base + X * 3]     := B;
      Buf[Base + X * 3 + 1] := G;
      Buf[Base + X * 3 + 2] := R;
    end;
  end;

  FillChar(FH, SizeOf(FH), 0);
  FillChar(IH, SizeOf(IH), 0);
  FH.bfType := $4D42;                          { 'BM' }
  FH.bfOffBits := SizeOf(FH) + SizeOf(IH);
  FH.bfSize := FH.bfOffBits + LongWord(Length(Buf));
  IH.biSize := SizeOf(IH);
  IH.biWidth := Width;
  IH.biHeight := Height;
  IH.biPlanes := 1;
  IH.biBitCount := 24;
  IH.biCompression := 0;
  IH.biSizeImage := Length(Buf);

  AssignFile(OutF, APath);
  Rewrite(OutF, 1);
  try
    BlockWrite(OutF, FH, SizeOf(FH));
    BlockWrite(OutF, IH, SizeOf(IH));
    if Length(Buf) > 0 then
      BlockWrite(OutF, Buf[0], Length(Buf));
  finally
    CloseFile(OutF);
  end;
end;

end.
