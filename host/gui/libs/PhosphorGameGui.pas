{******************************************************************************
  Phosphor BASIC -- games in a host that has a GUI too (a GUI package)

  MIT License. Copyright (c) 2026 Andre Murta.

    sprite@(g@, bm@)     a sprite with the picture of a bitmap@

  The games themselves are in host/packages/PhosphorGameLib and know nothing of the LCL.
  This is where the two meet. A GAME IS NOT A FORM: each would read the other's events,
  so a game does not open while a form is shown, and while it is open no form is shown
  and no timer ticks. A message box or a file dialog over a game is fine.
******************************************************************************}
unit PhosphorGameGui;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Forms, Graphics,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorGuiCore, PhosphorBitmapLib,
  PhosphorPicture, {$ifdef darwin} PhosphorCocoa, {$endif} PhosphorGameLib;

procedure RegisterGameGuiFuncs(Reg: TPhosphorRegistry);

implementation

{ A handler that runs a game keeps the event it answers from ever ending. }
function NotInEvent(const AWhat: String; out E: TPhosphorError): Boolean;
begin
  E := NoError();
  Result := not GuiInDispatch();
  if not Result then
    E := MakeError(peRuntime, AWhat + ': this is inside an event of a form or a timer; ' +
                   'let it end, and run the game from the program itself');
end;

function MayOpen(out E: TPhosphorError): Boolean;
var
  i: Integer;
begin
  { One that could never take a step would only keep the forms and the timers waiting. }
  if not NotInEvent('game_open@', E) then Exit(False);
  Result := True;
  for i := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[i].Visible then
    begin
      E := MakeError(peRuntime, 'game_open@: a form is shown; close or hide it first');
      Exit(False);
    end;
  { Without this the window of a program that has shown no form never gets the
    keyboard, and SDL drops every key. }
  {$ifdef darwin} MacActivate(); {$endif}
end;

function MayStep(out E: TPhosphorError): Boolean;
begin
  Result := NotInEvent('game_step?', E);
end;

{ The bridge of control_set@ asks before it writes a property by name. }
function MaySet(AObject: TObject; const AName: String; AValue: Int64; out E: TPhosphorError): Boolean;
begin
  E := NoError();
  Result := (AValue = 0) or not (AObject is TCustomForm) or not SameText(AName, 'Visible') or
            GuiMayShow('control_set@', E);
end;

function f_sprite(const A: array of TValue; out E: TPhosphorError): TValue;
var
  o: TObject;
  b: TBitmap;
  p: TPicturePixels;
  before: Integer;
begin
  E := NoError();
  Result := ValHandle(0);
  before := GGuiError;
  if not GuiResolveObj(A[1].Hnd, TBitmap, o) then
  begin
    GGuiError := before;                    // it is a game's error, and told as one
    GameFail(GAME_ERR_HANDLE, 'sprite@: the second argument is no bitmap');
    Exit;
  end;
  b := TBitmap(o);
  if not GamePictureFits('sprite@', b.Width, b.Height, E) then Exit;
  p := PixelsOfBitmap(b);
  try
    Result := GameSpriteOf('sprite@', A[0].Hnd, p, E);
  finally
    p.Free;
  end;
end;

procedure RegisterGameGuiFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('sprite@:@@', @f_sprite);
end;

initialization
  GameMayOpen := @MayOpen;
  GameMayStep := @MayStep;
  GuiScreenTaken := @GameIsOpen;
  GuiAddPropGate(@MaySet);

end.
