unit PhosphorGameProto;
{ THROWAWAY: the SDL3 prototype of stage 2. Never merged. }
{$mode objfpc}{$H+}
{$codepage UTF8}
interface
uses PhosphorRegistry;
procedure RegisterGameProto(Reg: TPhosphorRegistry);
implementation
uses SysUtils, Classes, Math, dynlibs, PhosphorValue, PhosphorErrors, PhosphorHandles,
  Forms, Dialogs, ExtCtrls, Controls;

type
  PWin = Pointer; PRen = Pointer; PTex = Pointer;
  TFRect = record x, y, w, h: Single; end;
  PFRect = ^TFRect;
  TEvent = record case Integer of 0: (Typ: LongWord); 1: (pad: array[0..127] of Byte); 2: (al: Int64); end;
var
  Lib: TLibHandle = 0;
  SInit: function(f: LongWord): Boolean; cdecl;
  SQuit: procedure; cdecl;
  SErr: function: PAnsiChar; cdecl;
  SWinRen: function(t: PAnsiChar; w, h: LongInt; f: QWord; out win: PWin; out ren: PRen): Boolean; cdecl;
  SRenName, SVidName: function(r: Pointer): PAnsiChar; cdecl;
  SVsync: function(r: PRen; v: LongInt): Boolean; cdecl;
  SLogical: function(r: PRen; w, h, m: LongInt): Boolean; cdecl;
  STex: function(r: PRen; fmt: LongWord; acc, w, h: LongInt): PTex; cdecl;
  STexUpd: function(t: PTex; rc, px: Pointer; pitch: LongInt): Boolean; cdecl;
  SColor: function(r: PRen; cr, cg, cb, ca: Byte): Boolean; cdecl;
  SClear, SPresent: function(r: PRen): Boolean; cdecl;
  SDraw: function(r: PRen; t: PTex; s, d: PFRect; a: Double; c: Pointer; f: LongInt): Boolean; cdecl;
  SText: function(r: PRen; x, y: Single; s: PAnsiChar): Boolean; cdecl;
  SPoll: function(out e: TEvent): Boolean; cdecl;
  SNow: function: QWord; cdecl;
  SDelay: procedure(ns: QWord); cdecl;
  SKillRen, SKillWin: procedure(p: Pointer); cdecl;
  SKeys: function(n: Pointer): Pointer; cdecl;
type
  TSpr = class
    x, y, a: Double;
    constructor Create;
    destructor Destroy; override;
  end;
  TGame = class
    Win: PWin; Ren: PRen; Tex: PTex; Next, Work, Frames, T0: QWord; Pace, Closed: Boolean;
    destructor Destroy; override;
  end;
var
  Sprites: TFPList;

type TFpu = TFPUExceptionMask;
function Enter: TFpu;
begin
  Result := GetExceptionMask;
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
end;
procedure Leave(m: TFpu);
begin ClearExceptions(False); SetExceptionMask(m); end;

constructor TSpr.Create; begin Sprites.Add(Self); end;
destructor TSpr.Destroy; begin Sprites.Remove(Self); inherited; end;
destructor TGame.Destroy;
var m: TFpu;
begin
  m := Enter(); SKillRen(Ren); SKillWin(Win); SQuit(); Leave(m); inherited;
end;

function Load(out Why: String): Boolean;
const
{$ifdef WINDOWS} N = 'SDL3.dll'; {$else}{$ifdef DARWIN} N = 'libSDL3.dylib'; {$else} N = 'libSDL3.so.0'; {$endif}{$endif}
  procedure P(out f; const s: String);
  begin
    Pointer(f) := GetProcedureAddress(Lib, 'SDL_' + s);
    if Pointer(f) = nil then Why := 'SDL_' + s + ' missing';
  end;
var m: TFpu; d: String;
begin
  Why := '';
  if Lib <> 0 then Exit(True);
  d := ExtractFilePath(ParamStr(0));
  m := Enter();
  try
    Lib := LoadLibrary(d + N);
    {$ifdef DARWIN}
    if Lib = 0 then Lib := LoadLibrary(d + 'SDL3.framework/SDL3');
    if Lib = 0 then Lib := LoadLibrary(d + '../Frameworks/SDL3.framework/SDL3');
    {$endif}
    if Lib = 0 then Lib := LoadLibrary(N);
  finally Leave(m); end;
  if Lib = 0 then begin Why := 'no SDL3: ' + GetLoadErrorStr; Exit(False); end;
  P(SInit, 'Init'); P(SQuit, 'Quit'); P(SErr, 'GetError'); P(SWinRen, 'CreateWindowAndRenderer');
  P(SRenName, 'GetRendererName'); P(SVidName, 'GetCurrentVideoDriver'); P(SVsync, 'SetRenderVSync');
  P(SLogical, 'SetRenderLogicalPresentation'); P(STex, 'CreateTexture'); P(STexUpd, 'UpdateTexture');
  P(SColor, 'SetRenderDrawColor'); P(SClear, 'RenderClear'); P(SPresent, 'RenderPresent');
  P(SDraw, 'RenderTextureRotated'); P(SText, 'RenderDebugText'); P(SPoll, 'PollEvent');
  P(SNow, 'GetTicksNS'); P(SDelay, 'DelayPrecise'); P(SKillRen, 'DestroyRenderer'); P(SKillWin, 'DestroyWindow');
  P(SKeys, 'GetKeyboardState');
  Result := Why = '';
end;

function f_open(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame; why, t: String; m: TFpu; px: array[0..31, 0..31] of LongWord; i, j: Integer; ok: Boolean;
begin
  E := NoError(); Result := ValHandle(0);
  if not Load(why) then begin E := MakeError(peRuntime, why); Exit; end;
  g := nil; t := A[0].Str; m := Enter();
  try
    ok := SInit($20);
    if ok then
    begin
      g := TGame.Create;
      ok := SWinRen(PAnsiChar(t), Trunc(AsDouble(A[1])), Trunc(AsDouble(A[2])), QWord($2020) or (8 * Ord(AsDouble(A[3]) <> 0)), g.Win, g.Ren);
    end;
    if ok then
    begin
      SVsync(g.Ren, 0);
      SLogical(g.Ren, Trunc(AsDouble(A[1])), Trunc(AsDouble(A[2])), 2);
      for j := 0 to 31 do for i := 0 to 31 do
        if Sqr(i - 15.5) + Sqr(j - 15.5) < 230 then px[j, i] := $FF000000 or (i * 8) or ((j * 8) shl 8) or $C00000 else px[j, i] := 0;
      g.Tex := STex(g.Ren, $16762004, 0, 32, 32);
      ok := (g.Tex <> nil) and STexUpd(g.Tex, nil, @px, 128);
      g.Pace := True; g.Next := SNow(); g.T0 := g.Next;
    end;
    if not ok then why := StrPas(SErr());
  finally Leave(m); end;
  if not ok then begin E := MakeError(peRuntime, 'SDL: ' + why); Exit; end;
  Result := ValHandle(RegisterHandle(g));
end;

function Gm(const V: TValue): TGame; begin Result := TGame(HandleObj(V.Hnd)); end;
function Sp(const V: TValue): TSpr; inline; begin Result := TSpr(HandleObj(V.Hnd)); end;

function f_step(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame; m: TFpu; ev: TEvent; i: Integer; s: TSpr; d: TFRect; t, n: QWord; line: String;
begin
  E := NoError(); g := Gm(A[0]); m := Enter();
  try
    t := SNow();
    while SPoll(ev) do if (ev.Typ = $100) or (ev.Typ = $210) then g.Closed := True;
    SColor(g.Ren, 20, 20, 40, 255); SClear(g.Ren);
    d.w := 32; d.h := 32;
    for i := 0 to Sprites.Count - 1 do
    begin
      s := TSpr(Sprites.List^[i]);
      d.x := s.x - 16; d.y := s.y - 16;
      SDraw(g.Ren, g.Tex, nil, @d, s.a, nil, 0);
    end;
    line := IntToStr(Sprites.Count) + ' sprites'; SColor(g.Ren, 255, 255, 255, 255);
    SText(g.Ren, 8, 8, PAnsiChar(line));
    SPresent(g.Ren);
    n := SNow(); g.Work += n - t; Inc(g.Frames);
    if g.Pace then
    begin
      g.Next += 16666667;
      if g.Next > n then SDelay(g.Next - n) else g.Next := n;
    end;
  finally Leave(m); end;
  Result := ValBool(not g.Closed);
end;

function f_sprite(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSpr;
begin E := NoError(); s := TSpr.Create; s.x := AsDouble(A[1]); s.y := AsDouble(A[2]); Result := ValHandle(RegisterHandle(s)); end;
function f_moveby(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSpr;
begin E := NoError(); s := Sp(A[0]); s.x += AsDouble(A[1]); s.y += AsDouble(A[2]); Result := A[0]; end;
function f_turn(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Sp(A[0]).a += AsDouble(A[1]); Result := A[0]; end;
function f_x(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Result := ValDouble(Sp(A[0]).x); end;
function f_y(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Result := ValDouble(Sp(A[0]).y); end;
function f_pace(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Gm(A[0]).Pace := AsDouble(A[1]) <> 0; Result := A[0]; end;
function f_info(const A: array of TValue; out E: TPhosphorError): TValue;
var m: TFpu;
begin E := NoError(); m := Enter(); Result := ValStr(StrPas(SVidName(nil)) + '/' + StrPas(SRenName(Gm(A[0]).Ren))); Leave(m); end;
function f_workms(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Result := ValDouble(Gm(A[0]).Work / Gm(A[0]).Frames / 1e6); end;
function f_ms(const A: array of TValue; out E: TPhosphorError): TValue;
begin E := NoError(); Result := ValDouble(SNow() / 1e6); end;

type TCloser = class n: Integer; procedure Tick(Sender: TObject); end;
procedure TCloser.Tick(Sender: TObject);
begin
  Inc(n); TTimer(Sender).Enabled := False;
  if Screen.ActiveCustomForm <> nil then Screen.ActiveCustomForm.ModalResult := mrOk;
end;
// A modal LCL dialog, opened with the game window up; it closes itself after a second.
function f_dialog(const A: array of TValue; out E: TPhosphorError): TValue;
var f: TForm; t: TTimer; c: TCloser;
begin
  E := NoError(); c := TCloser.Create; f := CreateMessageDialog('A dialog over the game', mtInformation, [mbOK]); t := TTimer.Create(nil);
  t.Interval := 1000; t.OnTimer := @c.Tick; t.Enabled := True;
  Result := ValDouble(f.ShowModal * 100 + c.n);
  t.Free; f.Free; c.Free;
end;

procedure RegisterGameProto(Reg: TPhosphorRegistry);
begin
  Reg.Add('pg_open@:$nnn', @f_open); Reg.Add('pg_step?:@', @f_step); Reg.Add('pg_sprite@:@nn', @f_sprite);
  Reg.Add('pg_moveby@:@nn', @f_moveby); Reg.Add('pg_turn@:@n', @f_turn); Reg.Add('pg_x:@', @f_x); Reg.Add('pg_y:@', @f_y);
  Reg.Add('pg_pace@:@n', @f_pace); Reg.Add('pg_info$:@', @f_info); Reg.Add('pg_workms:@', @f_workms); Reg.Add('pg_ms:', @f_ms);
  Reg.Add('pg_dialog:', @f_dialog);
end;
initialization
  Sprites := TFPList.Create;
end.
