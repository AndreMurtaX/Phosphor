{******************************************************************************
  phosphorguitest -- the headless GUI suite runner (a GUI-linked host)

  MIT License. Copyright (c) 2026 Andre Murta.

  The counterpart of phosphortest for the GUI packages. It links the LCL (which
  the engine may not) and registers the GUI libraries alongside the test library,
  then runs one GUI .bas file and reports the assertion tally byte-exact, exactly
  as phosphortest does. It NEVER shows a window or enters the message loop: GUI
  tests construct controls, round-trip properties, and fire events with
  button_click, all headless. Application.Initialize brings up the widgetset (on
  Windows win32, no display; on Linux gtk2, against the session's live display,
  set by the test script) so controls can be built.

  Exit code: 0 all passed, 1 assertions failed, 2 did not compile/run, 4 the
  message loop hung and the watchdog ended the run (see TWatchdog).

  It does enter the message loop when a test file calls app_run(), which is why
  the watchdog exists. `phosphorguitest <file.bas> --watchdog-ms N` shortens it,
  so scripts/test-gui.* can make a hang happen on purpose without waiting 30 s.
******************************************************************************}
program phosphorguitest;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

uses
  {$ifdef unix} BaseUnix, {$endif}   // fpExit, for the watchdog's immediate exit
  {$ifdef windows} Windows, InterfaceBase, {$endif}   // gui_test_taskbar? asks Windows itself
  Interfaces,   // the LCL widgetset (win32 / gtk2 / cocoa), selected at build time
  {$ifdef darwin} PhosphorCocoa, {$endif}   // a window of ours must take the focus
  Forms, Clipbrd, LCLType, ExtCtrls, StdCtrls, ComCtrls, Controls, Dialogs, System.UITypes,
  SysUtils, Classes,
  PhosphorEngine, PhosphorValue, PhosphorErrors, PhosphorTestLib, PhosphorVM,
  PhosphorGuiCore, PhosphorControlLib, PhosphorFormLib, PhosphorButtonLib,
  PhosphorLabelLib, PhosphorEditLib, PhosphorChoiceLib,
  PhosphorContainerLib, PhosphorRangeLib, PhosphorMenuLib, PhosphorTimerLib,
  PhosphorImageLib, PhosphorGridLib, PhosphorTreeListLib, PhosphorCanvasLib,
  PhosphorBitmapLib, PhosphorChartLib, PhosphorDialogLib, PhosphorMiscLib,
  PhosphorSdl, PhosphorGameLib, PhosphorGameAudio, PhosphorGameGui;

function ReadSource(const APath: String): String;
var
  fs: TFileStream;
  len: Int64;
begin
  Result := '';
  fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    len := fs.Size;
    SetLength(Result, len);
    if len > 0 then fs.ReadBuffer(Result[1], len);
  finally
    fs.Free;
  end;
  if (Length(Result) >= 3) and (Result[1] = #$EF) and
     (Result[2] = #$BB) and (Result[3] = #$BF) then
    Delete(Result, 1, 3);
end;

{ The host services, as a TEST RUNNER can honestly provide them.

  processmessages() and the clipboard are the real thing -- the widgetset is up,
  so a .bas test can drive them and see a host answer rather than the
  absent-service answer that tests/suite/17_host_services pins headlessly.

  handlemessage() is deliberately NOT the real thing here, and this is the
  interesting one. Application.HandleMessage WAITS for a message; in an unattended
  runner with no window and nobody clicking, that wait never ends and the suite
  hangs. So this runner reports that it CANNOT handle one -- which is precisely
  what the seam's 0 means, and is true: it cannot, not without hanging. The
  interactive host (phosphorgui) installs the real, blocking one. A test asserting
  the difference is tests/gui/16_host_services. }
type
  TGuiTestServices = class
    function Pump: Integer;
    function PumpOne: Integer;
    function ClipCopy(const AText: String): Boolean;
    function ClipPaste(out AText: String): Boolean;
    procedure HandlerFault(const AHandler: String; ALine: Integer; const AMessage: String);
  end;

var
  { EVENT HANDLERS THAT FAULTED (2026-10-08). GuiCallBack catches a handler's
    error, sets gui_error() to 2 and carries on -- right for a program, and it
    meant an assertion inside a handler whose own argument raised was SKIPPED in
    this runner, neither passed nor failed, with no trap anywhere (an adversarial
    review of the error-trap audit). The fault now reaches this runner through
    GuiOnHandlerFault; a test that provokes one ON PURPOSE reads and clears the
    count with gui_test_handler_faults(), and any other fails the run when the
    file ends (CheckModalLedger). }
  GHandlerFaults: Integer = 0;
  GFirstFault: String = '';

procedure TGuiTestServices.HandlerFault(const AHandler: String; ALine: Integer;
  const AMessage: String);
begin
  Inc(GHandlerFaults);
  if GFirstFault = '' then
    GFirstFault := Format('%s, line %d: %s', [AHandler, ALine, AMessage]);
end;

function TGuiTestServices.Pump: Integer;
begin
  Application.ProcessMessages;
  Result := 1;
end;

function TGuiTestServices.PumpOne: Integer;
begin
  Result := 0;   // see the note above: waiting here would be a hang, not a test
end;

{ THE CLIPBOARD IS A CONTENDED OS RESOURCE. On Windows every access opens and
  closes it, and any other process holding it at that instant -- a clipboard
  manager, the shell, another Phosphor call a millisecond earlier -- makes the
  attempt fail. Measured here: a tight copy/paste/copy loop failed on roughly one
  access in three, with no pattern in the CONTENT at all. A single try is not a
  clipboard implementation; it is a coin flip a script has to code around. Three
  quick attempts is what turns it back into a service. If all three fail the
  answer is still False -- reported, never fabricated. }
function ClipRetryCopy(const AText: String): Boolean;
var i: Integer;
begin
  // WRITE, THEN CONFIRM. The write does not land synchronously: a paste issued
  // straight after a copy reproducibly read the PREVIOUS contents -- two bytes
  // where seventeen had just been stored -- and reported no error, because the
  // read really had succeeded. It just read the old value. copytext$ is
  // documented to answer the text it stored, so it must not answer until the
  // clipboard actually holds it.
  for i := 1 to 6 do
  begin
    try
      if AText = '' then
      begin
        // Storing the empty string is CLEARING, and it has to be done with Clear:
        // assigning '' to AsText left the previous text in place, so copytext$("")
        // reported success and the next pastetext$ answered the old value.
        Clipboard.Clear;
        if not Clipboard.HasFormat(CF_Text()) then Exit(True);
      end
      else
      begin
        Clipboard.AsText := AText;
        if Clipboard.HasFormat(CF_Text()) and (Clipboard.AsText = AText) then Exit(True);
      end;
    except
      on Exception do ;    // held by someone else; wait and try again
    end;
    Sleep(15);
  end;
  Result := False;
end;

function ClipRetryPaste(out AText: String): Boolean;
var i: Integer; threw: Boolean;
begin
  AText := '';
  threw := False;
  for i := 1 to 3 do
  begin
    try
      if Clipboard.HasFormat(CF_Text()) then
      begin
        AText := Clipboard.AsText;
        Exit(True);
      end;
    except
      on Exception do threw := True;
    end;
    Sleep(15);
  end;
  // No text format after three tries. Either the clipboard genuinely holds no
  // text -- readable, and '' is the true answer -- or every attempt failed, which
  // is not the same thing and must not answer as if it were. The two are told
  // apart by PERSISTENCE: contention clears within the retries, an empty
  // clipboard does not. A clipboard held by another process for longer than that
  // reads as empty; that is the bound, and it is stated rather than hidden.
  Result := not threw;
end;

function TGuiTestServices.ClipCopy(const AText: String): Boolean;
begin
  Result := ClipRetryCopy(AText);
end;

function TGuiTestServices.ClipPaste(out AText: String): Boolean;
begin
  Result := ClipRetryPaste(AText);
end;

procedure WriteSummary;
var
  s: String;
begin
  s := 'passed: ' + IntToStr(AssertsPassed) + #10 +
       'failed: ' + IntToStr(AssertsFailed) + #10;
  FileWrite(StdOutputHandle, s[1], Length(s));
end;

{$ifdef windows}
procedure ExitProcess(uExitCode: Cardinal); stdcall; external 'kernel32.dll';
{$endif}

{ The process ends HERE, without running finalization. Used only by the watchdog,
  whose caller is a timer dispatch inside a stuck message loop: Halt would unwind
  through the LCL's finalization with that loop, the widgetset and live forms on
  the stack, and on gtk2 nobody has measured whether that returns. A hang is
  already fatal to the file, so there is nothing left to tidy -- the report has
  been written by the time this is called. }
procedure EndNow(ACode: Integer);
begin
  {$ifdef windows}
  ExitProcess(ACode);
  {$else}
  fpExit(ACode);
  {$endif}
end;

var
  WatchdogMs: Integer = 30000;

{ THE WATCHDOG. A test file may enter the real message loop (app_run), and a loop
  that is never asked to end does not fail -- it HANGS, which tells nobody anything
  and blocks every suite queued behind it. This timer can only fire while a message
  loop is pumping, which is exactly the stuck case.

  IT ENDS THE RUN, AND IT USED NOT TO (ledger d56). It called
  Application.Terminate, which sets a flag the LCL never clears: app_run()
  returned, the file carried on, and every later app_run() in it returned at once
  without dispatching anything -- so one hang was reported as a screenful of
  failures about timers and events that never got a loop to run in, and the case
  that actually hung was one line among them. Measured on
  tests/gui/watchdog/hang.bas before the change: `passed: 2`, the case after the
  hang counted as a pass. Now the hang is the LAST thing the file reports: the
  failures so far, the summary, and exit 4, at once. }
type
  TWatchdog = class
    procedure Bark(Sender: TObject);
  end;

procedure ReportFailures; forward;

procedure TWatchdog.Bark(Sender: TObject);
begin
  Writeln(StdErr, Format('phosphorguitest: the message loop did not end within %d ms -- ' +
                         'app_run() was entered and nothing called app_quit(); the run ' +
                         'ends here', [WatchdogMs]));
  Inc(AssertsFailed);
  ReportFailures();
  Flush(StdErr);
  WriteSummary();
  EndNow(4);
end;

var
  eng: TPhosphorEngine;
  GuiSvc: TGuiTestServices;
  Dog: TWatchdog;
  DogTimer: TTimer;
  gsvc: THostServices;
  path: String;
  rc: Integer;
{ gui_test_fire(c@, event$) -- TEST ONLY, and only in this runner: run the event a
  person's action would, so a handler bound to it can be seen to run.

  MEASURED on win32 and gtk2 alike (2026-10-08): a change made from code fires
  the handler of a radio button, a radio group, a toggle box, a spin edit and a
  track bar, but NOT of a combo box (itemindex), a list box (itemindex, onclick)
  or a tab control (tabindex), with a window or without one -- and a paint box is
  never painted without a window on screen. (A memo was on that list, measured
  headless, and wrongly: with a window its text set from code DOES fire, as
  gui-edit.md says -- an adversarial review caught the pin, the same day.) This
  calls the LCL's OWN method each user action ends in, read in the LCL source
  rather than assumed: TCustomComboBox.Change calls OnChange; TTabControl.Change
  calls it too; TCustomListBox.Click is TControl.Click; TPaintBox.Paint calls
  OnPaint. A tray icon's click has
  no such method -- the LCL raises it from the widgetset -- so its handler is
  called directly, which proves only which event the binding wired.

  It is not part of the language: it lives in this test host, which no shipped
  binary links (CLAUDE.md: test-only stand-ins stay out of the libraries).
  Answers 1 when it ran an event and 0 for a pairing it does not know. }
type
  TFireCombo = class(TCustomComboBox);
  TFireList = class(TCustomListBox);
  TFireTab = class(TTabControl);
  TFirePaint = class(TPaintBox);

function f_gui_test_fire(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
    ev: String;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GuiResolve(Args[0].Hnd, TComponent, c) then Exit;
  ev := LowerCase(Args[1].Str);
  if (ev = 'change') and (c is TCustomComboBox) then TFireCombo(c).Change
  else if (ev = 'change') and (c is TTabControl) then TFireTab(c).Change
  else if (ev = 'click') and (c is TCustomListBox) then TFireList(c).Click
  else if (ev = 'paint') and (c is TPaintBox) then TFirePaint(c).Paint
  else if (ev = 'click') and (c is TTrayIcon) then
  begin
    if Assigned(TTrayIcon(c).OnClick) then TTrayIcon(c).OnClick(c);
  end
  else Exit;
  Result := ValInt(1);
end;

{ THE MODALS, ANSWERED (2026-10-08). This runner installs PhosphorDialogLib's
  three hooks, so NO DIALOG IS EVER SHOWN IN A TEST: a test queues the answers it
  wants with gui_test_answer(accept, value$), and each modal takes the next one.
  A modal with nothing queued is CANCELLED and counted (gui_test_unanswered()),
  never shown -- a test that forgot an answer fails on the count instead of
  waiting for a person, the same principle as the watchdog. What each modal was
  asked to show is kept for gui_test_asked$(field$): kind (the dialog's class in
  lower case, or "message" / "input"), title, prompt (a message's text), default,
  filter, initialdir, filename (as the dialog was handed it), type ("information"
  / "confirmation"), buttons ("ok" or "yes,no").
  An accepted answer is applied as a person's choice would be: a file or folder
  dialog's FileName, a colour dialog's Color, a font dialog's font name, an
  input's text. Test only; nothing here is part of the language. }
var
  GAnsMode: array of Integer;    // 1 accept, 0 cancel, -1 dismissed (Esc / [X])
  GAnsValue: array of String;
  GAnsKind: array of String;     // '' = any kind of modal
  GAnsHead: Integer = 0;
  GAsked: TStringList = nil;   // name=value for the last modal
  GAskedCount: Integer = 0;
  GUnanswered: Integer = 0;
  GMisrouted: Integer = 0;     // an answer queued for one kind, taken by another

{ The next answer for a modal of kind AKind: its mode (1 accept, 0 cancel, -1
  dismissed) and value. Nothing queued is a CANCEL, counted -- never shown. An
  answer that named another kind is still consumed, and counted as misrouted,
  so a test whose dialogs come in an order it did not expect fails rather than
  feeding one dialog's answer to another. }
function NextAnswer(const AKind: String; out AValue: String): Integer;
begin
  AValue := '';
  if GAnsHead >= Length(GAnsMode) then
  begin
    Inc(GUnanswered);
    Exit(0);
  end;
  Result := GAnsMode[GAnsHead];
  AValue := GAnsValue[GAnsHead];
  if (GAnsKind[GAnsHead] <> '') and (GAnsKind[GAnsHead] <> AKind) then Inc(GMisrouted);
  Inc(GAnsHead);
end;

{ THE MODAL FORMS, ACTED IN (2026-10-10). A modal FORM is not a question with an
  answer: the program works inside it -- fills its fields, presses its buttons --
  while form_showmodal waits. So this runner installs PhosphorFormLib's
  FormShowModalHook, and a test queues, with gui_test_modal(fn$), the name of a
  BASIC function to run INSIDE the next modal form: it is called with the form's
  handle, does what a person would, and the form's ModalResult when it returns is
  what form_showmodal answers -- 1 when it clicked a button whose
  button_modalresult@ is 1, the value it gave form_modalresult@, and so on. Like
  the dialogs: a modal form with nothing queued is not shown, it is cancelled (2)
  and counted, and a function left in the queue fails the file. A function that
  returns with the form still unanswered is a person who has not finished: the
  NEXT queued function acts on the same form (round by round, see TestShowModal),
  and only a form still open when the queue runs out is counted, and answered 2.
  Test only. }
var
  GModalFns: array of String;
  GModalHead: Integer = 0;
  GModalUnqueued: Integer = 0;
  GModalLeftOpen: Integer = 0;

{ One round of a person's actions inside a modal form: the next queued
  function, called with the form. PhosphorFormLib runs the session -- visible,
  modal, CloseQuery and OnClose on an answer, a veto that keeps it open -- and
  calls this again while the form is unanswered; each call takes the next
  function, as a person tries again. With nothing queued: on the first round
  the form was shown with nothing to act in it, on a later one it was left open
  -- each counted, and the session answers 2. }
function TestShowModal(AVM: TObject; AForm: TCustomForm; AHandle: Int64;
  ARound: Integer): Boolean;
var fn: String;
begin
  if GModalHead >= Length(GModalFns) then
  begin
    if ARound = 1 then Inc(GModalUnqueued) else Inc(GModalLeftOpen);
    Exit(False);
  end;
  fn := GModalFns[GModalHead];
  Inc(GModalHead);
  GuiCallBack(TPhosphorVM(AVM), fn, [ValHandle(AHandle)]);
  Result := True;
end;

{ gui_test_modal(fn$) -- run fn$(form@) inside the next modal form; answers how
  many are queued. }
function f_gui_test_modal(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  SetLength(GModalFns, Length(GModalFns) + 1);
  GModalFns[High(GModalFns)] := Args[0].Str;
  Result := ValInt(Length(GModalFns) - GModalHead);
end;

{ gui_test_taskbar?(f@) -- would the system give this window a button on the taskbar?
  Asked of the window and not of the library: on Windows it is made (never shown) and
  judged by the shell's own rule -- a window nobody owns that is not a tool window,
  or one with WS_EX_APPWINDOW. Elsewhere the form's property is all there is to ask. }
{$ifdef windows}
type
  TWidgetSetAccess = class(TWidgetSet);   // GetAppHandle is protected
{$endif}

function f_gui_test_taskbar(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  c: TComponent;
  {$ifdef windows}h: HWND; ex: PtrInt;{$endif}
begin
  Err := NoError;
  Result := ValBool(False);
  if not GuiResolve(Args[0].Hnd, TForm, c) then Exit;
  {$ifdef windows}
  h := TForm(c).Handle;
  ex := GetWindowLongPtr(h, GWL_EXSTYLE);
  Result := ValBool(((ex and WS_EX_APPWINDOW) <> 0) or
    ((GetWindow(h, GW_OWNER) = 0) and ((ex and WS_EX_TOOLWINDOW) = 0)) or
    // the LCL's own window, which would show a button in the place of this one's
    (TForm(c).Showing and IsWindowVisible(TWidgetSetAccess(WidgetSet).GetAppHandle)));
  {$else}
  Result := ValBool(TForm(c).ShowInTaskBar = stAlways);
  {$endif}
end;

{ gui_test_pending() -- how many frees are waiting for a safe moment. Test only:
  what the in-modal flush KEEPS (anything born before the session) is otherwise
  invisible to a script, whose handle died at control_free, and a use after
  free under the LCL leaves no sign a test can read (round-6 review). }
function f_gui_test_pending(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(GuiPendingMark());
end;

{ THE LEDGER, read when a file ends: a modal asked with no answer queued, an
  answer nothing used, or an answer taken by the wrong kind of modal FAILS the
  run. The runner said a forgotten answer "fails on the count", and nothing read
  the count -- three unanswered modals ended `passed: 3` (2026-10-08). }
procedure CheckModalLedger;
var left: Integer;
begin
  if GHandlerFaults > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('handler: %d event handler fault(s) no test acknowledged -- the first: %s',
                        [GHandlerFaults, GFirstFault]));
  end;
  left := Length(GAnsMode) - GAnsHead;
  if GUnanswered > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal: %d dialog(s) asked with no answer queued', [GUnanswered]));
  end;
  if left > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal: %d queued answer(s) never used', [left]));
  end;
  if GMisrouted > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal: %d answer(s) taken by a different kind of dialog', [GMisrouted]));
  end;
  if GModalUnqueued > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal form: %d shown with no gui_test_modal function queued', [GModalUnqueued]));
  end;
  if Length(GModalFns) - GModalHead > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal form: %d gui_test_modal function(s) never used', [Length(GModalFns) - GModalHead]));
  end;
  if GModalLeftOpen > 0 then
  begin
    Inc(AssertsFailed);
    Failures.Add(Format('modal form: %d left unanswered by its gui_test_modal function', [GModalLeftOpen]));
  end;
end;

procedure Asked(const AKind, ATitle, APrompt, ADefault: String);
begin
  if GAsked = nil then GAsked := TStringList.Create();
  GAsked.Clear();
  GAsked.Values['kind'] := AKind;
  GAsked.Values['title'] := ATitle;
  GAsked.Values['prompt'] := APrompt;
  GAsked.Values['default'] := ADefault;
  Inc(GAskedCount);
end;

function TestExecute(ADialog: TCommonDialog): Boolean;
var v: String;
begin
  Asked(LowerCase(ADialog.ClassName), ADialog.Title, '', '');
  if ADialog is TFileDialog then
  begin
    GAsked.Values['filter'] := TFileDialog(ADialog).Filter;
    GAsked.Values['initialdir'] := TFileDialog(ADialog).InitialDir;
    GAsked.Values['filename'] := TFileDialog(ADialog).FileName;
  end;
  Result := NextAnswer(LowerCase(ADialog.ClassName), v) = 1;
  { A CANCEL CHANGES NOTHING, as a real dialog's does: neither the OS dialogs nor
    the LCL write a name back when Execute answers False. (A first draft set the
    typed name on cancel, to make "cancelled answers nothing" falsifiable; it
    made the harness unlike every real dialog, and with a real one a dialog made
    inside the call is still empty on cancel -- so a library that ignored
    Execute's answer there would answer the same "" and is not a defect anyone
    can see. Recorded as an equivalent mutant, 2026-10-08.) }
  if not Result then Exit;
  if ADialog is TFileDialog then TFileDialog(ADialog).FileName := v
  else if ADialog is TColorDialog then TColorDialog(ADialog).Color := StrToIntDef(v, TColorDialog(ADialog).Color)
  else if ADialog is TFontDialog then TFontDialog(ADialog).Font.Name := v;
end;

function TestMessage(const ATitle, AMessage: String; AType: TMsgDlgType;
  AButtons: TMsgDlgButtons): TModalResult;
var v, b: String;
begin
  Asked('message', ATitle, AMessage, '');
  if AType = mtConfirmation then GAsked.Values['type'] := 'confirmation'
  else if AType = mtInformation then GAsked.Values['type'] := 'information'
  else GAsked.Values['type'] := 'other';
  b := '';
  if mbOK in AButtons then b := b + ',ok';
  if mbYes in AButtons then b := b + ',yes';
  if mbNo in AButtons then b := b + ',no';
  GAsked.Values['buttons'] := Copy(b, 2, MaxInt);
  case NextAnswer('message', v) of
    1: if mbYes in AButtons then Result := mrYes else Result := mrOK;
    0: if mbNo in AButtons then Result := mrNo else Result := mrCancel;
  else
    Result := mrCancel;   // dismissed: Esc or the [X], which the LCL answers mrCancel
  end;
end;

function TestInput(const ATitle, APrompt: String; var AValue: String): Boolean;
var v: String;
begin
  Asked('input', ATitle, APrompt, AValue);
  Result := NextAnswer('input', v) = 1;
  if Result then AValue := v;
end;

{ gui_test_answer(mode, value$ [, kind$]) -- queue the next modal's answer: mode 1
  accept, 0 cancel, -1 dismissed; kind$ (a dialog's class in lower case,
  "message" or "input") makes it an error for another kind to take it. }
function QueueAnswer(AMode: Integer; const AValue, AKind: String): Integer;
var n: Integer;
begin
  n := Length(GAnsMode);
  SetLength(GAnsMode, n + 1);
  SetLength(GAnsValue, n + 1);
  SetLength(GAnsKind, n + 1);
  GAnsMode[n] := AMode;
  GAnsValue[n] := AValue;
  GAnsKind[n] := AKind;
  Result := n + 1 - GAnsHead;   // answers still waiting
end;

function f_gui_test_answer(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(QueueAnswer(Trunc(AsDouble(Args[0])), Args[1].Str, ''));
end;

function f_gui_test_answer_kind(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(QueueAnswer(Trunc(AsDouble(Args[0])), Args[1].Str, LowerCase(Args[2].Str)));
end;

{ gui_test_handler_faults() -- how many event handlers faulted, and the count back to
  0. A test that makes a handler fault ON PURPOSE says so with this. Test only. }
function f_gui_test_handler_faults(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(GHandlerFaults);
  GHandlerFaults := 0;
  GFirstFault := '';
end;

{ gui_test_acknowledge() -- how many modals went unanswered, and the count back to
  0. A test that provokes one ON PURPOSE says so with this; any other unanswered
  modal fails the run when the file ends (CheckModalLedger). Test only. }
function f_gui_test_acknowledge(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(GUnanswered);
  GUnanswered := 0;
end;

{ gui_test_selection(e@) -- an edit's selection length. edit_selectall@ selects
  and the language has no reader for a selection, so this is the only way a test
  can see it worked. Test only. }
function f_gui_test_selection(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError();
  Result := ValInt(-1);
  if GuiResolve(Args[0].Hnd, TCustomEdit, c) then Result := ValInt(TCustomEdit(c).SelLength);
end;

function f_gui_test_asked_field(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if GAsked = nil then Result := ValStr('') else Result := ValStr(GAsked.Values[Args[0].Str]);
end;

function f_gui_test_asked(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(GAskedCount);
end;

function f_gui_test_unanswered(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(GUnanswered);
end;

{ Turns an escaped exception into a reported failure. A class method rather than a
  free procedure because Application.OnException wants a method pointer. }
type
  TGuiTestCrash = class
    class procedure Report(Sender: TObject; E: Exception);
  end;

class procedure TGuiTestCrash.Report(Sender: TObject; E: Exception);
begin
  Writeln(StdErr, 'phosphorguitest: unhandled ', E.ClassName, ': ', E.Message);
  Flush(StdErr);
  Halt(3);   // never a dialog, never a wait
end;

{ The watchdog and the host-services object live as long as the run and are
  released at the two exits that can reach them -- the three earlier Halts happen
  before either exists. ORDER MATTERS: DogTimer holds a method pointer into Dog,
  so the timer is destroyed first; freeing Dog first would leave an armed timer
  pointing at dead memory for as long as it takes to reach Halt.

  This exists because of the notes, and the notes were right. `Dog` and `GuiSvc`
  were assigned and then only ever read through `@Dog.Bark` / `@GuiSvc.Pump`,
  which FPC's dataflow does not count as a use -- so it said "assigned but never
  used", and what that was really pointing at is that nothing ever released them.
  Both notes had been live in the tree for as long as this file has existed and
  were invisible until 2026-09-15, when this runner started reading its own build
  log instead of checking whether the binary appeared. }
{ THE LEDGER AND THE FAILURES, AT EVERY EXIT THAT REPORTS (2026-10-08, second
  adversarial round). Only the file's normal end read the ledger: a run ended by
  the watchdog or by a fault at top level printed the hang or the fault and
  nothing else, though an unacknowledged handler fault may be exactly what caused
  either. Each still exits non-zero; what was missing was the report. }
procedure ReportFailures;
var
  i: Integer;
begin
  CheckModalLedger();
  if Assigned(Failures) then
    for i := 0 to Failures.Count - 1 do
      Writeln(StdErr, '  FAIL ', Failures[i]);
end;

{ FREED MEMORY IS POISONED IN THIS RUNNER (2026-10-09, round 3).

  A use-after-free of an LCL object is SILENT on the release heap: the block
  keeps its bytes until something reuses it, so a control freed inside its own
  change handler -- with TCustomCheckBox.SetState still on the stack, about to
  call `inherited Click` on it -- read its old fields back and the run passed.
  The defect was found only under heaptrc, which fills every freed block with
  $F0. That fill is what is installed here, and nothing else of heaptrc: its
  leak report writes to stdout, which is the golden. Every block is filled
  with $F0 before the heap takes it back, so a method pointer read out of a
  dead object is $F0F0F0F0F0F0F0F0 and calling it is an access violation the
  run REPORTS, every time, on both widgetsets. Test only: no shipped binary
  links this program. }
var
  GHeapBelow: TMemoryManager;

function PoisonFreeMem(P: Pointer): PtrUInt;
begin
  if P <> nil then FillChar(P^, GHeapBelow.MemSize(P), $F0);
  Result := GHeapBelow.FreeMem(P);
end;

function PoisonFreeMemSize(P: Pointer; Size: PtrUInt): PtrUInt;
begin
  if P <> nil then FillChar(P^, GHeapBelow.MemSize(P), $F0);
  Result := GHeapBelow.FreeMemSize(P, Size);
end;

procedure PoisonFreedMemory;
var
  mm: TMemoryManager;
begin
  GetMemoryManager(GHeapBelow);
  mm := GHeapBelow;
  mm.FreeMem := @PoisonFreeMem;
  mm.FreeMemSize := @PoisonFreeMemSize;
  SetMemoryManager(mm);
end;

procedure ReleaseGuiFixtures;
begin
  FreeAndNil(DogTimer);
  FreeAndNil(Dog);
  GuiOnHandlerFault := nil;   // a method pointer into GuiSvc, cleared first for the same reason
  FreeAndNil(GuiSvc);
  FreeAndNil(GAsked);
end;

begin
  { --sdl-check: can this binary load what a game needs? For the runner, which skips
    the one file that opens a game where it cannot. }
  if ParamStr(1) = '--sdl-check' then
  begin
    if SdlLoad(path) then Halt(0);
    Writeln(StdErr, path);
    Halt(1);
  end;
  // One file, optionally followed by --watchdog-ms N. Anything else is refused
  // rather than ignored: an argument that is silently dropped reads exactly like
  // one that was obeyed.
  if (ParamCount <> 1) and not ((ParamCount = 3) and (ParamStr(2) = '--watchdog-ms') and
                                (StrToIntDef(ParamStr(3), 0) > 0)) then
  begin
    Writeln(StdErr, 'usage: phosphorguitest <file.bas> [--watchdog-ms N]');
    Halt(2);
  end;
  if ParamCount = 3 then WatchdogMs := StrToInt(ParamStr(3));
  PoisonFreedMemory();   // a use-after-free must fault here, not pass; see above
  path := ParamStr(1);
  if not FileExists(path) then
  begin
    Writeln(StdErr, 'phosphorguitest: file not found: ', path);
    Halt(2);
  end;

  // An exception that escapes into the LCL raises its default handler, which is a
  // MODAL DIALOG -- and a headless suite then waits on it forever. A hang gives no
  // message, no exit code and no file name; a failure gives all three. This is the
  // difference between a suite that reports a bad afternoon and one that eats it.
  Application.OnException := @TGuiTestCrash.Report;
  Application.Initialize;   // bring up the widgetset before any form is built
  {$ifdef darwin} MacActivateOnFirstWindow(); {$endif}

  eng := TPhosphorEngine.Create();
  // A TEST RUNNER IS ALWAYS SANDBOXED, with no flag to turn it off. The suite
  // exists to run code that is being changed, which is exactly the code most
  // likely to name a path it did not mean to; on 2026-09-05 an unbounded run of a
  // defective dir_delete erased thirteen projects outside this checkout. The
  // working directory is the root -- every test writes under bin/ , which is
  // inside it -- so nothing a test names can resolve outside the checkout.
  eng.SandboxRoot := GetCurrentDir;

  // THE HOST SERVICES, so a .bas test can assert them. This runner is the only
  // program in the tree that both has a widgetset and runs test files, which makes
  // it the only place processmessages()/handlemessage() and the clipboard can be
  // checked against a real host rather than against their absent-service answers
  // (tests/suite/17_host_services pins those, headless, under phosphortest).
  Dog := TWatchdog.Create();
  DogTimer := TTimer.Create(nil);
  DogTimer.Interval := WatchdogMs;
  DogTimer.OnTimer := @Dog.Bark;
  DogTimer.Enabled := True;

  GuiSvc := TGuiTestServices.Create();
  gsvc.ProcessMessages := @GuiSvc.Pump;
  gsvc.HandleMessage := @GuiSvc.PumpOne;
  gsvc.ClipboardCopy := @GuiSvc.ClipCopy;
  gsvc.ClipboardPaste := @GuiSvc.ClipPaste;
  eng.HostServices := gsvc;
  GuiOnHandlerFault := @GuiSvc.HandlerFault;   // a handler's fault reaches the ledger

  try
    RegisterTestFuncs(eng.Registry);
    RegisterGuiCoreFuncs(eng.Registry);
    RegisterControlFuncs(eng.Registry);
    RegisterFormFuncs(eng.Registry);
    RegisterButtonFuncs(eng.Registry);
    RegisterLabelFuncs(eng.Registry);
    RegisterEditFuncs(eng.Registry);
    RegisterChoiceFuncs(eng.Registry);
    RegisterContainerFuncs(eng.Registry);
    RegisterRangeFuncs(eng.Registry);
    RegisterMenuFuncs(eng.Registry);
    RegisterTimerFuncs(eng.Registry);
    RegisterImageFuncs(eng.Registry);
    RegisterGridFuncs(eng.Registry);
    RegisterTreeListFuncs(eng.Registry);
    RegisterCanvasFuncs(eng.Registry);
    RegisterBitmapFuncs(eng.Registry);
    RegisterChartFuncs(eng.Registry);
    RegisterDialogFuncs(eng.Registry);
    RegisterMiscFuncs(eng.Registry);
    RegisterGameFuncs(eng.Registry);
    RegisterGameAudioFuncs(eng.Registry);
    RegisterGameGuiFuncs(eng.Registry);
    eng.Registry.Add('gui_test_fire:@$', @f_gui_test_fire);   // test only; see above
    eng.Registry.Add('gui_test_answer:n$', @f_gui_test_answer);      // test only: the modals
    eng.Registry.Add('gui_test_modal:$', @f_gui_test_modal);         // test only: modal forms
    eng.Registry.Add('gui_test_pending:', @f_gui_test_pending);      // test only: deferred frees
    eng.Registry.Add('gui_test_taskbar?:@', @f_gui_test_taskbar);   // test only: asks the window
    eng.Registry.Add('gui_test_answer:n$$', @f_gui_test_answer_kind);
    eng.Registry.Add('gui_test_selection:@', @f_gui_test_selection);
    eng.Registry.Add('gui_test_acknowledge:', @f_gui_test_acknowledge);
    eng.Registry.Add('gui_test_handler_faults:', @f_gui_test_handler_faults);
    eng.Registry.Add('gui_test_asked$:$', @f_gui_test_asked_field);
    eng.Registry.Add('gui_test_asked:', @f_gui_test_asked);
    eng.Registry.Add('gui_test_unanswered:', @f_gui_test_unanswered);
    DialogExecuteHook := @TestExecute;   // no dialog is ever shown in a test
    FormShowModalHook := @TestShowModal;  // ...and no modal form either
    DialogMessageHook := @TestMessage;
    DialogInputHook := @TestInput;
    ResetTestState();
    rc := eng.Run(ReadSource(path));
    if rc <> 0 then
    begin
      Writeln(StdErr, Format('phosphorguitest: %s:%d: %s', [path, eng.ErrorLine, eng.ErrorMessage]));
      ReportFailures();
      WriteSummary();
      ReleaseGuiFixtures();
      Halt(2);
    end;
    ReportFailures();
    WriteSummary();
    ReleaseGuiFixtures();
    if AssertsFailed = 0 then Halt(0) else Halt(1);
  finally
    eng.Free;
  end;
end.
