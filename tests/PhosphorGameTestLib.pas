{******************************************************************************
  Phosphor BASIC -- what the game tests need and no program should have

  MIT License. Copyright (c) 2026 Andre Murta.

  Keys and buttons pressed by nobody, through SDL's own event queue, so what is tested
  is the reading of it; pictures written and read back one pixel at a time; and an ear
  for what a game with no loudspeaker would have played.
******************************************************************************}
unit PhosphorGameTestLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, FPImage, FPWritePNG,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorBudget, PhosphorSdl, PhosphorPicture,
  PhosphorGameLib, PhosphorGameAudio, PhosphorSvg;

procedure RegisterGameTestFuncs(Reg: TPhosphorRegistry);

implementation

procedure Push(var AEvent: TSdlEvent);
var
  traps: TSdlTraps;
begin
  traps := SdlEnter();
  SDL_PushEvent(@AEvent);
  SdlLeave(traps);
end;

{ test_deaf(on): from the next game on, a machine with no audio, or this one's. }
function f_deaf(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(Ord(GameAudioDeaf));
  GameAudioDeaf := A[0].Bl;
end;

{ test_heard(side): the loudest of the last step, 0..1; side 1 is the left, 2 the right.
  3 is for how many seconds of it something was heard at the left. }
function f_heard(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  if ArgI32(A[0]) = 1 then Result := ValDouble(GameHeardLeft)
  else if ArgI32(A[0]) = 2 then Result := ValDouble(GameHeardRight)
  else Result := ValDouble(GameHeardFor);
end;

{ test_key(name$, down): SDL's name for the key. }
function f_key(const A: array of TValue; out E: TPhosphorError): TValue;
var
  ev: TSdlEvent;
begin
  E := NoError();
  FillChar(ev, SizeOf(ev), 0);
  if A[1].Bl then ev.typ := SDL_EVENT_KEY_DOWN else ev.typ := SDL_EVENT_KEY_UP;
  ev.key.key := SDL_GetKeyFromName(PAnsiChar(A[0].Str));
  ev.key.scancode := SDL_GetScancodeFromKey(ev.key.key, nil);
  ev.key.down := A[1].Bl;
  Push(ev);
  Result := ValInt(ev.key.scancode);
end;

{ test_mouse(button, down, x, y): button 0 only moves; SDL's numbers. }
function f_mouse(const A: array of TValue; out E: TPhosphorError): TValue;
var
  ev: TSdlEvent;
begin
  E := NoError();
  FillChar(ev, SizeOf(ev), 0);
  if ArgI32(A[0]) = 0 then
  begin
    ev.typ := SDL_EVENT_MOUSE_MOTION;
    ev.motion.x := AsDouble(A[2]);
    ev.motion.y := AsDouble(A[3]);
  end
  else
  begin
    if A[1].Bl then ev.typ := SDL_EVENT_MOUSE_BUTTON_DOWN else ev.typ := SDL_EVENT_MOUSE_BUTTON_UP;
    ev.button.button := ArgI32(A[0]);
    ev.button.x := AsDouble(A[2]);
    ev.button.y := AsDouble(A[3]);
  end;
  Push(ev);
  Result := ValInt(1);
end;

{ From here on the run has so many milliseconds. }
function f_limit(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(0);
  BudgetEnd();
  BudgetBegin(0, Trunc(AsDouble(A[0])));
end;

function f_wheel(const A: array of TValue; out E: TPhosphorError): TValue;
var
  ev: TSdlEvent;
begin
  E := NoError();
  FillChar(ev, SizeOf(ev), 0);
  ev.typ := SDL_EVENT_MOUSE_WHEEL;
  ev.wheel.y := AsDouble(A[0]);
  Push(ev);
  Result := ValInt(1);
end;

{ test_window("close" or "away"): the button on its corner, or another window chosen. }
function f_window(const A: array of TValue; out E: TPhosphorError): TValue;
var
  ev: TSdlEvent;
begin
  E := NoError();
  FillChar(ev, SizeOf(ev), 0);
  if A[0].Str = 'close' then ev.typ := SDL_EVENT_WINDOW_CLOSE_REQUESTED
  else ev.typ := SDL_EVENT_WINDOW_FOCUS_LOST;
  Push(ev);
  Result := ValInt(1);
end;

{ test_fit$(width, height, screenw, screenh): the window such a game begins with there. }
function f_fit(const A: array of TValue; out E: TPhosphorError): TValue;
var
  w, h: Integer;
begin
  E := NoError();
  GameWindowSize(ArgI32(A[0]), ArgI32(A[1]), ArgI32(A[2]), ArgI32(A[3]), w, h);
  Result := ValStr(IntToStr(w) + 'x' + IntToStr(h));
end;

{ test_picture(path$, rows$): rows of letters, a line feed between them. r g b w k are
  solid, h is red at half opacity, a dot is nothing. }
function f_picture(const A: array of TValue; out E: TPhosphorError): TValue;
var
  rows: TStringList;
  img: TFPMemoryImage;
  w: TFPWriterPNG;
  x, y: Integer;
  c: TFPColor;
begin
  E := NoError();
  rows := TStringList.Create;
  w := TFPWriterPNG.Create;
  img := nil;
  try
    rows.Text := A[1].Str;
    img := TFPMemoryImage.Create(Length(rows[0]), rows.Count);
    for y := 0 to rows.Count - 1 do
      for x := 1 to Length(rows[0]) do
      begin
        c := FPColor(0, 0, 0, $FFFF);
        case rows[y][x] of
          'r': c.Red := $FFFF;
          'g': c.Green := $FFFF;
          'b': c.Blue := $FFFF;
          'w': c := FPColor($FFFF, $FFFF, $FFFF, $FFFF);
          'h': c := FPColor($FFFF, 0, 0, $8080);
          '.': c := FPColor(0, 0, 0, 0);
        end;
        img.Colors[x - 1, y] := c;
      end;
    w.UseAlpha := True;
    w.WordSized := False;
    w.Indexed := False;
    img.SaveToFile(A[0].Str, w);
  finally
    img.Free;
    w.Free;
    rows.Free;
  end;
  Result := ValInt(1);
end;

{ test_svgwork(n): the most work one drawing may ask for. The answer is what it was. }
function f_svgwork(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValDouble(SvgMostWork);
  SvgMostWork := Trunc(AsDouble(A[0]));
end;

{ test_edged(path$, tile, x, y): a pixel of the picture a map keeps, whose square tiles
  each have an edge of their own around them. No card is needed to look at it. }
function f_edged(const A: array of TValue; out E: TPhosphorError): TValue;
var
  fs: TFileStream;
  s: RawByteString;
  p, q: TPicturePixels;
  size, at: Integer;
begin
  E := NoError();
  s := '';
  fs := TFileStream.Create(A[0].Str, fmOpenRead);
  try
    SetLength(s, fs.Size);
    fs.ReadBuffer(s[1], Length(s));
  finally
    fs.Free;
  end;
  size := ArgI32(A[1]);
  q := nil;
  p := ReadPicture(s, nil);
  try
    q := EdgedTiles(p, size, size, p.Width div size, p.Height div size);
    at := (ArgI32(A[3]) * q.Width + ArgI32(A[2])) * 4;
    Result := ValInt(q.Data[at] or (q.Data[at + 1] shl 8) or (q.Data[at + 2] shl 16));
  finally
    p.Free;
    q.Free;
  end;
end;

{ test_pixel(path$, x, y): $BBGGRR, counting from 0 as the game does; -1 outside. }
function f_pixel(const A: array of TValue; out E: TPhosphorError): TValue;
var
  fs: TFileStream;
  s: RawByteString;
  p: TPicturePixels;
  x, y: Integer;
  c: TFPColor;
begin
  E := NoError();
  s := '';
  fs := TFileStream.Create(A[0].Str, fmOpenRead);
  try
    SetLength(s, fs.Size);
    fs.ReadBuffer(s[1], Length(s));
  finally
    fs.Free;
  end;
  p := ReadPicture(s, nil);
  try
    x := ArgI32(A[1]);
    y := ArgI32(A[2]);
    if (p = nil) or (x < 0) or (y < 0) or (x >= p.Width) or (y >= p.Height) then Exit(ValInt(-1));
    c := p.Colors[x, y];
    Result := ValInt((c.Blue shr 8) shl 16 or (c.Green shr 8) shl 8 or (c.Red shr 8));
  finally
    p.Free;
  end;
end;

{ test_larger@(g@, path$, times): game_save@ of a window so many times the game. }
function f_larger(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := GameSaveTimes(A, ArgI32(A[2]), E);
end;

{ test_same?(path$, path2$): whether two files are the same bytes. }
function f_same(const A: array of TValue; out E: TPhosphorError): TValue;
var
  one, two: TMemoryStream;
begin
  E := NoError();
  one := TMemoryStream.Create;
  two := TMemoryStream.Create;
  try
    one.LoadFromFile(A[0].Str);
    two.LoadFromFile(A[1].Str);
    Result := ValBool((one.Size = two.Size) and CompareMem(one.Memory, two.Memory, one.Size));
  finally
    one.Free;
    two.Free;
  end;
end;

{ test_count(path$, colour, within): how many pixels have each of their three within so much
  of the colour's. }
function f_count(const A: array of TValue; out E: TPhosphorError): TValue;
var
  fs: TFileStream;
  s: RawByteString;
  p: TPicturePixels;
  i, n, wanted, within: Integer;
begin
  E := NoError();
  s := '';
  fs := TFileStream.Create(A[0].Str, fmOpenRead);
  try
    SetLength(s, fs.Size);
    fs.ReadBuffer(s[1], Length(s));
  finally
    fs.Free;
  end;
  wanted := ArgI32(A[1]);
  within := ArgI32(A[2]);
  n := 0;
  p := ReadPicture(s, nil);
  try
    for i := 0 to p.Width * p.Height - 1 do
      if (Abs(p.Data[i * 4] - (wanted and 255)) <= within) and
         (Abs(p.Data[i * 4 + 1] - (wanted shr 8 and 255)) <= within) and
         (Abs(p.Data[i * 4 + 2] - (wanted shr 16 and 255)) <= within) then Inc(n);
  finally
    p.Free;
  end;
  Result := ValInt(n);
end;

{ A pad that is only in memory. SDL gives it to the game as any other, and tells it here
  when it has to shake. }
type
  TVirtualPad = record
    Version: LongWord;
    Kind, Padding, Vendor, Product, Axes, Buttons, Balls, Hats, Touchpads, Sensors: Word;
    Padding2: array[0..1] of Word;
    ButtonMask, AxisMask: LongWord;
    Name: PAnsiChar;
    TouchpadList, SensorList, UserData: Pointer;
    Update, SetPlayerIndex, Rumble, RumbleTriggers, SetLed, SendEffect, SetSensors, Cleanup: Pointer;
  end;
  TAttachVirtual = function(d: Pointer): LongWord; cdecl;
  TDetachVirtual = function(id: LongWord): Boolean; cdecl;

var
  GPad: LongWord = 0;
  GShake: Integer = -1;

function Shaken(AData: Pointer; ALow, AHigh: Word): Boolean; cdecl;
begin
  if ALow = AHigh then GShake := ALow else GShake := -2;
  Result := AData = nil;
end;

{ test_pad(motors): one is plugged in, with motors or without; the one before is pulled out. }
function f_pad(const A: array of TValue; out E: TPhosphorError): TValue;
var
  d: TVirtualPad;
  traps: TSdlTraps;
begin
  E := NoError();
  traps := SdlEnter();
  try
    if GPad <> 0 then TDetachVirtual(SdlEntry('SDL_DetachVirtualJoystick'))(GPad);
    FillChar(d, SizeOf(d), 0);
    d.Version := SizeOf(d);
    d.Kind := 1;                                  // a gamepad
    d.Axes := 6;
    d.Buttons := 15;
    d.Name := 'A pad in memory';
    if A[0].Bl then d.Rumble := @Shaken;
    GPad := TAttachVirtual(SdlEntry('SDL_AttachVirtualJoystick'))(@d);
  finally
    SdlLeave(traps);
  end;
  Result := ValInt(Ord(GPad <> 0));
end;

{ test_shake(): how strongly it was last told to shake, 0..65535; -1 when never. }
function f_shake(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(GShake);
end;

procedure RegisterGameTestFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('test_count:$nn', @f_count);
  Reg.Add('test_same?:$$', @f_same);
  Reg.Add('test_larger@:@$n', @f_larger);
  Reg.Add('test_pad:?', @f_pad);
  Reg.Add('test_shake:', @f_shake);
  Reg.Add('test_limit:n', @f_limit);
  Reg.Add('test_key:$?', @f_key);
  Reg.Add('test_deaf:?', @f_deaf);
  Reg.Add('test_heard:n', @f_heard);
  Reg.Add('test_mouse:n?nn', @f_mouse);
  Reg.Add('test_wheel:n', @f_wheel);
  Reg.Add('test_window:$', @f_window);
  Reg.Add('test_fit$:nnnn', @f_fit);
  Reg.Add('test_picture:$$', @f_picture);
  Reg.Add('test_pixel:$nn', @f_pixel);
  Reg.Add('test_edged:$nnn', @f_edged);
  Reg.Add('test_svgwork:n', @f_svgwork);
end;

end.
