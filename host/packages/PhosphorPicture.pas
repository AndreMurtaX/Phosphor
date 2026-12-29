{******************************************************************************
  Phosphor BASIC -- picture files as bytes, without a widgetset

  MIT License. Copyright (c) 2026 Andre Murta.

  Four bytes a pixel, R G B A, rows from the top with nothing between them: what
  bitmap_load@ and the game package both start from.

  PNG, GIF AND BMP ARE DECODED HERE, and not by Free Pascal's readers, since
  2026-12-28. Those believe the file. A BMP that claims 100,000 palette colours wrote
  them over the heap; a GIF cut in an extension was read for ever, and one wrong byte
  in another ran off a table on the stack; a V5 BMP came out in the wrong colours. A
  picture comes from anywhere, so here every offset is checked against the bytes there
  are, and every loop ends with them. JPEG is still Free Pascal's (the IJG's decoder).

  A DAMAGED FILE IS NO PICTURE. Bytes missing, a checksum that does not match, a code
  that means nothing: nil, and not half a picture. A JPEG's own bits are the exception:
  its decoder makes something of whatever they say.

  THE SIZE IS JUDGED BEFORE THE MEMORY IS ASKED FOR: a file of 60 bytes may claim a
  picture of 60,000 by 60,000. AMay is asked with it, and refuses by raising
  EPictureRefused.
******************************************************************************}
unit PhosphorPicture;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, crc, zstream, FPImage, FPReadJPEG, FPWritePNG;

type
  EPictureRefused = class(Exception);
  TPictureMay = procedure(AWidth, AHeight: Int64) of object;

  TPicturePixels = class(TFPCustomImage)
  protected
    FMay: TPictureMay;
    procedure SetInternalColor(x, y: Integer; const Value: TFPColor); override;
    function GetInternalColor(x, y: Integer): TFPColor; override;
    procedure SetInternalPixel(x, y: Integer; Value: Integer); override;
    function GetInternalPixel(x, y: Integer): Integer; override;
  public
    Data: array of Byte;
    procedure SetSize(AWidth, AHeight: Integer); override;
    { Each colour times its own opacity. What a graphics card has to be given for the
      edge of a picture to blend with what is behind it, and not with the colour the
      invisible pixels beside it happen to hold. }
    procedure Premultiply;
  end;

{ nil when the bytes are no picture this program reads, or a damaged one. }
function ReadPicture(const ABytes: RawByteString; AMay: TPictureMay): TPicturePixels;
{ A PNG with no transparency. }
function PngOf(APixels: TPicturePixels): RawByteString;

implementation

type
  EPictureDamaged = class(Exception);
  TRgba = packed record R, G, B, A: Byte; end;
  PRgba = ^TRgba;
  TPictureColors = array[0..255] of TRgba;

const
  Black: TRgba = (R: 0; G: 0; B: 0; A: 255);

procedure Damaged;
begin
  raise EPictureDamaged.Create('damaged');
end;

procedure Need(AYes: Boolean); inline;
begin
  if not AYes then Damaged();
end;

// --- the pixels --------------------------------------------------------------

procedure TPicturePixels.SetSize(AWidth, AHeight: Integer);
begin
  Data := nil;
  if (AWidth > 0) and (AHeight > 0) then
  begin
    if Assigned(FMay) then FMay(AWidth, AHeight);
    if Int64(AWidth) * AHeight > High(LongInt) div 4 then
      raise EPictureRefused.Create('the picture is too large');
    SetLength(Data, Int64(AWidth) * AHeight * 4);
  end;
  inherited SetSize(AWidth, AHeight);
end;

procedure TPicturePixels.SetInternalColor(x, y: Integer; const Value: TFPColor);
begin
  with PRgba(@Data[(Int64(y) * Width + x) * 4])^ do
  begin
    R := Value.Red shr 8;
    G := Value.Green shr 8;
    B := Value.Blue shr 8;
    A := Value.Alpha shr 8;
  end;
end;

function TPicturePixels.GetInternalColor(x, y: Integer): TFPColor;
begin
  with PRgba(@Data[(Int64(y) * Width + x) * 4])^ do
  begin
    Result.Red := R * 257;
    Result.Green := G * 257;
    Result.Blue := B * 257;
    Result.Alpha := A * 257;
  end;
end;

{ No palette is kept: a reader that has one hands over the colour. }
procedure TPicturePixels.SetInternalPixel(x, y: Integer; Value: Integer);
begin
  if (Palette <> nil) and (Value >= 0) and (Value < Palette.Count) then
    SetInternalColor(x, y, Palette[Value]);
end;

function TPicturePixels.GetInternalPixel(x, y: Integer): Integer;
begin
  Result := 0;
end;

procedure TPicturePixels.Premultiply;
var
  p: PRgba;
  i: Integer;
begin
  if Data = nil then Exit;
  p := @Data[0];
  for i := 1 to Width * Height do
  begin
    if p^.A <> 255 then
    begin
      p^.R := (p^.R * p^.A + 127) div 255;
      p^.G := (p^.G * p^.A + 127) div 255;
      p^.B := (p^.B * p^.A + 127) div 255;
    end;
    Inc(p);
  end;
end;

// --- reading bytes -----------------------------------------------------------

type
  { The file, and a place in it that cannot pass its end. Offsets count from 0. }
  TBytesIn = record
    P: PByte;
    Size, Pos: Int64;
  end;

function At(const F: TBytesIn; AOffset: Int64): Byte;
begin
  Need((AOffset >= 0) and (AOffset < F.Size));
  Result := F.P[AOffset];
end;

function Le16(const F: TBytesIn; AOffset: Int64): Int64;
begin
  Result := At(F, AOffset) or (Int64(At(F, AOffset + 1)) shl 8);
end;

function Le32(const F: TBytesIn; AOffset: Int64): Int64;
begin
  Result := Le16(F, AOffset) or (Le16(F, AOffset + 2) shl 16);
end;

function Be32(const F: TBytesIn; AOffset: Int64): Int64;
begin
  Result := (Int64(At(F, AOffset)) shl 24) or (Int64(At(F, AOffset + 1)) shl 16) or
            (Int64(At(F, AOffset + 2)) shl 8) or At(F, AOffset + 3);
end;

function Next(var F: TBytesIn): Byte;
begin
  Result := At(F, F.Pos);
  Inc(F.Pos);
end;

{ A sample of ABits bits, the AIndex-th of a row packed from the high bit down. }
function Packed_(ARow: PByte; AIndex: Int64; ABits: Integer): Byte; inline;
begin
  Result := (ARow[AIndex * ABits shr 3] shr (8 - ABits - (AIndex * ABits and 7))) and
            ((1 shl ABits) - 1);
end;

// --- PNG ---------------------------------------------------------------------

{ RFC 2083 (PNG 1.2). }
procedure ReadPng(var F: TBytesIn; APic: TPicturePixels);
const
  Passes: array[0..6, 0..3] of Integer = ((0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8),
    (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2));    // x, y, step x, step y
var
  colors: TPictureColors;
  count, clears, i: Integer;
  clear: array[0..2] of Integer;
  keyed: Boolean;
  w, h, len, x, y, x0, y0, dx, dy, pw, ph, r: Int64;
  bits, kind, samples, bpp, pass, passn: Integer;
  name: LongWord;
  src: TMemoryStream;
  inflate: TDecompressionStream;
  row, above, swap: array of Byte;
  bytes: Int64;
  filter: Byte;
  out_: PRgba;
  a, b, c, pa, pb, pc: Integer;
  s: PByte;

  function Unscaled(AIndex: Int64): Integer;             // a whole sample, 16 bits too
  begin
    if bits = 16 then Result := (s[AIndex * 2] shl 8) or s[AIndex * 2 + 1]
    else if bits = 8 then Result := s[AIndex]
    else Result := Packed_(s, AIndex, bits);
  end;

  function ToByte(AValue: Integer): Byte;
  begin
    case bits of
      16: Result := AValue shr 8;
      8: Result := AValue;
    else Result := AValue * 255 div ((1 shl bits) - 1);
    end;
  end;

begin
  F.Pos := 8;
  Need((Be32(F, 8) = 13) and (Be32(F, 12) = $49484452));     // IHDR is first
  w := Be32(F, 16);
  h := Be32(F, 20);
  bits := At(F, 24);
  kind := At(F, 25);
  Need((w > 0) and (h > 0) and (w <= High(LongInt)) and (h <= High(LongInt)));
  Need((At(F, 26) = 0) and (At(F, 27) = 0) and (At(F, 28) <= 1));
  case kind of
    0: samples := 1;
    2: samples := 3;
    3: samples := 1;
    4: samples := 2;
    6: samples := 4;
  else
    samples := 0;
    Damaged();
  end;
  case bits of
    1, 2, 4: Need((kind = 0) or (kind = 3));
    8: ;
    16: Need(kind <> 3);
  else Damaged();
  end;
  for i := 0 to 255 do colors[i] := Black;
  count := 0;
  clears := 0;
  keyed := False;
  FillChar(clear, SizeOf(clear), 0);
  src := TMemoryStream.Create;
  inflate := nil;
  try
    repeat
      len := Be32(F, F.Pos);
      name := Be32(F, F.Pos + 4);
      Need(F.Pos + 12 + len <= F.Size);
      Need(crc32(crc32(0, nil, 0), @F.P[F.Pos + 4], len + 4) = LongWord(Be32(F, F.Pos + 8 + len)));
      case name of
        $504C5445:                                            // PLTE
          begin
            Need((len mod 3 = 0) and (len <= 768));
            count := len div 3;
            for i := 0 to count - 1 do
            begin
              colors[i].R := F.P[F.Pos + 8 + i * 3];
              colors[i].G := F.P[F.Pos + 9 + i * 3];
              colors[i].B := F.P[F.Pos + 10 + i * 3];
            end;
          end;
        $74524E53:                                            // tRNS
          if kind = 3 then
            for i := 0 to len - 1 do
            begin
              if i < 256 then colors[i].A := F.P[F.Pos + 8 + i];
            end
          else if (kind = 0) or (kind = 2) then
          begin
            clears := samples;
            Need(len >= clears * 2);
            for i := 0 to clears - 1 do
              clear[i] := (F.P[F.Pos + 8 + i * 2] shl 8) or F.P[F.Pos + 9 + i * 2];
            keyed := True;
          end;
        $49444154: src.WriteBuffer(F.P[F.Pos + 8], len);      // IDAT
      end;
      F.Pos := F.Pos + 12 + len;
    until (name = $49454E44) or (F.Pos >= F.Size);            // IEND
    Need((src.Size > 0) and ((kind <> 3) or (count > 0)));
    APic.SetSize(w, h);
    src.Position := 0;
    inflate := TDecompressionStream.Create(src);
    bpp := (bits * samples + 7) div 8;
    if At(F, 28) = 1 then passn := 6 else passn := 0;
    for pass := 0 to passn do
    begin
      if passn = 0 then begin x0 := 0; y0 := 0; dx := 1; dy := 1; end
      else
      begin
        x0 := Passes[pass, 0]; y0 := Passes[pass, 1];
        dx := Passes[pass, 2]; dy := Passes[pass, 3];
      end;
      pw := (w - x0 + dx - 1) div dx;
      ph := (h - y0 + dy - 1) div dy;
      if (pw <= 0) or (ph <= 0) then Continue;
      bytes := (pw * bits * samples + 7) div 8;
      row := nil;
      above := nil;
      SetLength(row, bytes);
      SetLength(above, bytes);
      for r := 0 to ph - 1 do
      begin
        Need(inflate.Read(filter, 1) = 1);
        Need(inflate.Read(row[0], bytes) = bytes);
        case filter of
          0: ;
          1: for i := bpp to bytes - 1 do row[i] := Byte(row[i] + row[i - bpp]);
          2: for i := 0 to bytes - 1 do row[i] := Byte(row[i] + above[i]);
          3: for i := 0 to bytes - 1 do
             begin
               if i >= bpp then a := row[i - bpp] else a := 0;
               row[i] := Byte(row[i] + (a + above[i]) div 2);
             end;
          4: for i := 0 to bytes - 1 do
             begin
               if i >= bpp then begin a := row[i - bpp]; c := above[i - bpp]; end
               else begin a := 0; c := 0; end;
               b := above[i];
               pa := Abs(b - c);
               pb := Abs(a - c);
               pc := Abs(a + b - 2 * c);
               if (pa <= pb) and (pa <= pc) then row[i] := Byte(row[i] + a)
               else if pb <= pc then row[i] := Byte(row[i] + b)
               else row[i] := Byte(row[i] + c);
             end;
        else Damaged();
        end;
        s := @row[0];
        y := y0 + r * dy;
        for x := 0 to pw - 1 do
        begin
          out_ := @APic.Data[(y * w + x0 + x * dx) * 4];
          case kind of
            0: begin
                 a := Unscaled(x);
                 out_^.R := ToByte(a);
                 out_^.G := out_^.R;
                 out_^.B := out_^.R;
                 out_^.A := 255;
                 if keyed and (a = clear[0]) then out_^.A := 0;
               end;
            2: begin
                 a := Unscaled(x * 3);
                 b := Unscaled(x * 3 + 1);
                 c := Unscaled(x * 3 + 2);
                 out_^.R := ToByte(a);
                 out_^.G := ToByte(b);
                 out_^.B := ToByte(c);
                 out_^.A := 255;
                 if keyed and (a = clear[0]) and (b = clear[1]) and (c = clear[2]) then out_^.A := 0;
               end;
            3: out_^ := colors[Unscaled(x)];                  // past the palette is black
            4: begin
                 out_^.R := ToByte(Unscaled(x * 2));
                 out_^.G := out_^.R;
                 out_^.B := out_^.R;
                 out_^.A := ToByte(Unscaled(x * 2 + 1));
               end;
            6: if bits = 8 then out_^ := PRgba(@s[x * 4])^
               else
               begin
                 out_^.R := s[x * 8];
                 out_^.G := s[x * 8 + 2];
                 out_^.B := s[x * 8 + 4];
                 out_^.A := s[x * 8 + 6];
               end;
          end;
        end;
        swap := above;
        above := row;
        row := swap;
      end;
    end;
  finally
    inflate.Free;
    src.Free;
  end;
end;

// --- GIF ---------------------------------------------------------------------

{ The first frame of a GIF89a, on the screen it belongs to. A frame that reaches past
  its screen makes the screen larger, as browsers do; what no frame covers is clear. }
procedure ReadGif(var F: TBytesIn; APic: TPicturePixels);
var
  colors: TPictureColors;
  count: Integer;
  clear: Integer;

  procedure ReadColors(AFlags: Byte);
  var
    i: Integer;
  begin
    if AFlags and $80 = 0 then Exit;
    count := 2 shl (AFlags and 7);
    for i := 0 to 255 do colors[i] := Black;
    for i := 0 to count - 1 do
    begin
      colors[i].R := Next(F);
      colors[i].G := Next(F);
      colors[i].B := Next(F);
    end;
  end;

  procedure SkipBlocks;
  var
    n: Byte;
  begin
    repeat
      n := Next(F);
      F.Pos := F.Pos + n;                 // Next refuses a place past the end
    until n = 0;
  end;

var
  prefix: array[0..4095] of Word;
  suffix: array[0..4095] of Byte;
  stack: array[0..4096] of Byte;
  held, room, first, code, was, incoming, sp, bits, nbits: Integer;
  acc: LongWord;
  left, top, fw, fh, sw, sh, x, y, row, pass: Int64;
  flags, start: Byte;
  size, stop, free_: Integer;
  interlaced: Boolean;

  function Code_: Integer;
  begin
    while nbits < bits do
    begin
      if room = 0 then
      begin
        room := Next(F);
        Need(room > 0);                   // the data ended before the picture did
      end;
      acc := acc or (LongWord(Next(F)) shl nbits);
      Inc(nbits, 8);
      Dec(room);
    end;
    Result := acc and ((1 shl bits) - 1);
    acc := acc shr bits;
    Dec(nbits, bits);
  end;

  procedure Put(AIndex: Byte);
  begin
    if (AIndex <> clear) then
      PRgba(@APic.Data[((top + row) * APic.Width + left + x) * 4])^ := colors[AIndex];
    Inc(x);
    Inc(held);
    if x < fw then Exit;
    x := 0;
    Inc(y);
    if not interlaced then row := y
    else
    begin
      if pass = 0 then row := row + 8
      else row := row + (16 shr pass);
      while (row >= fh) and (pass < 3) do
      begin
        Inc(pass);
        row := 8 shr pass;
      end;
    end;
  end;

begin
  F.Pos := 13;
  sw := Le16(F, 6);
  sh := Le16(F, 8);
  count := 0;
  clear := -1;
  ReadColors(At(F, 10));
  repeat
    start := Next(F);
    if start = $21 then
    begin
      if Next(F) = $F9 then
      begin
        Need(At(F, F.Pos) >= 4);
        if At(F, F.Pos + 1) and 1 = 1 then clear := At(F, F.Pos + 4);
      end;
      SkipBlocks();
    end
    else Need(start = $2C);               // $3B, the end, before any picture
  until start = $2C;
  left := Le16(F, F.Pos);
  top := Le16(F, F.Pos + 2);
  fw := Le16(F, F.Pos + 4);
  fh := Le16(F, F.Pos + 6);
  flags := At(F, F.Pos + 8);
  F.Pos := F.Pos + 9;
  Need((fw > 0) and (fh > 0));
  ReadColors(flags);
  Need(count > 0);
  interlaced := flags and $40 <> 0;
  if left + fw > sw then sw := left + fw;
  if top + fh > sh then sh := top + fh;
  size := Next(F);
  Need((size >= 1) and (size <= 8));
  APic.SetSize(sw, sh);

  stop := (1 shl size) + 1;
  bits := size + 1;
  free_ := stop + 1;
  was := -1;
  first := 0;
  acc := 0;
  nbits := 0;
  room := 0;
  held := 0;
  x := 0; y := 0; row := 0; pass := 0;
  for code := 0 to (1 shl size) - 1 do begin prefix[code] := 0; suffix[code] := code; end;
  while held < fw * fh do
  begin
    code := Code_();
    if code = stop - 1 then
    begin
      bits := size + 1;
      free_ := stop + 1;
      was := -1;
      Continue;
    end;
    Need(code <> stop);
    if was < 0 then
    begin
      Need(code < stop - 1);
      first := code;
      was := code;
      Put(code);
      Continue;
    end;
    incoming := code;
    sp := 0;
    if code >= free_ then
    begin
      Need(code = free_);
      stack[0] := first;
      sp := 1;
      code := was;
    end;
    while code > stop do
    begin
      Need(sp <= High(stack));
      stack[sp] := suffix[code];
      Inc(sp);
      code := prefix[code];
    end;
    Need((code < stop - 1) and (sp <= High(stack)));
    first := code;
    stack[sp] := first;
    Inc(sp);
    if free_ <= 4095 then
    begin
      prefix[free_] := was;
      suffix[free_] := first;
      Inc(free_);
      if (free_ = 1 shl bits) and (bits < 12) then Inc(bits);
    end;
    was := incoming;
    while (sp > 0) and (held < fw * fh) do
    begin
      Dec(sp);
      Put(stack[sp]);
    end;
  end;
end;

// --- BMP ---------------------------------------------------------------------

{ The 12-byte OS/2 header and the 40-byte one with all that grew after it: V2 to V5.
  In a file of 32 bits with no masks the fourth byte means nothing (every program that
  writes one leaves something else there), so only a mask that names it makes alpha. }
procedure ReadBmp(var F: TBytesIn; APic: TPicturePixels);
var
  colors: TPictureColors;
  mask: array[0..3] of LongWord;
  shift, most: array[0..3] of LongWord;
  base, head, w, h, stride, used, x, y, i, n, v: Int64;
  bits, how, entry, count: Integer;
  fromTop, some: Boolean;
  out_: PRgba;
  line: PByte;

  function RowAt(AFileRow: Int64): Int64;
  begin
    if fromTop then Result := AFileRow else Result := h - 1 - AFileRow;
  end;

  function Channel(APixel: LongWord; AWhich: Integer): Byte;
  begin
    if most[AWhich] = 0 then Exit(0);
    Result := Int64((APixel and mask[AWhich]) shr shift[AWhich]) * 255 div most[AWhich];
  end;

  procedure Put(AX, AFileRow: Int64; AIndex: Byte);
  begin
    if (AX < w) and (AFileRow < h) then
      PRgba(@APic.Data[(RowAt(AFileRow) * w + AX) * 4])^ := colors[AIndex];
  end;

  { [MS-WMF] 3.1.6. What it jumps over keeps colour 0. }
  procedure RunLengths;
  var
    a, b, k: Integer;
    c: Byte;
  begin
    for k := 0 to w * h - 1 do PRgba(@APic.Data[Int64(k) * 4])^ := colors[0];
    F.Pos := base;
    x := 0;
    y := 0;
    while y < h do
    begin
      a := Next(F);
      b := Next(F);
      if a > 0 then
      begin
        for k := 0 to a - 1 do
        begin
          if bits = 8 then c := b
          else if Odd(k) then c := b and 15
          else c := b shr 4;
          Put(x, y, c);
          Inc(x);
        end;
        Continue;
      end;
      case b of
        0: begin x := 0; Inc(y); end;
        1: Exit;
        2: begin x := x + Next(F); y := y + Next(F); end;
      else
        for k := 0 to b - 1 do
        begin
          if bits = 8 then c := Next(F)
          else if Odd(k) then c := At(F, F.Pos - 1) and 15
          else c := Next(F) shr 4;
          Put(x, y, c);
          Inc(x);
        end;
        if bits = 8 then a := b else a := (b + 1) div 2;
        if Odd(a) then Inc(F.Pos);
      end;
    end;
  end;

begin
  base := Le32(F, 10);
  head := Le32(F, 14);
  Need((head = 12) or ((head >= 40) and (head <= 4096)));
  how := 0;
  used := 0;
  if head = 12 then
  begin
    w := Le16(F, 18);
    h := Le16(F, 20);
    bits := Le16(F, 24);
    fromTop := False;
    entry := 3;
  end
  else
  begin
    w := LongInt(Le32(F, 18));
    h := LongInt(Le32(F, 22));
    fromTop := h < 0;
    h := Abs(h);
    bits := Le16(F, 28);
    how := Le32(F, 30);
    used := Le32(F, 46);
    entry := 4;
  end;
  Need((w > 0) and (h > 0) and (bits in [1, 4, 8, 16, 24, 32]));
  Need((how = 0) or ((how = 1) and (bits = 8)) or ((how = 2) and (bits = 4)) or
       ((how in [3, 6]) and (bits in [16, 32])));
  { The same place in the file, after a header of 40 bytes or inside a longer one. }
  FillChar(mask, SizeOf(mask), 0);
  if how in [3, 6] then
  begin
    for i := 0 to 2 do mask[i] := Le32(F, 54 + i * 4);
    if (how = 6) or (head >= 56) then mask[3] := Le32(F, 66);
  end
  else if bits = 16 then begin mask[0] := $7C00; mask[1] := $3E0; mask[2] := $1F; end
  else if bits = 32 then begin mask[0] := $FF0000; mask[1] := $FF00; mask[2] := $FF; end;
  for i := 0 to 3 do
  begin
    shift[i] := 0;
    most[i] := mask[i];
    if mask[i] <> 0 then
    begin
      shift[i] := BsfDWord(mask[i]);
      most[i] := mask[i] shr shift[i];
    end;
  end;
  for i := 0 to 255 do colors[i] := Black;
  if bits <= 8 then
  begin
    n := 14 + head;
    count := 1 shl bits;
    if (used > 0) and (used < count) then count := used;
    if base > n then                       // no more of them than there is room for
      if (base - n) div entry < count then count := (base - n) div entry;
    for i := 0 to count - 1 do
    begin
      colors[i].B := At(F, n + i * entry);
      colors[i].G := At(F, n + i * entry + 1);
      colors[i].R := At(F, n + i * entry + 2);
    end;
  end;
  stride := (w * bits + 31) div 32 * 4;
  if how in [0, 3, 6] then
    Need(base + stride * (h - 1) + (w * bits + 7) div 8 <= F.Size)
  else
    Need(base < F.Size);
  APic.SetSize(w, h);
  if how in [1, 2] then begin RunLengths(); Exit; end;
  some := False;
  for y := 0 to h - 1 do
  begin
    line := @F.P[base + y * stride];
    out_ := @APic.Data[RowAt(y) * w * 4];
    for x := 0 to w - 1 do
    begin
      case bits of
        24:
          begin
            out_^.B := line[x * 3];
            out_^.G := line[x * 3 + 1];
            out_^.R := line[x * 3 + 2];
            out_^.A := 255;
          end;
        16, 32:
          begin
            if bits = 16 then v := line[x * 2] or (line[x * 2 + 1] shl 8)
            else v := line[x * 4] or (line[x * 4 + 1] shl 8) or (line[x * 4 + 2] shl 16) or
                      (Int64(line[x * 4 + 3]) shl 24);
            out_^.R := Channel(v, 0);
            out_^.G := Channel(v, 1);
            out_^.B := Channel(v, 2);
            out_^.A := 255;
            if mask[3] <> 0 then
            begin
              out_^.A := Channel(v, 3);
              some := some or (out_^.A <> 0);
            end;
          end;
      else
        out_^ := colors[Packed_(line, x, bits)];
      end;
      Inc(out_);
    end;
  end;
  { A mask for the opacity and none in any pixel: a program that names the byte and does
    not fill it. Taken at its word, the picture would be invisible. }
  if (mask[3] <> 0) and not some then
  begin
    out_ := @APic.Data[0];
    for i := 1 to w * h do begin out_^.A := 255; Inc(out_); end;
  end;
end;

// --- JPEG --------------------------------------------------------------------

{ Its decoder fills with grey what a file cut short has not got, and writes that on the
  console. So the end is looked for first: from the scan on, since a thumbnail before it
  has an end of its own. }
procedure ReadJpeg(var F: TBytesIn; APic: TPicturePixels);
var
  data: TMemoryStream;
  reader: TFPReaderJPEG;
  marker: Byte;
begin
  F.Pos := 2;
  repeat
    Need(Next(F) = $FF);
    repeat marker := Next(F) until marker <> $FF;
    if (marker >= $D0) and (marker <= $D8) then Continue;
    Need((marker <> $D9) and (marker > 1));
    F.Pos := F.Pos + (Int64(At(F, F.Pos)) shl 8) + At(F, F.Pos + 1);
  until marker = $DA;
  while not ((At(F, F.Pos) = $FF) and (At(F, F.Pos + 1) = $D9)) do Inc(F.Pos);
  data := TMemoryStream.Create;
  reader := TFPReaderJPEG.Create;
  try
    data.WriteBuffer(F.P^, F.Size);
    data.Position := 0;
    APic.LoadFromStream(data, reader);
  finally
    reader.Free;
    data.Free;
  end;
end;

// --- the door ----------------------------------------------------------------

function ReadPicture(const ABytes: RawByteString; AMay: TPictureMay): TPicturePixels;
var
  f: TBytesIn;
begin
  Result := nil;
  if Length(ABytes) < 14 then Exit;
  f.P := @ABytes[1];
  f.Size := Length(ABytes);
  f.Pos := 0;
  Result := TPicturePixels.Create(0, 0);
  Result.FMay := AMay;
  try
    if (Be32(f, 0) = $89504E47) and (Be32(f, 4) = $0D0A1A0A) then ReadPng(f, Result)
    else if (Be32(f, 0) = $47494638) and (f.P[4] in [$37, $39]) and (f.P[5] = $61) then ReadGif(f, Result)
    else if (f.P[0] = $42) and (f.P[1] = $4D) then ReadBmp(f, Result)
    else if (f.P[0] = $FF) and (f.P[1] = $D8) and (f.P[2] = $FF) then ReadJpeg(f, Result);
    if Result.Data = nil then FreeAndNil(Result);
  except
    on E: Exception do
    begin
      FreeAndNil(Result);
      if (E is EPictureRefused) or (E is EOutOfMemory) then raise;
    end;
  end;
end;

function PngOf(APixels: TPicturePixels): RawByteString;
var
  data: TMemoryStream;
  writer: TFPWriterPNG;
begin
  Result := '';
  data := TMemoryStream.Create;
  writer := TFPWriterPNG.Create;
  try
    writer.Indexed := False;
    writer.WordSized := False;
    writer.UseAlpha := False;
    APixels.SaveToStream(data, writer);
    SetLength(Result, data.Size);
    if data.Size > 0 then Move(data.Memory^, Result[1], data.Size);
  finally
    writer.Free;
    data.Free;
  end;
end;

end.
