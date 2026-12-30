{******************************************************************************
  Phosphor BASIC -- `phosphor look`: a program with a window, pictured unseen

  MIT License. Copyright (c) 2026 Andre Murta.

    phosphor look <file> --to <folder> [--do "<steps>"] [--for <seconds>]

  docs/superpowers/specs/2026-12-30-look-design.md is why; docs/look.md is the page.

  TWO CLOCKS MOVE THE STEPS. A game calls Tick once per game_step?, a sixtieth of a second
  each, whatever it took: a machine with no graphics card reaches the same moment of the
  game, later. A window has a timer, and its seconds are real ones.

  NOTHING SHOWS. A game draws in memory. A window is a real one, which nobody sees:
  - Windows: on a desktop of its own. LookBegin comes BEFORE the widgetset, because a
    thread that has a window may not change its desktop.
  - gtk2: with an empty shape, so there is nothing to see or to point at, and out of the
    window manager's hands, so that it is never given the keyboard. gtk2 draws nothing in
    an empty shape: for a picture it has its own again, off the screen. The lists and menus
    that gtk2 opens by itself have an empty shape too, and what they ask of the display
    (the keyboard, the mouse, the focus, the selection) is answered here and goes no
    further: until 2026-12-30 a click on a combo box took the keyboard of the person.
  - macOS: transparent, in a program that the system does not let be the active one.

  THE CLIPBOARD IS ONE OF OURS, empty at the beginning: the program may be one that nobody
  read, and what a person copied is not for it.

  THE PROCESS ENDS HERE, from inside a handler or a step: a loop that never looks at what
  game_step? answers would go on.
******************************************************************************}
unit PhosphorLook;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}

interface

{ '' when ASteps can be done; otherwise what is wrong with it. }
function LookAsk(const AFolder, ASteps: String; ASeconds: Integer): String;
function Looking: Boolean;
{ Before the widgetset is created. }
procedure LookBegin;
{ After it. }
procedure LookGuiUp;
{ The program ended by itself. This does not return: the code would be lost when the thread
  that counts the time is stopped in the middle of the end of the process. }
procedure LookEnded(ACode: Integer);
function LookCopy(const AText: String): Boolean;
function LookPaste(out AText: String): Boolean;

implementation

uses
  {$ifdef windows} Windows, {$endif}
  {$ifdef unix} BaseUnix, {$endif}
  {$ifdef darwin} CocoaAll, LCLMessageGlue, {$endif}
  {$if defined(unix) and not defined(darwin)} ctypes, dl, glib2, gdk2, gdk2pixbuf, gtk2, LCLMessageGlue, {$endif}
  SysUtils, Classes, Math, Types, Controls, Forms, StdCtrls, ExtCtrls, Dialogs, Graphics, LCLType,
  System.UITypes, PhosphorGameLib, PhosphorDialogLib, PhosphorMiscLib;

type
  TStepKind = (skWait, skPicture, skKey, skClick, skType);

  TStep = record
    Kind: TStepKind;
    Seconds: Double;
    X, Y: Integer;
    Words: String;
  end;

  TLooker = class
    Shown: TFPList;                    // the forms, the last one shown at the end
    procedure Added(Sender: TObject; Form: TCustomForm);
    procedure Removed(Sender: TObject; Form: TCustomForm);
    procedure Changing(Sender: TObject);
    procedure Changed(Sender: TObject);
    procedure Timed(Sender: TObject);
    procedure Step(Data: PtrInt);
    function Front: TCustomForm;
  end;

  TLimit = class(TThread)
    procedure Execute; override;
  end;

const
  MOST_STEPS = 200;
  MOST_PICTURES = 20;
  OFF_SCREEN = -20000;
  SETTLE = 0.1;                        // after a key or a click, for the program to answer

  Keys: array[0..31] of record Name: String; Code: Word; end = (
    (Name: 'left'; Code: VK_LEFT), (Name: 'right'; Code: VK_RIGHT), (Name: 'up'; Code: VK_UP),
    (Name: 'down'; Code: VK_DOWN), (Name: 'space'; Code: VK_SPACE), (Name: 'enter'; Code: VK_RETURN),
    (Name: 'return'; Code: VK_RETURN), (Name: 'esc'; Code: VK_ESCAPE), (Name: 'escape'; Code: VK_ESCAPE),
    (Name: 'tab'; Code: VK_TAB), (Name: 'backspace'; Code: VK_BACK), (Name: 'delete'; Code: VK_DELETE),
    (Name: 'insert'; Code: VK_INSERT), (Name: 'home'; Code: VK_HOME), (Name: 'end'; Code: VK_END),
    (Name: 'pageup'; Code: VK_PRIOR), (Name: 'pagedown'; Code: VK_NEXT), (Name: 'shift'; Code: VK_SHIFT),
    (Name: 'ctrl'; Code: VK_CONTROL), (Name: 'alt'; Code: VK_MENU),
    (Name: 'f1'; Code: VK_F1), (Name: 'f2'; Code: VK_F2), (Name: 'f3'; Code: VK_F3), (Name: 'f4'; Code: VK_F4),
    (Name: 'f5'; Code: VK_F5), (Name: 'f6'; Code: VK_F6), (Name: 'f7'; Code: VK_F7), (Name: 'f8'; Code: VK_F8),
    (Name: 'f9'; Code: VK_F9), (Name: 'f10'; Code: VK_F10), (Name: 'f11'; Code: VK_F11), (Name: 'f12'; Code: VK_F12));

var
  GSteps: array of TStep;
  GFolder: String;
  GLimit: Integer;
  GAsked: Boolean = False;
  GAt: Integer = 0;                    // the step that comes next
  GWait: Double = 0;
  GHeld: String = '';                  // a key to let go when GWait ends
  GPictures: Integer = 0;
  GShown: Boolean = False;             // there was a window, or a game
  GClip: String = '';
  GDone: LongInt = 0;
  GLooker: TLooker = nil;
  GTimer: TTimer = nil;
  GLast: QWord = 0;
  GQueued: Boolean = False;

{ ---- what is asked ---- }

function KeyCode(const AName: String): Word;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to High(Keys) do
    if SameText(Keys[i].Name, AName) then Exit(Keys[i].Code);
  if (Length(AName) = 1) and (UpCase(AName[1]) in ['A'..'Z', '0'..'9']) then
    Result := Ord(UpCase(AName[1]));
end;

{ TryStrToFloat reads "nan" and "inf" too. }
function Seconds(const AWord: String; out AValue: Double): Boolean;
var
  fs: TFormatSettings;
  c: Char;
begin
  AValue := 0;
  for c in AWord do
    if not (c in ['0'..'9', '.']) then Exit(False);
  fs := DefaultFormatSettings;
  fs.DecimalSeparator := '.';
  Result := TryStrToFloat(AWord, AValue, fs) and (AValue <= 300);
end;

function LookAsk(const AFolder, ASteps: String; ASeconds: Integer): String;
var
  part, word, rest: String;
  words: TStringArray;
  s: TStep;
  i, pictures: Integer;
  all: Double;
  c: Char;
begin
  Result := '';
  all := 0;
  GFolder := IncludeTrailingPathDelimiter(ExpandFileName(AFolder));
  GLimit := ASeconds;
  GSteps := nil;
  pictures := 0;
  for part in ASteps.Split([';']) do
  begin
    rest := Trim(StringReplace(part, #9, ' ', [rfReplaceAll]));
    if rest = '' then Continue;
    s := Default(TStep);
    i := Pos(' ', rest);
    if i = 0 then i := Length(rest) + 1;
    word := LowerCase(Copy(rest, 1, i - 1));
    rest := Trim(Copy(rest, i + 1, MaxInt));
    words := rest.Split([' '], TStringSplitOptions.ExcludeEmpty);
    if word = 'wait' then
    begin
      s.Kind := skWait;
      if (Length(words) <> 1) or not Seconds(rest, s.Seconds) then Exit('wait needs how many seconds, up to 300: "' + Trim(part) + '"');
    end
    else if word = 'picture' then
    begin
      s.Kind := skPicture;
      if words <> nil then Exit('picture takes nothing after it: "' + Trim(part) + '"');
      Inc(pictures);
      if pictures > MOST_PICTURES then Exit(Format('at most %d pictures', [MOST_PICTURES]));
    end
    else if word = 'key' then
    begin
      s.Kind := skKey;
      if (Length(words) < 1) or (Length(words) > 2) or (KeyCode(words[0]) = 0) then
        Exit('key needs the name of one, such as left, space or a: "' + Trim(part) + '"');
      s.Words := LowerCase(words[0]);
      if (Length(words) = 2) and not Seconds(words[1], s.Seconds) then
        Exit('key takes how many seconds to hold it, up to 300: "' + Trim(part) + '"');
    end
    else if word = 'click' then
    begin
      s.Kind := skClick;
      if (Length(words) <> 2) or not TryStrToInt(words[0], s.X) or not TryStrToInt(words[1], s.Y) or
         (s.X < 0) or (s.Y < 0) or (s.X > 16384) or (s.Y > 16384) then
        Exit('click needs a place in the picture, across and down: "' + Trim(part) + '"');
    end
    else if word = 'type' then
    begin
      s.Kind := skType;
      s.Words := rest;
      if rest = '' then Exit('type needs the words');
      { ^V is a paste in an edit box of Windows, and from the clipboard of the person: it
        did that until 2026-12-30. }
      for c in rest do
        if c in [#0..#31, #127] then Exit('type takes words, and no control character; key enter begins another line');
    end
    else
      Exit('a step is wait, picture, key, click or type, and not "' + word + '"');
    { As Tick counts them. }
    case s.Kind of
      skKey: all := all + Max(s.Seconds, SETTLE) + SETTLE;
      skClick, skType: all := all + SETTLE;
      else all := all + s.Seconds;
    end;
    if Length(GSteps) >= MOST_STEPS then Exit(Format('at most %d steps', [MOST_STEPS]));
    SetLength(GSteps, Length(GSteps) + 1);
    GSteps[High(GSteps)] := s;
  end;
  if GSteps = nil then Exit('there is no step to do');
  { One second is for the program to begin. }
  if all > ASeconds - 1 then
    Exit(Format('the steps take %d seconds, and the most they may take here is %d', [Ceil64(all), ASeconds - 1]));
  GAsked := True;
end;

function Looking: Boolean;
begin
  Result := GAsked;
end;

{ ---- the end ---- }

procedure Say(const AWords: String);
begin
  Writeln(StdErr, 'look: ', AWords);
  Flush(StdErr);
end;

{ At once, and once: from the program's thread or from the one that counts. }
procedure Leave(ACode: Integer; const AWords: String);
begin
  if InterlockedExchange(GDone, 1) <> 0 then
    repeat Sleep(50) until False;
  if AWords <> '' then Say(AWords);
  Flush(Output);
  {$ifdef windows}
  TerminateProcess(GetCurrentProcess(), ACode);
  {$else}
  fpExit(ACode);
  {$endif}
end;

procedure TLimit.Execute;
var
  ends: QWord;
begin
  ends := GetTickCount64 + QWord(GLimit) * 1000;
  while GetTickCount64 < ends do Sleep(20);
  if not GShown then
    Leave(1, Format('stopped after %d s; it showed no window', [GLimit]))
  else if GAt = 0 then
    Leave(1, Format('stopped after %d s, before step 1: the program was busy and its window did not answer', [GLimit]))
  else
    Leave(1, Format('stopped after %d s, at step %d', [GLimit, Min(GAt, Length(GSteps))]));
end;

procedure LookEnded(ACode: Integer);
begin
  if not GShown then Leave(ACode, 'the program ended, and showed no window')
  else if GAt < Length(GSteps) then Leave(ACode, Format('the program ended before step %d', [GAt + 1]))
  else Leave(ACode, '');
end;

function LookCopy(const AText: String): Boolean;
begin
  GClip := AText;
  Result := True;
end;

function LookPaste(out AText: String): Boolean;
begin
  AText := GClip;
  Result := True;
end;

{ ---- a window: its picture, a click and a key, in each system ---- }

procedure SaveBytes(const AName: String; const ABytes: RawByteString);
var
  f: TFileStream;
begin
  f := TFileStream.Create(AName, fmCreate);
  try
    if ABytes <> '' then f.WriteBuffer(ABytes[1], Length(ABytes));
  finally
    f.Free;
  end;
end;

{ What takes the keys. }
function Typed(AForm: TCustomForm): TWinControl;
begin
  Result := AForm.ActiveControl;
  if (Result = nil) or not Result.HandleAllocated then Result := AForm;
end;

{ What a click there would open by itself, over the screen or for a person to answer. }
function Opens(AForm: TCustomForm; X, Y: Integer): Boolean;
var
  c: TControl;
begin
  c := AForm.ControlAtPos(Point(X, Y), [capfAllowWinControls, capfRecursive]);
  Result := c is TColorButton;
  if Result then Say('a dialog opened (TColorDialog), and got Cancel');
  {$ifndef windows}
  if c is TCustomComboBox then
  begin
    Result := True;
    AForm.ActiveControl := TWinControl(c);
    Say('the list of a combo box does not open here: key down and key up choose in it');
  end;
  {$endif}
end;

{$ifndef windows}
{ In a combo box: the next one, or the one before. }
function Chose(AControl: TWinControl; ACode: Word): Boolean;
var
  c: TCustomComboBox;
  i: Integer;
begin
  Result := (AControl is TCustomComboBox) and (ACode in [VK_UP, VK_DOWN]);
  if not Result then Exit;
  c := TCustomComboBox(AControl);
  if ACode = VK_DOWN then i := c.ItemIndex + 1 else i := c.ItemIndex - 1;
  if (i < 0) or (i >= c.Items.Count) then Exit;
  c.ItemIndex := i;
  LCLSendChangedMsg(c);
end;
{$endif}

{ A click gives the focus, and a window that is not the active one does not. }
procedure Focus(AForm: TCustomForm; X, Y: Integer);
var
  c: TControl;
begin
  c := AForm.ControlAtPos(Point(X, Y), [capfAllowWinControls, capfRecursive, capfOnlyWinControls]);
  if (c is TWinControl) and TWinControl(c).CanFocus and TWinControl(c).TabStop then
    try
      AForm.ActiveControl := TWinControl(c);
    except
      on EInvalidOperation do ;
    end;
end;

{$ifdef windows}

function PrintWindow(W: HWND; DC: HDC; Flags: UINT): BOOL; stdcall; external 'user32.dll';

{ The title and what is below it, without the frame that the system leaves for a shadow. }
procedure Places(AForm: TCustomForm; out AAll, AShown: TRect);
var
  p: TPoint;
begin
  GetWindowRect(AForm.Handle, AAll);
  Windows.GetClientRect(AForm.Handle, AShown);
  p := Types.Point(0, 0);
  Windows.ClientToScreen(AForm.Handle, p);
  AShown := Types.Rect(p.x, AAll.Top, p.x + AShown.Right, p.y + AShown.Bottom);
end;

function WindowPicture(AForm: TCustomForm; const AName: String; out AWide, AHigh: Integer): Boolean;
const
  PW_RENDERFULLCONTENT = 2;            // without it nothing inside is drawn here
var
  all, seen: TRect;
  screen_, whole, part: HDC;
  a, b, wasA, wasB: HBITMAP;
  bm: Graphics.TBitmap;
  png: TPortableNetworkGraphic;
begin
  Places(AForm, all, seen);
  AWide := seen.Right - seen.Left;
  AHigh := seen.Bottom - seen.Top;
  if (AWide < 1) or (AHigh < 1) then Exit(False);
  screen_ := GetWindowDC(AForm.Handle);
  whole := CreateCompatibleDC(screen_);
  part := CreateCompatibleDC(screen_);
  a := CreateCompatibleBitmap(screen_, all.Right - all.Left, all.Bottom - all.Top);
  b := CreateCompatibleBitmap(screen_, AWide, AHigh);
  wasA := SelectObject(whole, a);
  wasB := SelectObject(part, b);
  Result := PrintWindow(AForm.Handle, whole, PW_RENDERFULLCONTENT) and
    BitBlt(part, 0, 0, AWide, AHigh, whole, seen.Left - all.Left, 0, SRCCOPY);
  SelectObject(whole, wasA);
  SelectObject(part, wasB);
  if Result then
  begin
    bm := Graphics.TBitmap.Create;
    png := TPortableNetworkGraphic.Create;
    try
      bm.LoadFromBitmapHandles(b, 0, nil);
      png.Assign(bm);
      png.SaveToFile(AName);
    finally
      png.Free;
      bm.Free;
    end;
  end;
  DeleteObject(a);
  DeleteObject(b);
  DeleteDC(whole);
  DeleteDC(part);
  ReleaseDC(AForm.Handle, screen_);
end;

function WindowClick(AForm: TCustomForm; X, Y: Integer): Boolean;
var
  all, seen: TRect;
  p, q: TPoint;
  w, inner: HWND;
  at: LPARAM;
begin
  Places(AForm, all, seen);
  p := Types.Point(seen.Left + X, seen.Top + Y);
  q := p;
  Windows.ScreenToClient(AForm.Handle, q);
  Result := (q.y >= 0) and (p.x < seen.Right) and (p.y < seen.Bottom);
  if not Result then Exit;
  if Opens(AForm, q.x, q.y) then Exit;
  SetActiveWindow(AForm.Handle);
  Focus(AForm, q.x, q.y);
  w := AForm.Handle;
  repeat
    q := p;
    Windows.ScreenToClient(w, q);
    inner := ChildWindowFromPointEx(w, q, CWP_SKIPINVISIBLE or CWP_SKIPDISABLED or CWP_SKIPTRANSPARENT);
    if (inner = 0) or (inner = w) then Break;
    w := inner;
  until False;
  at := MakeLParam(Word(q.x), Word(q.y));
  PostMessageW(w, WM_MOUSEMOVE, 0, at);
  PostMessageW(w, WM_LBUTTONDOWN, MK_LBUTTON, at);
  PostMessageW(w, WM_LBUTTONUP, 0, at);
end;

procedure WindowKey(AForm: TCustomForm; const AName: String; ADown: Boolean);
var
  code: Word;
  about: LPARAM;
begin
  code := KeyCode(AName);
  SetActiveWindow(AForm.Handle);
  about := 1 or (LPARAM(MapVirtualKeyW(code, 0)) shl 16);
  if code in [VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_HOME, VK_END, VK_PRIOR, VK_NEXT, VK_INSERT, VK_DELETE] then
    about := about or (1 shl 24);
  if ADown then
    PostMessageW(Typed(AForm).Handle, WM_KEYDOWN, code, about)
  else
    PostMessageW(Typed(AForm).Handle, WM_KEYUP, code, about or LPARAM($C0000000));
end;

procedure WindowType(AForm: TCustomForm; const AWords: String);
var
  c: WideChar;
begin
  SetActiveWindow(AForm.Handle);
  for c in UTF8Decode(AWords) do
    PostMessageW(Typed(AForm).Handle, WM_CHAR, Ord(c), 1);
end;

procedure Hide(AForm: TCustomForm);
begin
  { It is on the desktop that nobody sees. }
end;

{$else}

{ In the way of the LCL, for what gives no message of its own: the text goes where the
  person would have put it, and the control says that it changed. }
procedure WindowType(AForm: TCustomForm; const AWords: String);
var
  c: TWinControl;
begin
  c := Typed(AForm);
  if c is TCustomEdit then
  begin
    if not TCustomEdit(c).ReadOnly then TCustomEdit(c).SelText := AWords;
  end
  else if (c is TCustomComboBox) then
    TCustomComboBox(c).Text := TCustomComboBox(c).Text + AWords
  else
    Say('nothing there takes words');
end;

{$ifdef darwin}

type
  { The name that CocoaAll gives it is longer than Pascal reads. }
  TRepOfOurs = objccategory external (NSBitmapImageRep)
    function initSized(planes: Pointer; width, height, bits, samples: NSInteger; alpha, planar: ObjCBOOL;
      space: NSString; rowBytes, pixelBits: NSInteger): id;
      message 'initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel:';
  end;

function WindowOf(AForm: TCustomForm): NSWindow;
begin
  Result := NSView(AForm.Handle).window;
end;

function WindowPicture(AForm: TCustomForm; const AName: String; out AWide, AHigh: Integer): Boolean;
var
  v: NSView;
  r: NSBitmapImageRep;
  d: NSData;
  bytes: RawByteString;
begin
  v := WindowOf(AForm).contentView.superview;
  AWide := Round(v.bounds.size.width);
  AHigh := Round(v.bounds.size.height);
  { One pixel for each point, whatever the screen: a click is in the same numbers. }
  r := NSBitmapImageRep.alloc.initSized(
    nil, AWide, AHigh, 8, 4, True, False, NSCalibratedRGBColorSpace, 0, 0);
  Result := r <> nil;
  if not Result then Exit;
  v.cacheDisplayInRect_toBitmapImageRep(v.bounds, r);
  d := r.representationUsingType_properties(NSPNGFileType, nil);
  bytes := '';
  SetString(bytes, PAnsiChar(d.bytes), d.length);
  SaveBytes(AName, bytes);
  r.release;
end;

function WindowClick(AForm: TCustomForm; X, Y: Integer): Boolean;
var
  w: NSWindow;
  at: NSPoint;
  high: Integer;

  function Event(AKind: NSEventType): NSEvent;
  begin
    Result := NSEvent.mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(
      AKind, at, 0, NSProcessInfo.processInfo.systemUptime, w.windowNumber, nil, 0, 1, 1);
  end;

begin
  w := WindowOf(AForm);
  high := Round(w.frame.size.height);
  Result := (X < w.frame.size.width) and (Y < high) and
    (high - Y <= w.contentView.frame.size.height);
  if not Result then Exit;
  if Opens(AForm, X, Y - (high - Round(w.contentView.frame.size.height))) then Exit;
  Focus(AForm, X, Y - (high - Round(w.contentView.frame.size.height)));
  at := NSMakePoint(X, high - Y);
  { The control waits inside the first for the second. }
  NSApplication.sharedApplication.postEvent_atStart(Event(NSLeftMouseUp), False);
  w.sendEvent(Event(NSLeftMouseDown));
end;

procedure WindowKey(AForm: TCustomForm; const AName: String; ADown: Boolean);
var
  code: Word;
  c: TWinControl;
  t: String;
begin
  code := KeyCode(AName);
  c := Typed(AForm);
  if not ADown then
  begin
    LCLSendKeyUpEvent(c, code, 0, True, False);
    if code <> 0 then LCLSendKeyUpEvent(c, code, 0, False, False);
    Exit;
  end;
  if LCLSendKeyDownEvent(c, code, 0, True, False) <> 0 then Exit;
  if (code = 0) or Chose(c, code) then Exit;
  if (Length(AName) = 1) or (AName = 'space') then
  begin
    t := AName;
    if t = 'space' then t := ' ';
    if (LCLSendUTF8KeyPress(c, t, False) = 0) and (c is TCustomEdit) then
      WindowType(AForm, t);
  end;
  LCLSendKeyDownEvent(c, code, 0, False, False);
end;

procedure Hide(AForm: TCustomForm);
begin
  AForm.HandleNeeded;
  WindowOf(AForm).setAlphaValue(0);
  WindowOf(AForm).setIgnoresMouseEvents(True);
end;

{$else}

function gtk_widget_get_snapshot(W: PGtkWidget; Clip: PGdkRectangle): PGdkPixmap; cdecl; external 'libgtk-x11-2.0.so.0';

function TopOf(AForm: TCustomForm): PGdkWindow;
begin
  Result := PGtkWidget(AForm.Handle)^.window;
end;

procedure NoShape(AForm: TCustomForm);
var
  none: PGdkRegion;
begin
  none := gdk_region_new();
  gdk_window_shape_combine_region(TopOf(AForm), none, 0, 0);
  gdk_region_destroy(none);
end;

function WindowPicture(AForm: TCustomForm; const AName: String; out AWide, AHigh: Integer): Boolean;
var
  x: PGdkPixmap;
  b: PGdkPixbuf;
  w, h, left, top: gint;
begin
  AWide := 0;
  AHigh := 0;
  left := 0;
  top := 0;
  gdk_window_get_position(TopOf(AForm), @left, @top);
  gdk_window_move(TopOf(AForm), OFF_SCREEN, OFF_SCREEN);
  gdk_window_shape_combine_region(TopOf(AForm), nil, 0, 0);
  x := gtk_widget_get_snapshot(PGtkWidget(AForm.Handle), nil);
  NoShape(AForm);
  gdk_window_move(TopOf(AForm), left, top);
  Result := x <> nil;
  if not Result then Exit;
  w := 0;
  h := 0;
  gdk_drawable_get_size(PGdkDrawable(x), @w, @h);
  b := gdk_pixbuf_get_from_drawable(nil, PGdkDrawable(x), nil, 0, 0, 0, 0, w, h);
  g_object_unref(x);
  Result := b <> nil;
  if not Result then Exit;
  Result := gdk_pixbuf_savev(b, PChar(AName), 'png', nil, nil, nil) <> False;
  g_object_unref(b);
  AWide := w;
  AHigh := h;
end;

{ The innermost window there, with the place inside it. }
function Innermost(AWindow: PGdkWindow; var X, Y: gint): PGdkWindow;
var
  all, one: PGList;
  l, t, w, h, d: gint;
  found: PGdkWindow;
begin
  Result := AWindow;
  repeat
    found := nil;
    all := gdk_window_get_children(Result);
    one := all;
    while (one <> nil) and (found = nil) do
    begin
      gdk_window_get_geometry(PGdkWindow(one^.data), @l, @t, @w, @h, @d);
      if gdk_window_is_visible(PGdkWindow(one^.data)) and (X >= l) and (Y >= t) and
         (X < l + w) and (Y < t + h) then
      begin
        found := PGdkWindow(one^.data);
        X := X - l;
        Y := Y - t;
      end;
      one := one^.next;
    end;
    g_list_free(all);
    if found <> nil then Result := found;
  until found = nil;
end;

function WindowClick(AForm: TCustomForm; X, Y: Integer): Boolean;
var
  w: PGdkWindow;
  ix, iy: gint;

  procedure Crossed;
  var
    e: PGdkEvent;
  begin
    e := gdk_event_new(GDK_ENTER_NOTIFY);
    e^.crossing.window := g_object_ref(w);
    e^.crossing.time := GDK_CURRENT_TIME;
    e^.crossing.x := ix;
    e^.crossing.y := iy;
    e^.crossing.x_root := X;
    e^.crossing.y_root := Y;
    e^.crossing.mode := GDK_CROSSING_NORMAL;
    e^.crossing.detail := GDK_NOTIFY_ANCESTOR;
    gtk_main_do_event(e);
    gdk_event_free(e);
  end;

  procedure Button(AKind: TGdkEventType; AState: guint);
  var
    e: PGdkEvent;
  begin
    e := gdk_event_new(AKind);
    e^.button.window := g_object_ref(w);
    e^.button.time := guint32(GetTickCount64 and $7FFFFFFF);
    e^.button.x := ix;
    e^.button.y := iy;
    e^.button.x_root := X;
    e^.button.y_root := Y;
    e^.button.button := 1;
    e^.button.state := AState;
    e^.button.device := gdk_device_get_core_pointer();
    gtk_main_do_event(e);
    gdk_event_free(e);
  end;

begin
  Result := (X < AForm.Width) and (Y < AForm.Height + 64);
  if not Result then Exit;
  if Opens(AForm, X, Y) then Exit;
  Focus(AForm, X, Y);
  ix := X;
  iy := Y;
  w := Innermost(TopOf(AForm), ix, iy);
  Crossed();
  Button(GDK_BUTTON_PRESS, 0);
  Button(GDK_BUTTON_RELEASE, GDK_BUTTON1_MASK);
end;

procedure WindowKey(AForm: TCustomForm; const AName: String; ADown: Boolean);
const
  Names: array[0..16] of record Ours, Theirs: String; end = (
    (Ours: 'left'; Theirs: 'Left'), (Ours: 'right'; Theirs: 'Right'), (Ours: 'up'; Theirs: 'Up'),
    (Ours: 'down'; Theirs: 'Down'), (Ours: 'enter'; Theirs: 'Return'), (Ours: 'return'; Theirs: 'Return'),
    (Ours: 'esc'; Theirs: 'Escape'), (Ours: 'escape'; Theirs: 'Escape'), (Ours: 'tab'; Theirs: 'Tab'),
    (Ours: 'backspace'; Theirs: 'BackSpace'), (Ours: 'delete'; Theirs: 'Delete'), (Ours: 'insert'; Theirs: 'Insert'),
    (Ours: 'home'; Theirs: 'Home'), (Ours: 'end'; Theirs: 'End'), (Ours: 'pageup'; Theirs: 'Page_Up'),
    (Ours: 'pagedown'; Theirs: 'Page_Down'), (Ours: 'shift'; Theirs: 'Shift_L'));
var
  e: PGdkEvent;
  name, text: String;
  i: Integer;
  keys_: PGdkKeymapKey;
  n: gint;
begin
  if ADown and Chose(Typed(AForm), KeyCode(AName)) then Exit;
  name := AName;
  for i := 0 to High(Names) do
    if Names[i].Ours = AName then name := Names[i].Theirs;
  if AName = 'ctrl' then name := 'Control_L';
  if AName = 'alt' then name := 'Alt_L';
  if (Length(AName) in [2, 3]) and (AName[1] = 'f') then name := UpperCase(AName);
  text := '';
  if Length(AName) = 1 then text := AName
  else if AName = 'space' then text := ' '
  else if (AName = 'enter') or (AName = 'return') then text := #13;
  if ADown then e := gdk_event_new(GDK_KEY_PRESS) else e := gdk_event_new(GDK_KEY_RELEASE);
  e^.key.window := g_object_ref(TopOf(AForm));
  e^.key.time := guint32(GetTickCount64 and $7FFFFFFF);
  e^.key.keyval := gdk_keyval_from_name(PChar(name));
  e^.key.length := Length(text);
  e^.key._string := g_strdup(PChar(text));
  keys_ := nil;
  n := 0;
  if gdk_keymap_get_entries_for_keyval(gdk_keymap_get_default(), e^.key.keyval, keys_, @n) and (n > 0) then
  begin
    e^.key.hardware_keycode := keys_^.keycode;
    e^.key.group := keys_^.group;
    g_free(keys_);
  end;
  gtk_main_do_event(e);
  gdk_event_free(e);
end;

{ THE DISPLAY IS NOT ASKED. These have the names that libgdk and libgtk call, and a name of the
  program goes before the one of a library: while it looks, nobody loses the keyboard, the
  mouse, the focus or what is selected. In any other run they pass on. }

function XGrabPointer_(D: Pointer; W: culong; Owner: cint; Mask: cuint; Pointer_, Keyboard: cint;
  Confine, Cursor, Time: culong): cint; cdecl; public name 'XGrabPointer';
type
  TReal = function(D: Pointer; W: culong; Owner: cint; Mask: cuint; Pointer_, Keyboard: cint;
    Confine, Cursor, Time: culong): cint; cdecl;
begin
  if GAsked then Exit(0);
  Result := TReal(dlsym(RTLD_NEXT, 'XGrabPointer'))(D, W, Owner, Mask, Pointer_, Keyboard, Confine, Cursor, Time);
end;

function XGrabKeyboard_(D: Pointer; W: culong; Owner, Pointer_, Keyboard: cint; Time: culong): cint; cdecl;
  public name 'XGrabKeyboard';
type
  TReal = function(D: Pointer; W: culong; Owner, Pointer_, Keyboard: cint; Time: culong): cint; cdecl;
begin
  if GAsked then Exit(0);
  Result := TReal(dlsym(RTLD_NEXT, 'XGrabKeyboard'))(D, W, Owner, Pointer_, Keyboard, Time);
end;

{ Of libgdk, which asks X11 for it with a function that has no name outside of it. }
procedure FocusOfGdk(W: Pointer; Time: guint32); cdecl; public name 'gdk_window_focus';
type
  TReal = procedure(W: Pointer; Time: guint32); cdecl;
begin
  if not GAsked then TReal(dlsym(RTLD_NEXT, 'gdk_window_focus'))(W, Time);
end;

function XSetSelectionOwner_(D: Pointer; Selection, W, Time: culong): cint; cdecl; public name 'XSetSelectionOwner';
type
  TReal = function(D: Pointer; Selection, W, Time: culong): cint; cdecl;
begin
  if GAsked then Exit(1);
  Result := TReal(dlsym(RTLD_NEXT, 'XSetSelectionOwner'))(D, Selection, W, Time);
end;

{ After any window of gtk2 is made and before it is shown: its lists and menus are no forms. }
function Realized(Hint: PGSignalInvocationHint; Count: guint; Values: PGValue; Data: gpointer): gboolean; cdecl;
var
  w: PGtkWidget;
  none: PGdkRegion;
begin
  Result := True;
  w := PGtkWidget(g_value_get_object(Values));
  if (w = nil) or not GTK_IS_WINDOW(w) or (w^.window = nil) then Exit;
  gdk_window_set_override_redirect(w^.window, True);
  none := gdk_region_new();
  gdk_window_shape_combine_region(w^.window, none, 0, 0);
  gdk_region_destroy(none);
end;

procedure Hide(AForm: TCustomForm);
begin
  AForm.HandleNeeded;
  gtk_widget_realize(PGtkWidget(AForm.Handle));
  gdk_window_set_override_redirect(TopOf(AForm), True);
  NoShape(AForm);
end;

{$endif}
{$endif}

{ ---- the forms ---- }

procedure TLooker.Added(Sender: TObject; Form: TCustomForm);
begin
  Form.AddHandlerOnVisibleChanging(@Changing);
  Form.AddHandlerOnVisibleChanged(@Changed);
end;

procedure TLooker.Removed(Sender: TObject; Form: TCustomForm);
begin
  Shown.Remove(Form);
end;

procedure TLooker.Changing(Sender: TObject);
begin
  if not TCustomForm(Sender).Visible and (TCustomForm(Sender).Parent = nil) then
    Hide(TCustomForm(Sender));
end;

procedure TLooker.Changed(Sender: TObject);
begin
  Shown.Remove(Sender);
  if not TCustomForm(Sender).Visible or (TCustomForm(Sender).Parent <> nil) then Exit;
  Shown.Add(Sender);
  GShown := True;
end;

{ The one that a person would be looking at. }
function TLooker.Front: TCustomForm;
var
  i: Integer;
begin
  for i := Shown.Count - 1 downto 0 do
    if fsModal in TCustomForm(Shown[i]).FormState then Exit(TCustomForm(Shown[i]));
  if Shown.Count > 0 then Result := TCustomForm(Shown[Shown.Count - 1]) else Result := nil;
end;

{ ---- the steps ---- }

procedure TakePicture;
var
  name, title: String;
  bytes: RawByteString;
  f: TCustomForm;
  wide, high: Integer;
begin
  name := IntToStr(GPictures + 1) + '.png';
  bytes := '';
  title := '';
  try
    if GameIsOpen() then
    begin
      if not GameShows(bytes, wide, high, title) then
      begin
        Say('the game could not be pictured');
        Exit;
      end;
      SaveBytes(GFolder + name, bytes);
    end
    else
    begin
      f := GLooker.Front();
      if f = nil then
      begin
        Say('no window is shown now, so there is no picture');
        Exit;
      end;
      title := f.Caption;
      if not WindowPicture(f, GFolder + name, wide, high) then
      begin
        Say('the window could not be pictured');
        Exit;
      end;
    end;
  except
    on E: EStreamError do Leave(2, 'cannot write ' + GFolder + name);
  end;
  Inc(GPictures);
  Say(Format('%s, "%s", %d by %d', [name, title, wide, high]));
end;

procedure Press(const AName: String; ADown: Boolean);
begin
  if GameIsOpen() then GamePress(AName, ADown)
  else if GLooker.Front() <> nil then WindowKey(GLooker.Front(), AName, ADown)
  else if ADown then Say('no window is shown now, so nothing took the key');
end;

procedure DoStep(const S: TStep);
begin
  GWait := SETTLE;
  case S.Kind of
    skWait: GWait := S.Seconds;
    skPicture:
      begin
        GWait := 0;
        TakePicture();
      end;
    skKey:
      begin
        GHeld := S.Words;
        if S.Seconds > 0 then GWait := S.Seconds;
        Press(S.Words, True);
      end;
    skClick:
      if GameIsOpen() then GameClick(S.X, S.Y)
      else if GLooker.Front() = nil then Say('no window is shown now, so nothing took the click')
      else if not WindowClick(GLooker.Front(), S.X, S.Y) then
        Say(Format('nothing at %d %d takes a click', [S.X, S.Y]));
    skType:
      if GameIsOpen() then Say('a game takes keys, and not words')
      else if GLooker.Front() = nil then Say('no window is shown now, so nothing took the words')
      else WindowType(GLooker.Front(), S.Words);
  end;
end;

{ A click or a key may open a window that waits, and this then runs again inside itself:
  what comes next is written down before each one. }
procedure Tick(ASeconds: Double);
var
  held: String;
begin
  if GDone <> 0 then Exit;
  GWait := GWait - ASeconds;
  while GWait <= 1e-6 do
  begin
    if GHeld <> '' then
    begin
      held := GHeld;
      GHeld := '';
      GWait := SETTLE;
      Press(held, False);
      Continue;
    end;
    if GAt >= Length(GSteps) then Leave(0, '');
    Inc(GAt);
    DoStep(GSteps[GAt - 1]);
  end;
end;

procedure GameStep;
begin
  Tick(1 / 60);
end;

procedure GameCame(const AWhyNot: String);
begin
  if AWhyNot = '' then GShown := True else Say('a game did not open: ' + AWhyNot);
end;

{ No step from inside the timer: gtk2 and Cocoa do not call it again before it returns,
  and it does not return while a window that the step opened waits. While a game is open
  its steps are the time, and it may well call processmessages. }
procedure TLooker.Timed(Sender: TObject);
begin
  if GameIsOpen() then GLast := 0;
  if GQueued or ((Shown.Count = 0) and (GAt = 0)) then Exit;
  GQueued := True;
  Application.QueueAsyncCall(@Step, 0);
end;

procedure TLooker.Step(Data: PtrInt);
var
  now_, before: QWord;
begin
  GQueued := False;
  if GameIsOpen() then Exit;
  now_ := GetTickCount64;
  before := GLast;
  GLast := now_;
  if before <> 0 then Tick((now_ - before) / 1000);
end;

{ ---- what waits for a person ---- }

function OneLine(const AWords: String): String;
begin
  Result := StringReplace(StringReplace(AWords, #13, '', [rfReplaceAll]), #10, ' / ', [rfReplaceAll]);
end;

function Message(const ATitle, AMessage: String; AType: TMsgDlgType; AButtons: TMsgDlgButtons): TModalResult;
begin
  if mbYes in AButtons then
  begin
    Say('a message asked "' + OneLine(AMessage) + '", and got Yes');
    Result := mrYes;
  end
  else
  begin
    Say('a message said "' + OneLine(AMessage) + '", and got OK');
    Result := mrOk;
  end;
end;

function Line(const ATitle, APrompt: String; var AValue: String): Boolean;
begin
  Say('an input asked "' + OneLine(APrompt) + '", and got "' + OneLine(AValue) + '"');
  Result := True;
end;

function Chosen(ADialog: TCommonDialog): Boolean;
begin
  Say('a dialog opened (' + ADialog.ClassName + '), and got Cancel');
  Result := False;
end;

{ ---- the beginning ---- }

{$ifdef unix}
function setenv(Name, Value: PAnsiChar; Over: LongInt): LongInt; cdecl; external 'c';
{$endif}

procedure LookBegin;
{$ifdef windows}
var
  mine: HDESK;
  name: array[0..127] of WideChar;
  got: DWORD;
{$endif}
begin
  GameUnseen := True;
  GameLooked := @GameStep;
  GameCome := @GameCame;
  TrayUnseen := True;
  { Read by SDL when it comes: no window and no sound of a game. }
  {$ifdef windows}
  SetEnvironmentVariableW('SDL_VIDEO_DRIVER', 'dummy');
  SetEnvironmentVariableW('SDL_AUDIO_DRIVER', 'dummy');
  name[0] := #0;
  got := 0;
  GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()), UOI_NAME, @name[0], SizeOf(name) - 2, @got);
  if Pos('phosphor-look', String(UnicodeString(PWideChar(@name[0])))) <> 1 then
  begin
    mine := CreateDesktopW(PWideChar(UnicodeString('phosphor-look-' + IntToStr(GetCurrentProcessId()))),
                           nil, nil, 0, GENERIC_ALL, nil);
    if (mine = 0) or not SetThreadDesktop(mine) then
    begin
      Writeln(StdErr, 'phosphor look: this machine gives no desktop to draw on: ', SysErrorMessage(GetLastError()));
      Halt(2);
    end;
  end;
  {$else}
  setenv('SDL_VIDEO_DRIVER', 'dummy', 1);
  setenv('SDL_AUDIO_DRIVER', 'dummy', 1);
  {$endif}
  DialogExecuteHook := @Chosen;
  DialogMessageHook := @Message;
  DialogInputHook := @Line;
  with TLimit.Create(True) do
  begin
    FreeOnTerminate := True;
    Start;
  end;
end;

procedure LookGuiUp;
begin
  {$ifdef darwin}
  NSApplication.sharedApplication.setActivationPolicy(NSApplicationActivationPolicyProhibited);
  {$endif}
  {$if defined(unix) and not defined(darwin)}
  g_signal_add_emission_hook(g_signal_lookup('realize', GTK_TYPE_WIDGET), 0, @Realized, nil, nil);
  g_object_set(gtk_settings_get_default(), 'gtk-error-bell', [gint(0), nil]);
  {$endif}
  GLooker := TLooker.Create;
  GLooker.Shown := TFPList.Create;
  Screen.AddHandlerFormAdded(@GLooker.Added);
  Screen.AddHandlerRemoveForm(@GLooker.Removed);
  GTimer := TTimer.Create(nil);
  GTimer.Interval := 20;
  GTimer.OnTimer := @GLooker.Timed;
  GTimer.Enabled := True;
end;

end.
