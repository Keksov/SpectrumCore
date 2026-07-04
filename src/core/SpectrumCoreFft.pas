unit SpectrumCoreFft;
{
  Standalone real FFT kernel for SpectrumCore.

  TFFT extracted from uos_dsp_noiseremoval.pas (GnauralCore vendor),
  itself converted from Audacity hfft.cpp (GPLv2) by Andrew Haines.
  Used here for internal tooling only.

  Algorithm: split-radix real FFT (Cooley–Tukey, bit-reversal permutation).
  All methods are pure Pascal — no external DLL, no extra units beyond RTL.

  Usage:
    fft := TSpecFft.Create(WindowSize);   // WindowSize must be power of 2
    fft.RealFFTf(buffer);                 // in-place forward FFT
    fft.ReorderToFreq(buffer, re, im);    // extract bin re/im
    for i := 0 to fft.SpectrumSize - 1 do
      mag[i] := Sqrt(re[i]*re[i] + im[i]*im[i]);
    fft.Free;
}

{$mode objfpc}{$H+}
interface

type
  { TSpecFft — real-to-complex FFT, window size must be power of 2 }
  TSpecFft = class
  private
    FPoints:      Integer;      // WindowSize div 2
    FBitReversed: PInteger;     // bit-reversal index table [Points]
    FSinTable:    array of Single; // twiddle table [2*Points]
  public
    constructor Create(AWindowSize: Integer);
    destructor  Destroy; override;

    { SpectrumSize = FPoints + 1 = WindowSize/2 + 1 }
    function SpectrumSize: Integer; inline;
    function WindowSize: Integer;   inline;

    { Forward real FFT — in-place, result in bit-reversed interleaved re/im format.
      buffer must have AWindowSize elements. }
    procedure RealFFTf(buffer: PSingle);

    { Inverse real FFT — in-place.
      Input must be in bit-reversed interleaved format (as produced by RealFFTf). }
    procedure InverseRealFFTf(buffer: PSingle);

    { Extract bin real and imaginary components from bit-reversed buffer.
      RealOut and ImagOut must have SpectrumSize elements. }
    procedure ReorderToFreq(buffer: PSingle; RealOut: PSingle; ImagOut: PSingle);
  end;

implementation

uses
  Math;

const
  PI2 = 2.0 * Pi;

constructor TSpecFft.Create(AWindowSize: Integer);
var
  i, temp, mask: Integer;
begin
  Assert((AWindowSize >= 4) and ((AWindowSize and (AWindowSize - 1)) = 0),
    'SpectrumCoreFft: WindowSize must be a power of 2, at least 4');

  FPoints := AWindowSize div 2;

  SetLength(FSinTable, 2 * FPoints);

  FBitReversed := GetMemory(FPoints * SizeOf(Integer));

  { Build bit-reversal permutation table }
  for i := 0 to FPoints - 1 do
  begin
    temp := 0;
    mask := FPoints div 2;
    while mask > 0 do
    begin
      temp := temp shr 1;
      if (i and mask) <> 0 then
        Inc(temp, FPoints);
      mask := mask shr 1;
    end;
    FBitReversed[i] := temp;
  end;

  { Build twiddle (sin/cos) table }
  for i := 0 to FPoints - 1 do
  begin
    FSinTable[FBitReversed[i]    ] := -Sin(PI2 * i / (2 * FPoints));
    FSinTable[FBitReversed[i] + 1] := -Cos(PI2 * i / (2 * FPoints));
  end;
end;

destructor TSpecFft.Destroy;
begin
  FreeMemory(FBitReversed);
  SetLength(FSinTable, 0);
  inherited;
end;

function TSpecFft.SpectrumSize: Integer;
begin
  Result := FPoints + 1;
end;

function TSpecFft.WindowSize: Integer;
begin
  Result := FPoints * 2;
end;

procedure TSpecFft.RealFFTf(buffer: PSingle);
var
  A, B, sptr, endptr1, endptr2: PSingle;
  br1, br2: PInteger;
  HRplus, HRminus, HIplus, HIminus: Single;
  v1, v2, sinv, cosv: Single;
  ButterfliesPerGroup: Integer;
begin
  ButterfliesPerGroup := FPoints div 2;

  endptr1 := buffer + FPoints * 2;

  { Forward butterfly pass }
  while ButterfliesPerGroup > 0 do
  begin
    A    := buffer;
    B    := buffer + ButterfliesPerGroup * 2;
    sptr := @FSinTable[0];

    while A < endptr1 do
    begin
      sinv := sptr^; Inc(sptr);
      cosv := sptr^; Inc(sptr);
      endptr2 := B;
      while A < endptr2 do
      begin
        v1 :=  B^  * cosv + B[1] * sinv;
        v2 :=  B^  * sinv - B[1] * cosv;
        B^  := A^  + v1;
        A^  := B^  - 2 * v1; Inc(A); Inc(B);
        B^  := A^  - v2;
        A^  := B^  + 2 * v2; Inc(A); Inc(B);
      end;
      A := B;
      B := B + ButterfliesPerGroup * 2;
    end;
    ButterfliesPerGroup := ButterfliesPerGroup shr 1;
  end;

  { Massage output to real-input spectrum form }
  br1 := @FBitReversed[1];
  br2 := @FBitReversed[FPoints - 1];

  while br1 < br2 do
  begin
    { The twiddle is the (sin, cos) pair stored at ADJACENT SinTable slots
      FBitReversed[i] and FBitReversed[i]+1 (see the constructor). The original
      Audacity reads `SinTable[*br1]` / `SinTable[*br1 + 1]`; `br1[1]` here would read
      SinTable[FBitReversed[i+1]] (a different bin's twiddle) -> the N/2-k mirror fold. }
    sinv := FSinTable[br1[0]];
    cosv := FSinTable[br1[0] + 1];
    A    := @buffer[br1^];
    B    := @buffer[br2^];

    HRminus := A^  - B^;
    HRplus  := HRminus + B^ * 2;
    HIminus := A[1] - B[1];
    HIplus  := HIminus + B[1] * 2;

    v1 :=  sinv * HRminus - cosv * HIplus;
    v2 :=  cosv * HRminus + sinv * HIplus;

    A^   := (HRplus  + v1) * Single(0.5);
    B^   := A^ - v1;
    A[1] := (HIminus + v2) * Single(0.5);
    B[1] := A[1] - HIminus;

    Inc(br1);
    Dec(br2);
  end;

  { Center bin conjugate. Original: `A = buffer + *br1 + 1` (= buffer[FBitReversed[c]+1]);
    `buffer + br1[1]` would offset by FBitReversed[c+1] instead. }
  A    := buffer + br1[0] + 1;
  A^   := -A^;

  { Pack DC and Nyquist into buffer[0..1] }
  v1         := buffer[0] - buffer[1];
  buffer[0]  := buffer[0] + buffer[1];
  buffer[1]  := v1;
end;

procedure TSpecFft.InverseRealFFTf(buffer: PSingle);
var
  A, B, sptr, endptr1, endptr2: PSingle;
  br1: PInteger;
  HRplus, HRminus, HIplus, HIminus: Single;
  v1, v2, sinv, cosv: Single;
  ButterfliesPerGroup: Integer;
begin
  ButterfliesPerGroup := FPoints div 2;

  { Massage input }
  A   := @buffer[2];
  B   := @buffer[FPoints * 2 - 2];
  br1 := @FBitReversed[1];

  while A < B do
  begin
    sinv := FSinTable[br1^];
    cosv := FSinTable[br1^ + 1];  { adjacent cos slot, not FBitReversed[i+1] (mirror bug) }

    HRminus := A^  - B^;
    HRplus  := HRminus + B^ * 2;
    HIminus := A[1] - B[1];
    HIplus  := HIminus + B[1] * 2;

    v1 :=  sinv * HRminus + cosv * HIplus;
    v2 :=  cosv * HRminus - sinv * HIplus;

    A^   := (HRplus  + v1) * Single(0.5);
    B^   := A^ - v1;
    A[1] := (HIminus - v2) * Single(0.5);
    B[1] := A[1] - HIminus;

    Inc(A, 2); Dec(B, 2);
    Inc(br1);
  end;

  A[1] := -A[1];

  v1 := 0.5 * (buffer[0] + buffer[1]);
  v2 := 0.5 * (buffer[0] - buffer[1]);
  buffer[0] := v1;
  buffer[1] := v2;

  { Inverse butterfly }
  endptr1 := @buffer[FPoints * 2];
  while ButterfliesPerGroup > 0 do
  begin
    A    := buffer;
    B    := @buffer[ButterfliesPerGroup * 2];
    sptr := @FSinTable[0];
    while A < endptr1 do
    begin
      sinv    := sptr^; Inc(sptr);
      cosv    := sptr^; Inc(sptr);
      endptr2 := B;
      while A < endptr2 do
      begin
        v1  :=  B^  * cosv - B[1] * sinv;
        v2  :=  B^  * sinv + B[1] * cosv;
        B^  := (A^  + v1) * Single(0.5);
        A^  :=  B^  - v1; Inc(A); Inc(B);
        B^  := (A^  + v2) * Single(0.5);
        A^  :=  B^  - v2; Inc(A); Inc(B);
      end;
      A := B;
      B := @B[ButterfliesPerGroup * 2];
    end;
    ButterfliesPerGroup := ButterfliesPerGroup shr 1;
  end;
end;

procedure TSpecFft.ReorderToFreq(buffer: PSingle; RealOut: PSingle; ImagOut: PSingle);
var
  i: Integer;
begin
  { DC and Nyquist bins stored in buffer[0] and buffer[1] }
  RealOut[0]         := buffer[0];
  ImagOut[0]         := 0.0;
  RealOut[FPoints]   := buffer[1];
  ImagOut[FPoints]   := 0.0;

  { Remaining bins via bit-reversal table }
  for i := 1 to FPoints - 1 do
  begin
    RealOut[i] := buffer[FBitReversed[i]    ];
    ImagOut[i] := buffer[FBitReversed[i] + 1];
  end;
end;

end.
