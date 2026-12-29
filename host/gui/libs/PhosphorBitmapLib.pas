{******************************************************************************
  Phosphor BASIC -- pictures as bitmaps (a GUI package under host/gui/libs)

  MIT License. Copyright (c) 2026 Andre Murta.

    bitmap_load@(path$)             a PNG, JPEG, BMP or GIF file, as a bitmap
    bitmap_save@(bm@, path$)        .png, .jpg/.jpeg or .bmp, by extension
    bitmap_transparent@(bm@, color) every pixel of that colour becomes transparent
    bitmap_flatten@(bm@, color)     opaque again, over that colour
    bitmap_istransparent?(bm@)
    canvas_draw@(surf@, bm@, x, y [, w, h, opacity])

  TRANSPARENCY IS A PLANE OF ITS OWN, one byte a pixel beside an ordinary opaque
  bitmap. The three widgetsets do not agree on what a line or a text drawn on a
  32-bit bitmap does to its alpha, so a bitmap that has the plane is never drawn
  on: PhosphorCanvasLib refuses it until bitmap_flatten@. The widgetset sees the
  alpha only in Shown, a copy made to be drawn FROM, which all three do alike.

  FILES ARE DECODED BY PhosphorPicture and never by the widgetset, so the same file
  gives the same pixels everywhere. What a file is, is asked of the file and not of its
  name.
******************************************************************************}
unit PhosphorBitmapLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Types, Controls, ExtCtrls, Graphics, IntfGraphics, GraphType, LCLType,
  FPImage,
  FPWritePNG, FPWriteJPEG, FPWriteBMP,
  PhosphorValue, PhosphorErrors, PhosphorBudget, PhosphorRegistry, PhosphorGuiCore, PhosphorSandbox,
  PhosphorIoLib, PhosphorPicture;

type
  { What every bitmap@ handle holds. }
  TPhosphorBitmap = class(TBitmap)
  private
    FAlpha: TBytes;       // row by row; empty when the bitmap is opaque
    FShown: TBitmap;      // the pixels and the plane together, made when asked for
    function Joined(AOpacity: Integer): TLazIntfImage;
    procedure Split(AImg: TLazIntfImage);
  public
    destructor Destroy; override;
    function HasAlpha: Boolean;
    { What to draw from: itself, or the copy that carries the alpha. }
    function Source: TBitmap;
  end;

{ The picture of ANY bitmap handle, to draw from or to hand to a control. }
function BitmapSource(B: TBitmap): TBitmap;
{ False, and gui_error 1, when B has transparency and so cannot be drawn on. }
function BitmapDrawable(B: TBitmap): Boolean;

{ AColor over ACanvas, half transparent as AOpacity says, wherever AShape is dark inside
  AWithin. The two have one origin. }
procedure DrawVeil(ACanvas: TCanvas; AShape: TBitmap; const AWithin: TRect; AColor: TColor;
                   AOpacity: Byte);

{ The canvas of any surface canvas_* draws on; False, recorded, when there is none. }
function GuiSurfaceCanvas(AId: Int64; out C: TCanvas): Boolean;

{ The pixels of a bitmap that has some, with its transparency: the caller's to free. }
function PixelsOfBitmap(B: TBitmap): TPicturePixels;

{ Whether a file this program may read begins as a GIF does. }
function IsGifFile(const APath: String): Boolean;
{ The picture in a file the sandbox lets this program read, as a bitmap that belongs to
  the caller and is on the ledger, for AWhat. nil is gui_error() ANoFile or ADamaged,
  or E when it is too large. GuiCredit it before freeing it. AToKeep is False when only
  its Source outlives the call: that is one surface, with transparency too. }
function BitmapOfFile(const AWhat, APath: String; ANoFile, ADamaged: Integer;
                      AToKeep: Boolean; out E: TPhosphorError): TPhosphorBitmap;

procedure RegisterBitmapFuncs(Reg: TPhosphorRegistry);

implementation

const
  ERR_BAD_HANDLE     = 1;
  ERR_FILE_NOT_FOUND = 6;
  ERR_FILE_FAILED    = 7;

type
  { The layout NewImage asks for. On macOS the red comes first: the LCL multiplies the
    colours by the alpha, which Cocoa's drawing takes for granted, in that order only. In
    the other, half a red over green came out (255, 127, 0) and soft edges glowed. }
  {$ifdef DARWIN}
  TPixel = packed record R, G, B, A: Byte; end;
  {$else}
  TPixel = packed record B, G, R, A: Byte; end;
  {$endif}
  PPixel = ^TPixel;

function Layout(AW, AH: Integer): TRawImageDescription;
begin
  {$ifdef DARWIN}
  Result.Init_BPP32_R8G8B8A8_BIO_TTB(AW, AH);
  {$else}
  Result.Init_BPP32_B8G8R8A8_BIO_TTB(AW, AH);
  {$endif}
end;

function NewImage(AW, AH: Integer): TLazIntfImage;
begin
  Result := TLazIntfImage.Create(0, 0);
  Result.DataDescription := Layout(AW, AH);
end;

function RowOf(AImg: TLazIntfImage; Y: Integer): PPixel;
begin
  Result := PPixel(AImg.GetDataLineStart(Y));
end;

function HasPixels(B: TBitmap): Boolean;
begin
  Result := (B.Width > 0) and (B.Height > 0);
end;

{ B's pixels, all opaque. The surface comes as the widgetset keeps it, so it is
  read through the image that knows how, and lands in the one layout above. }
function PixelsOf(B: TBitmap): TLazIntfImage;
var
  raw: TLazIntfImage;
  x, y: Integer;
  p: PPixel;
begin
  B.Canvas.GetUpdatedHandle([csHandleValid]);      // a size alone has no pixels yet
  Result := NewImage(B.Width, B.Height);
  try
    raw := B.CreateIntfImage();
    try
      Result.CopyPixels(raw);
    finally
      raw.Free;
    end;
    for y := 0 to Result.Height - 1 do
    begin
      p := RowOf(Result, y);
      for x := 0 to Result.Width - 1 do begin p^.A := 255; Inc(p); end;
    end;
  except
    Result.Free;
    raise;
  end;
end;

// --- TPhosphorBitmap ---------------------------------------------------------

destructor TPhosphorBitmap.Destroy;
begin
  FreeAndNil(FShown);
  inherited Destroy;
end;

function TPhosphorBitmap.HasAlpha: Boolean;
begin
  Result := Length(FAlpha) > 0;
end;

// The colours and the plane in one image, the plane scaled by AOpacity.
function TPhosphorBitmap.Joined(AOpacity: Integer): TLazIntfImage;
var
  x, y, i: Integer;
  p: PPixel;
begin
  Result := PixelsOf(Self);
  i := 0;
  for y := 0 to Result.Height - 1 do
  begin
    p := RowOf(Result, y);
    for x := 0 to Result.Width - 1 do
    begin
      if HasAlpha() then p^.A := (FAlpha[i] * AOpacity + 127) div 255
      else p^.A := AOpacity;
      Inc(p);
      Inc(i);
    end;
  end;
end;

{ Take AImg's colours, and its alpha as the plane if any of it is not solid. The
  surface is made as bitmap@ makes one, so the widgetset cannot tell them apart. }
procedure TPhosphorBitmap.Split(AImg: TLazIntfImage);
var
  x, y, i: Integer;
  p: PPixel;
  solid: Boolean;
  own: TLazIntfImage;
begin
  FreeAndNil(FShown);
  SetLength(FAlpha, AImg.Width * AImg.Height);
  solid := True;
  i := 0;
  for y := 0 to AImg.Height - 1 do
  begin
    p := RowOf(AImg, y);
    for x := 0 to AImg.Width - 1 do
    begin
      FAlpha[i] := p^.A;
      if p^.A <> 255 then solid := False;
      p^.A := 255;
      Inc(p);
      Inc(i);
    end;
  end;
  if solid then FAlpha := nil;
  if (Width <> AImg.Width) or (Height <> AImg.Height) then SetSize(AImg.Width, AImg.Height);
  Canvas.GetUpdatedHandle([csHandleValid]);
  own := CreateIntfImage();
  try
    own.CopyPixels(AImg);
    LoadFromIntfImage(own);
  finally
    own.Free;
  end;
end;

function TPhosphorBitmap.Source: TBitmap;
var
  img: TLazIntfImage;
begin
  if not HasAlpha() then Exit(Self);
  if FShown = nil then
  begin
    img := Joined(255);
    try
      FShown := TBitmap.Create;
      FShown.LoadFromIntfImage(img);
    finally
      img.Free;
    end;
  end;
  Result := FShown;
end;

function BitmapSource(B: TBitmap): TBitmap;
begin
  if B is TPhosphorBitmap then Result := TPhosphorBitmap(B).Source() else Result := B;
end;

procedure DrawVeil(ACanvas: TCanvas; AShape: TBitmap; const AWithin: TRect; AColor: TColor;
                   AOpacity: Byte);
var
  img: TLazIntfImage;
  veil: TBitmap;
  x, y: Integer;
  p: PPixel;
  dark, any: Boolean;
begin
  if not HasPixels(AShape) then Exit;
  any := False;
  AColor := ColorToRGB(AColor);
  img := PixelsOf(AShape);
  try
    for y := 0 to img.Height - 1 do
    begin
      p := RowOf(img, y);
      for x := 0 to img.Width - 1 do
      begin
        dark := (p^.G < 128) and PtInRect(AWithin, Point(x, y));
        any := any or dark;
        p^ := Default(TPixel);
        if dark then
        begin
          p^.R := Red(AColor);
          p^.G := Green(AColor);
          p^.B := Blue(AColor);
          p^.A := AOpacity;
        end;
        Inc(p);
      end;
    end;
    if not any then Exit;                // to some widgetsets, all clear is all black
    veil := TBitmap.Create;
    try
      veil.LoadFromIntfImage(img);
      ACanvas.Draw(0, 0, veil);
    finally
      veil.Free;
    end;
  finally
    img.Free;
  end;
end;

function BitmapDrawable(B: TBitmap): Boolean;
begin
  Result := not ((B is TPhosphorBitmap) and TPhosphorBitmap(B).HasAlpha());
  if not Result then GGuiError := ERR_BAD_HANDLE;
end;

function Bmp(AId: Int64; out B: TPhosphorBitmap): Boolean;
var
  o: TObject;
begin
  Result := GuiResolveObj(AId, TPhosphorBitmap, o);
  if Result then B := TPhosphorBitmap(o) else B := nil;
end;

{ ANY surface that has a canvas: an off-screen bitmap@, or a live paintbox@. The
  drawing primitives used to resolve a TBitmap and nothing else, which is why
  paintbox@ could not exist -- the whole immediate-mode API was tied to a buffer.
  One resolver, three kinds of target, the same calls for both.

  RESOLVE ONCE, THEN DISPATCH ON THE CLASS -- the shape PhosphorTreeListLib,
  PhosphorMenuLib and PhosphorImageLib already use for a handle with several legal
  kinds. This is not a tidy-up; the probing version broke the defining promise of
  gui_error(). It asked GuiResolveObj for TBitmap, then TPaintBox, then
  TCustomControl, writing `GGuiError := 0` between attempts to undo the wrong-class
  error its own failed probe had just recorded. That blanket zero could not tell
  the error IT had caused from the one the PROGRAM had recorded earlier, so any
  successful drawing call on a paint box or a windowed control erased the caller's
  history -- and the slot is documented sticky: "Nothing clears it but
  gui_clearerror() -- a later successful call does not" (docs/libraries/gui-core.md),
  which is what makes "read it once after the whole sequence" a legal shape. Ten
  handle kinds reached the erasing branch, not the two the report named.

  A resolver that never records a failure it intends to recover from has nothing to
  erase. The three targets are disjoint -- TBitmap is a TGraphic, TPaintBox a
  TGraphicControl, TCustomControl a TWinControl -- so one TPersistent resolve and an
  `is` chain answers exactly what three probes answered, minus the erasure. }
function GuiSurfaceCanvas(AId: Int64; out C: TCanvas): Boolean;
var o: TObject;
begin
  C := nil;
  Result := False;
  o := nil;
  // Fabricated, freed, or not a GUI handle at all: recorded by the resolver itself.
  if not GuiResolveObj(AId, TPersistent, o) then Exit;
  if o is TBitmap then
  begin
    if not BitmapDrawable(TBitmap(o)) then Exit;
    C := TBitmap(o).Canvas;
  end
  else if o is TPaintBox then
    C := TPaintBox(o).Canvas
  // Any windowed control that paints itself: a drawgrid@ handed to its own
  // OnDrawCell handler, a stringgrid@, anything else with a surface. TCustomControl
  // publishes Canvas, which is exactly the property this resolver is looking for.
  else if o is TCustomControl then
    C := TCustomControl(o).Canvas
  else
  begin
    GGuiError := 1;   // a live handle, but nothing that owns a canvas
    Exit;
  end;
  Result := True;
end;

{ What a bitmap of this size holds: one surface, and with transparency a second one
  (Shown) and the plane, a byte a pixel. }
function Cost(AW, AH: Int64; AAlpha: Boolean): Int64;
begin
  Result := GuiSurfaceBytes(AW, AH);
  if AAlpha and (Result < High(Int64) div 4) then Result := Result * 2 + AW * AH;
end;

function SizeText(AW, AH: Int64): String;
begin
  Result := Format('bitmap %d x %d', [AW, AH]);
end;

// --- files -------------------------------------------------------------------

const
  { 40 ns to decode a pixel on the machine the prices of PhosphorBudget were taken on. }
  MILLI_PER_PIXEL = 5120;

type
  { The question a decoder asks once it knows the size, and before it takes the memory:
    is there room for the bitmap? The pixels as decoded are there beside it for a moment,
    and are not counted, as they are not for the files the widgetset reads. }
  TRoomFor = class
    What: String;
    Bitmap: TPhosphorBitmap;
    E: TPhosphorError;
    procedure Ask(AWidth, AHeight: Int64);
  end;

procedure TRoomFor.Ask(AWidth, AHeight: Int64);
begin
  if not GuiChargeSet(Bitmap, Format('%s %d x %d', [What, AWidth, AHeight]),
                      GuiSurfaceBytes(AWidth, AHeight), E) then
    raise EPictureRefused.Create(E.Message);
  if not BudgetLinearOk(What, AWidth * AHeight, MILLI_PER_PIXEL, E) then
    raise EPictureRefused.Create(E.Message);
end;

{ APicture's pixels as an image, and in the same memory: it has to outlive the image. }
function ImageOf(APicture: TPicturePixels): TLazIntfImage;
var
  i: Int64;
  p: PPixel;
  q: array[0..3] of Byte;
  raw: TRawImage;
begin
  p := @APicture.Data[0];
  for i := 1 to Int64(APicture.Width) * APicture.Height do
  begin
    Move(p^, q, 4);
    p^.R := q[0];
    p^.G := q[1];
    p^.B := q[2];
    p^.A := q[3];
    Inc(p);
  end;
  raw.Init();
  raw.Description := Layout(APicture.Width, APicture.Height);
  raw.Data := @APicture.Data[0];
  raw.DataSize := Length(APicture.Data);
  Result := TLazIntfImage.Create(raw, False);
end;

function PixelsOfBitmap(B: TBitmap): TPicturePixels;
var
  img: TLazIntfImage;
  x, y: Integer;
  p: PPixel;
  q: PByte;
begin
  if B is TPhosphorBitmap then img := TPhosphorBitmap(B).Joined(255) else img := PixelsOf(B);
  Result := TPicturePixels.Create(0, 0);
  try
    Result.SetSize(img.Width, img.Height);
    q := @Result.Data[0];
    for y := 0 to img.Height - 1 do
    begin
      p := RowOf(img, y);
      for x := 0 to img.Width - 1 do
      begin
        q[0] := p^.R;
        q[1] := p^.G;
        q[2] := p^.B;
        q[3] := p^.A;
        Inc(p);
        Inc(q, 4);
      end;
    end;
  finally
    img.Free;
  end;
end;

function BytesOfFile(const APath: String; out ABytes: RawByteString): Boolean;
var
  fs: TFileStream;
begin
  ABytes := '';
  Result := False;
  if not SandboxAllows(APath, puRead) or (IoSpecialKind(APath) <> '') then Exit;
  try
    fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
    try
      if fs.Size > High(LongInt) then Exit;
      SetLength(ABytes, fs.Size);
      if Length(ABytes) > 0 then fs.ReadBuffer(ABytes[1], Length(ABytes));
      Result := True;
    finally
      fs.Free;
    end;
  except
    on EStreamError do ;
  end;
end;

function IsGifFile(const APath: String): Boolean;
var
  fs: TFileStream;
  mark: array[0..2] of AnsiChar;
begin
  Result := False;
  if not SandboxAllows(APath, puRead) or (IoSpecialKind(APath) <> '') then Exit;
  try
    fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
    try
      Result := (fs.Read(mark, 3) = 3) and (mark = 'GIF');
    finally
      fs.Free;
    end;
  except
    on EStreamError do ;
  end;
end;

function BitmapOfFile(const AWhat, APath: String; ANoFile, ADamaged: Integer;
                      AToKeep: Boolean; out E: TPhosphorError): TPhosphorBitmap;
var
  bytes: RawByteString;
  room: TRoomFor;
  pic: TPicturePixels;
  img: TLazIntfImage;
  done: Boolean;
begin
  E := NoError();
  Result := nil;
  if (not SandboxAllows(APath, puRead)) or (not FileExists(APath)) then
  begin
    GGuiError := ANoFile;
    Exit;
  end;
  if not BytesOfFile(APath, bytes) then begin GGuiError := ADamaged; Exit; end;
  if not BudgetLinearOk(AWhat, Length(bytes), BudgetMilliRewrite, E) then Exit;
  Result := TPhosphorBitmap.Create;
  room := TRoomFor.Create;
  pic := nil;
  img := nil;
  done := False;
  try
    room.What := AWhat;
    room.Bitmap := Result;
    room.E := NoError();
    try
      pic := ReadPicture(bytes, @room.Ask);
    except
      on X: EPictureRefused do
      begin
        E := room.E;
        if E.Code = peNone then E := MakeError(peRuntime, AWhat + ': ' + X.Message);
        Exit;
      end;
    end;
    if pic = nil then begin GGuiError := ADamaged; Exit; end;
    bytes := '';
    img := ImageOf(pic);
    { What the system refuses from here on is not the file's fault. }
    try
      Result.Split(img);
    except
      on X: Exception do
      begin
        E := MakeError(peRuntime, AWhat + ': the system has no room for one more picture ' +
                       '(control_free@ gives back one that is no longer needed)');
        Exit;
      end;
    end;
    done := not (AToKeep and Result.HasAlpha()) or
      GuiChargeSet(Result, SizeText(Result.Width, Result.Height),
                   Cost(Result.Width, Result.Height, True), E);
  finally
    img.Free;
    pic.Free;
    room.Free;
    if not done then begin GuiCredit(Result); FreeAndNil(Result); end;
  end;
end;

function f_load(const A: array of TValue; out E: TPhosphorError): TValue;
var
  b: TPhosphorBitmap;
begin
  Result := ValHandle(0);
  b := BitmapOfFile('bitmap', A[0].Str, ERR_FILE_NOT_FOUND, ERR_FILE_FAILED, True, E);
  if b <> nil then Result := ValHandle(GuiRegister(b, True));
end;

function WriterFor(const AExt: String; AAlpha: Boolean): TFPCustomImageWriter;
begin
  Result := nil;
  if AExt = '.png' then
  begin
    Result := TFPWriterPNG.Create;
    TFPWriterPNG(Result).Indexed := False;
    TFPWriterPNG(Result).WordSized := False;
    TFPWriterPNG(Result).UseAlpha := AAlpha;
  end
  else if (AExt = '.jpg') or (AExt = '.jpeg') then
  begin
    Result := TFPWriterJPEG.Create;
    TFPWriterJPEG(Result).CompressionQuality := 90;
  end
  else if AExt = '.bmp' then
  begin
    Result := TFPWriterBMP.Create;
    TFPWriterBMP(Result).BitsPerPixel := 24;
  end;
end;

function f_save(const A: array of TValue; out E: TPhosphorError): TValue;
var
  b: TPhosphorBitmap;
  img: TLazIntfImage;
  writer: TFPCustomImageWriter;
  data: TMemoryStream;
  path, ext: String;
begin
  E := NoError();
  Result := A[0];
  if not Bmp(A[0].Hnd, b) then Exit;
  path := A[1].Str;
  ext := LowerCase(ExtractFileExt(path));
  writer := WriterFor(ext, b.HasAlpha());
  if writer = nil then
  begin
    E := MakeError(peRuntime, 'bitmap_save@: the name must end in .png, .jpg, .jpeg or .bmp');
    Exit;
  end;
  img := nil;
  data := nil;
  try
    if b.HasAlpha() and (ext <> '.png') then
    begin
      E := MakeError(peRuntime, 'bitmap_save@: only .png keeps transparency; use bitmap_flatten@ first');
      Exit;
    end;
    if not HasPixels(b) then begin GGuiError := ERR_FILE_FAILED; Exit; end;
    if (not SandboxAllows(path, puWrite)) or (IoSpecialKind(path) <> '') then
    begin
      GGuiError := ERR_FILE_FAILED;
      Exit;
    end;
    // The image to encode, which goes when this does.
    if not GuiChargeRoom('saving ' + SizeText(b.Width, b.Height),
                         GuiSurfaceBytes(b.Width, b.Height), 0, E) then Exit;
    try
      img := b.Joined(255);
      // Encoded whole first: a file that was there is not lost to a failed encode.
      data := TMemoryStream.Create;
      img.SaveToStream(data, writer);
      data.SaveToFile(path);
    except
      on EOutOfMemory do raise;
      on Exception do GGuiError := ERR_FILE_FAILED;
    end;
  finally
    data.Free;
    img.Free;
    writer.Free;
  end;
end;

// --- transparency ------------------------------------------------------------

function f_transparent(const A: array of TValue; out E: TPhosphorError): TValue;
var
  b: TPhosphorBitmap;
  img: TLazIntfImage;
  c: TColor;
  r, g, bl: Byte;
  x, y: Integer;
  p: PPixel;
  E2: TPhosphorError;
begin
  E := NoError();
  Result := A[0];
  if not Bmp(A[0].Hnd, b) or not HasPixels(b) then Exit;
  c := ColorToRGB(TColor(ArgI32(A[1])));
  r := Red(c);
  g := Green(c);
  bl := Blue(c);
  if not GuiChargeSet(b, SizeText(b.Width, b.Height), Cost(b.Width, b.Height, True), E) then Exit;
  img := b.Joined(255);
  try
    for y := 0 to img.Height - 1 do
    begin
      p := RowOf(img, y);
      for x := 0 to img.Width - 1 do
      begin
        if (p^.R = r) and (p^.G = g) and (p^.B = bl) then p^.A := 0;
        Inc(p);
      end;
    end;
    b.Split(img);
  finally
    img.Free;
  end;
  GuiChargeSet(b, 'bitmap', Cost(b.Width, b.Height, b.HasAlpha()), E2);
end;

function f_flatten(const A: array of TValue; out E: TPhosphorError): TValue;
var
  b: TPhosphorBitmap;
  img: TLazIntfImage;
  c: TColor;
  x, y: Integer;
  p: PPixel;
  E2: TPhosphorError;

  function Over(AValue, AUnder: Byte): Byte;
  begin
    Result := (AValue * p^.A + AUnder * (255 - p^.A) + 127) div 255;
  end;

begin
  E := NoError();
  Result := A[0];
  if not Bmp(A[0].Hnd, b) or not b.HasAlpha() then Exit;
  c := ColorToRGB(TColor(ArgI32(A[1])));
  img := b.Joined(255);
  try
    for y := 0 to img.Height - 1 do
    begin
      p := RowOf(img, y);
      for x := 0 to img.Width - 1 do
      begin
        p^.R := Over(p^.R, Red(c));
        p^.G := Over(p^.G, Green(c));
        p^.B := Over(p^.B, Blue(c));
        p^.A := 255;
        Inc(p);
      end;
    end;
    b.Split(img);
  finally
    img.Free;
  end;
  GuiChargeSet(b, 'bitmap', Cost(b.Width, b.Height, False), E2);
end;

function f_istransparent(const A: array of TValue; out E: TPhosphorError): TValue;
var
  b: TPhosphorBitmap;
begin
  E := NoError();
  Result := ValBool(Bmp(A[0].Hnd, b) and b.HasAlpha());
end;

// --- drawing one bitmap on another surface -------------------------------------

function f_draw(const A: array of TValue; out E: TPhosphorError): TValue;
const
  FAR_AWAY = 1000000;       // no surface reaches it, and adding a size cannot wrap
var
  c: TCanvas;
  b: TPhosphorBitmap;
  from: TBitmap;
  img: TLazIntfImage;
  x, y, w, h, opacity: Integer;
begin
  E := NoError();
  Result := A[0];
  if not GuiSurfaceCanvas(A[0].Hnd, c) then Exit;
  if not Bmp(A[1].Hnd, b) then Exit;
  x := ArgI32(A[2]);
  y := ArgI32(A[3]);
  w := b.Width;
  h := b.Height;
  opacity := 255;
  if Length(A) > 4 then
  begin
    w := ArgI32(A[4]);
    h := ArgI32(A[5]);
    opacity := ArgI32(A[6]);
    if (w < 0) or (h < 0) then
    begin
      E := MakeError(peRuntime, 'canvas_draw@: a width or a height cannot be negative');
      Exit;
    end;
    if (opacity < 0) or (opacity > 255) then
    begin
      E := MakeError(peRuntime, 'canvas_draw@: opacity goes from 0 to 255');
      Exit;
    end;
  end;
  if (w = 0) or (h = 0) or (opacity = 0) or not HasPixels(b) then Exit;
  if (Abs(Int64(x)) > FAR_AWAY) or (Abs(Int64(y)) > FAR_AWAY) then Exit;
  // Two of the widgetsets build the scaled picture whole before they clip it.
  if not GuiChargeRoom(Format('drawing at %d x %d', [w, h]), GuiSurfaceBytes(w, h), 0, E) then Exit;
  if (opacity = 255) and (b.Canvas <> c) then
  begin
    c.StretchDraw(Types.Rect(x, y, x + w, y + h), b.Source());
    Exit;
  end;
  // A copy: for the opacity, or because a bitmap is being drawn on itself.
  if not GuiChargeRoom(SizeText(b.Width, b.Height), GuiSurfaceBytes(b.Width, b.Height), 0, E) then Exit;
  from := TBitmap.Create;
  try
    img := b.Joined(opacity);
    try
      from.LoadFromIntfImage(img);
    finally
      img.Free;
    end;
    c.StretchDraw(Types.Rect(x, y, x + w, y + h), from);
  finally
    from.Free;
  end;
end;

procedure RegisterBitmapFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('bitmap_load@:$', @f_load);
  Reg.Add('bitmap_save@:@$', @f_save);
  Reg.Add('bitmap_transparent@:@n', @f_transparent);
  Reg.Add('bitmap_flatten@:@n', @f_flatten);
  Reg.Add('bitmap_istransparent?:@', @f_istransparent);
  Reg.Add('canvas_draw@:@@nn', @f_draw);
  Reg.Add('canvas_draw@:@@nnnnn', @f_draw);
end;

end.
