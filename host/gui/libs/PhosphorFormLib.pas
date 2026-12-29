{******************************************************************************
  Phosphor BASIC -- form library (a GUI package under host/gui/libs)

  MIT License. Copyright (c) 2026 Andre Murta.

  The window. A form owns its control tree, so its handle is the OWNING one
  (GuiRegister(..., True)); freeing it at ResetHandles frees every control under
  it. Constructors answer a handle; a setter returns the same handle (so calls
  read left to right and could chain); a getter reads the property. A bad handle
  is recorded in gui_error(), never raised -- the phase-1 contract, and the
  reference's 02_handles behaviour.

    form@()  form@(caption$)  form@(caption$, w, h)
    form_caption@(f@, s$)   form_caption$(f@)
    form_width@(f@, n)      form_width(f@)
    form_height@(f@, n)     form_height(f@)
    form_show@(f@)          -- realizes the window (interactive host)
    form_close@(f@)         form_visible(f@)
    form_onclose@(f@, name$)  form_onclosequery@(f@, "name?")
    form_taskbar@(f@, on?)    form_taskbar?(f@)     -- a button on the taskbar
    app_taskbar?(on?)         app_taskbar?()        -- the same for every window
    form_showmodal(f@)        -- shows it MODALLY: waits, answers its result
    form_modalresult@(f@, n)  form_modalresult(f@)

  THE @ ON form_show@ IS PART OF THE NAME. This block advertised it as form_show
  for a while, from before the suffix rule settled that a built-in's return type is
  read off its own name: form_show@ and form_close@ both answer the form handle, so
  they chain, so both are spelled with @ -- and a reader who copied the unsuffixed
  spelling out of this comment got "unknown function", the one failure mode a header
  comment exists to prevent. The last three lines were missing here entirely.
  Checked against RegisterFormFuncs below, which is the only authority.
******************************************************************************}
unit PhosphorFormLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Controls, Forms,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorVM, PhosphorGuiCore;

procedure RegisterFormFuncs(Reg: TPhosphorRegistry);

type
  { THE MODAL SEAM, for a host that must not wait. ShowModal runs a message loop
    until the form's ModalResult is set -- by a button whose ModalResult is set,
    by form_modalresult@, or by closing it -- and a headless test run that let it
    would wait forever, exactly the reason PhosphorDialogLib's three hooks exist.
    nil (the default) shows the form for real. A hook stands in for the WHOLE
    modal session: it is handed the VM, the form and the form's handle, lets the
    program act inside the form (host/gui/phosphorguitest.lpr calls a BASIC
    function the test queued, which fills fields and clicks buttons), and answers
    the result ShowModal would have. The form's ModalResult is 0 when it is called.

    ROUND BY ROUND (round 5, 2026-10-10). The first hook stood in for the whole
    session and answered the result, so inside it the form was neither visible
    nor modal, onclosequery and onclose never ran, a vetoed OK answered 1, and
    form_close@ took the non-modal path. Now THIS unit runs the session and the
    hook only acts: it is called once per round (ARound counts from 1) and
    answers False when there is nobody left to act. Between rounds the session
    does what TCustomForm.ShowModal does (lcl/include/customform.inc): the form
    is visible and refuses a second modal, form_close@ answers mrCancel, a
    non-zero result goes through CloseModal -- CloseQuery, then DoClose -- and a
    veto sets it back to 0 so the NEXT round acts on a form still open. }
  TFormShowModalHook = function(AVM: TObject; AForm: TCustomForm;
    AHandle: Int64; ARound: Integer): Boolean;

var
  FormShowModalHook: TFormShowModalHook = nil;

implementation

uses
  {$IFDEF WINDOWS}LCLIntf, InterfaceBase,{$ENDIF}   // a window's owner (PutOnTaskBar)
  LCLType, LMessages, StdCtrls;   // the activation guard (TPhosphorForm)

var
  { The forms in a hook-run modal session: what fsModal says for a real one. }
  GHookModal: array of TCustomForm;

function InHookModal(AForm: TObject): Boolean;
var i: Integer;
begin
  for i := 0 to High(GHookModal) do
    if GHookModal[i] = AForm then Exit(True);
  Result := False;
end;

{ Is this form in a modal session, real or run by a hook? }
function InModalSession(AForm: TObject): Boolean;
begin
  Result := (AForm is TCustomForm) and
            ((fsModal in TCustomForm(AForm).FormState) or InHookModal(AForm));
end;

type
  { Asks app_run to end when a window on screen is closed, so closing the last
    window (the X button) ends the loop the way a main form would -- it asks,
    and app_run decides once every handler has returned; nothing terminates the
    application. Hides rather than frees, so the handle registry frees the form
    once, at the end. }
  TFormCloser = class(TComponent)
    { The program's own OnClose handler, when it bound one. The closer calls it
      before terminating, rather than being replaced by it: a form has one OnClose
      and two things must happen on it, and losing the terminator would leave a
      window that cannot close the program it belongs to. }
    UserBridge: TGuiEventBridge;
    procedure DoClose(Sender: TObject; var CloseAction: TCloseAction);
    function Handler: TCloseEvent;
  end;

procedure TFormCloser.DoClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  if UserBridge <> nil then
    UserBridge.FireClose(Sender, CloseAction);   // the program sees it first
  CloseAction := caHide;

  { CLOSING A WINDOW ENDS THE LOOP ONLY WHEN IT WAS THE LAST WINDOW.

    Two things were wrong on one line, and both are documented the other way.

    It called Application.Terminate, which sets a flag the LCL gives no public
    way to clear -- so once ANY window had been closed, every later app_run() in
    that process returned instantly having dispatched nothing. The playbook's
    round 28 records this exact defect as fixed for app_quit, and it was: the fix
    landed in app_quit and this second caller kept doing it. gui-core.md says of
    app_quit "It leaves the application usable -- a later app_run() enters the
    loop normally", and that has to be true of closing a window too.

    And it fired for ANY form, not the last one. gui-core.md scopes termination
    to "closing the LAST window", so a program showing two windows lost its
    message loop when the user closed either of them -- with the other still open
    and, from the user's side, still expected to work.

    So: ask the loop to leave, through a request it reads itself and that
    does not touch Application.Terminated -- and only when nothing else is
    still shown. The form being closed is excluded from the count because
    CloseAction has only just been set and it is still Visible here. }
  { ANSWERING A MODAL IS NOT CLOSING A WINDOW (round 5). CloseModal runs DoClose
    on every answer -- OK as much as [X] -- and with no other form shown this
    ended app_run the moment a tray- or timer-driven program's dialog was
    answered. A modal session ends itself; the loop is not this form's to end. }
  { And it only ASKS (round-6 review): app_run decides when it reads the
    request, after every handler has returned -- see GuiLastWindowClosed.
    WHETHER ANOTHER WINDOW IS SHOWN IS NOT ASKED HERE ANY MORE (round 7): it was
    the read-time question asked a second time, too early -- "close A, then hide
    B" left app_run running with nothing on screen. What is asked is whether
    THIS was a window on screen (GuiWindowLeaving): a form never shown, or one
    already hidden, or one embedded in another, closes no window. }
  if not InModalSession(Sender) then
    GuiWindowLeaving(Sender);
end;

function TFormCloser.Handler: TCloseEvent;
begin
  Result := @DoClose;
end;

{ The closer serving AForm: installed when the form is MADE (f_form), and found
  by form_show and form_onclose@.

  EVERY FORM HAS ONE FROM BIRTH (round 8, 2026-10-11). It used to be installed
  by form_show and form_onclose@ only, so a form made a window any other way --
  control_visible@(f@, 1), control_set@(f@, "Visible", 1), the shown state a
  form gets back after a modal session -- closed (the X button, form_close@)
  without asking app_run, and the loop ran on with nothing on screen. The doors
  that SHOW a form cannot be listed once and kept listed; the one that MAKES a
  form can. A closer on a form that is never shown costs nothing: it hides, as
  a form's close does anyway, and it asks app_run only about a window that WAS
  on screen (GuiWindowLeaving). }
function CloserOf(AForm: TForm): TFormCloser;
var i: Integer;
begin
  for i := 0 to AForm.ComponentCount - 1 do
    if AForm.Components[i] is TFormCloser then
      Exit(TFormCloser(AForm.Components[i]));
  Result := TFormCloser.Create(AForm);   // owned by the form, freed with it
  AForm.OnClose := Result.Handler;
end;

type
  { THE FOCUS A FORM GIVES BACK MUST NOT CHOOSE AN UNCHECKED RADIO (round 10).

    A form that gets the focus -- shown, shown modally, shown again, or
    brought back from another window -- hands it to the control it remembers
    (TCustomForm.WndProc on LM_SETFOCUS, and SetActive on LM_ACTIVATE). On
    win32 a radio button that gets the focus while unchecked CHECKS ITSELF:
    the button sends BN_CLICKED on focus, and the LCL's BM_SETDONTCLICK, meant
    to stop that, only works with the themed common controls. So a dialog
    whose program checked d2 while it was hidden came back with d1 checked
    again -- d1 had the focus when it was hidden -- and the program read back
    a choice nobody made, on Windows only (round 10; Linux kept d2). Measured
    by logging the form's messages: the form gets LM_SETFOCUS, hands it to d1,
    d1's change fires, and only then does LM_ACTIVATE arrive; a form whose
    focus was on a button kept the program's choice.

    So before the form hands its focus on, a remembered focus on an unchecked
    radio moves to the checked radio of its group, or, when none is checked,
    to nothing -- the LCL then picks a TabStop control, and an unchecked radio
    is not one (TRadioButton.DoClickOnChange keeps TabStop = Checked). Both
    messages every activation goes through are guarded here, not each door
    that shows a form; and every form@ is one of these, from birth. }
  TPhosphorForm = class(TForm)
  private
    { form_taskbar@ was asked about this window, so app_taskbar? leaves it alone. }
    TaskBarSaid: Boolean;
    procedure GuardRadioFocus;
  protected
    procedure WndProc(var TheMessage: TLMessage); override;
  end;

procedure TPhosphorForm.GuardRadioFocus;
var
  a, p, pick: TWinControl;
  i: Integer;
begin
  a := ActiveControl;
  if not (a is TRadioButton) or TRadioButton(a).Checked then Exit;
  pick := nil;
  p := a.Parent;
  if p <> nil then
    for i := 0 to p.ControlCount - 1 do
      if (p.Controls[i] is TRadioButton) and TRadioButton(p.Controls[i]).Checked then
      begin
        pick := TRadioButton(p.Controls[i]);
        Break;
      end;
  try
    if (pick <> nil) and not pick.CanFocus then pick := nil;
    ActiveControl := pick;
  except
    on Exception do
      try
        ActiveControl := nil;
      except
        on Exception do ;   // the LCL refused both: the focus goes on as it was
      end;
  end;
end;

procedure TPhosphorForm.WndProc(var TheMessage: TLMessage);
begin
  if (TheMessage.Msg = LM_SETFOCUS) or
     ((TheMessage.Msg = LM_ACTIVATE) and (LoWord(TheMessage.WParam) <> WA_INACTIVE)) then
    GuardRadioFocus;
  inherited WndProc(TheMessage);
end;

{ A BUTTON ON THE TASKBAR, which on Windows a window has only when nobody owns it.
  With no main form the LCL makes its hidden application window the owner of every
  window (stDefault), so a program had no button, and once behind another window it
  could only be found by minimizing that one. stAlways is a window of its own. A form
  shown modally over another is owned by that one whatever is said here, as a dialog
  should be (TCustomForm.GetRealPopupParent); a modal form with no other window up
  has a button. macOS has none of this: the Dock shows programs. }
var
  GTaskBar: Boolean = True;

{$IFDEF WINDOWS}
type
  { The hidden window the LCL gives every other one as its owner. }
  TWidgetSetAccess = class(TWidgetSet);

const
  GWLP_HWNDPARENT = -8;   // winuser.h; the owner, for a top-level window
{$ENDIF}

procedure PutOnTaskBar(AForm: TForm; AOn: Boolean);
{$IFDEF WINDOWS}
var
  style: PtrInt;
{$ENDIF}
begin
  {$IFDEF WINDOWS}
  { The LCL settles the owner when it makes the window, and afterwards changes only
    a style bit -- and only on a window that is showing. Taken away from a window
    nobody owns, that bit removes no button. So the owner is changed here, before
    the LCL hides and shows the window, which is when the taskbar looks again. }
  if AForm.HandleAllocated and (AForm.Parent = nil) and not InModalSession(AForm) then
  begin
    if AOn then
      SetWindowLong(AForm.Handle, GWLP_HWNDPARENT, 0)
    else
      SetWindowLong(AForm.Handle, GWLP_HWNDPARENT,
        PtrInt(TWidgetSetAccess(WidgetSet).GetAppHandle));
    if not AForm.Showing then
    begin
      style := GetWindowLong(AForm.Handle, GWL_EXSTYLE);
      if AOn then style := style or WS_EX_APPWINDOW
      else style := style and not PtrInt(WS_EX_APPWINDOW);
      SetWindowLong(AForm.Handle, GWL_EXSTYLE, style);
    end;
  end;
  {$ENDIF}
  if AOn then
    AForm.ShowInTaskBar := stAlways
  else
    { stNever on Windows shows the LCL's hidden window instead, with a button of its
      own (TApplication.UpdateVisible); stDefault leaves it hidden. }
    AForm.ShowInTaskBar := {$IFDEF WINDOWS}stDefault{$ELSE}stNever{$ENDIF};
end;

function f_form_taskbar_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) then
  begin
    if c is TPhosphorForm then TPhosphorForm(c).TaskBarSaid := True;
    PutOnTaskBar(TForm(c), Args[1].Bl);
  end;
  Result := Args[0];
end;

function f_form_taskbar_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  Result := ValBool(GuiResolve(Args[0].Hnd, TForm, c) and (TForm(c).ShowInTaskBar = stAlways));
end;

function f_app_taskbar_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var i: Integer;
begin
  Err := NoError;
  Result := ValBool(GTaskBar);
  GTaskBar := Args[0].Bl;
  for i := 0 to Screen.CustomFormCount - 1 do
    if (Screen.CustomForms[i] is TPhosphorForm) and
       not TPhosphorForm(Screen.CustomForms[i]).TaskBarSaid then
      PutOnTaskBar(TPhosphorForm(Screen.CustomForms[i]), GTaskBar);
end;

function f_app_taskbar_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError;
  Result := ValBool(GTaskBar);
end;

function f_form(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  frm: TForm;
begin
  Err := NoError;
  frm := TPhosphorForm.CreateNew(nil);
  PutOnTaskBar(frm, GTaskBar);
  if Length(Args) >= 1 then frm.Caption := Args[0].Str;
  // A form is a TControl too, so form@(caption$, w, h) is held to the same
  // ceiling as control_width@ -- see GuiMaxExtent. Refused, the window keeps the
  // default size it was created with and gui_error() says so.
  if Length(Args) >= 3 then
    if GuiExtentOk(ArgI32(Args[1]), ArgI32(Args[2])) then
    begin
      frm.Width := ArgI32(Args[1]);
      frm.Height := ArgI32(Args[2]);
    end;
  CloserOf(frm);   // from birth: every door that shows it then closes it alike
  Result := ValHandle(GuiRegister(frm, True));   // a form owns its tree
end;

function f_form_caption_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) then TForm(c).Caption := Args[1].Str;
  Result := Args[0];
end;

function f_form_caption_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) then Result := ValStr(TForm(c).Caption)
  else Result := ValStr('');
end;

{ A form's size is held to GuiMaxExtent before the LCL sees it, and a resize the
  LCL still refuses -- the layout of the children it sets off can raise on a shown
  window -- is undone and recorded rather than left standing, the rule
  control_width@ follows (PhosphorControlLib.SafeSetBounds). }
procedure SafeFormSize(F: TForm; W, H: Integer);
var oW, oH: Integer;
begin
  oW := F.Width; oH := F.Height;
  try
    F.SetBounds(F.Left, F.Top, W, H);
  except
    on Exception do
    begin
      GGuiError := 1;
      try F.SetBounds(F.Left, F.Top, oW, oH); except on Exception do ; end;
    end;
  end;
end;

function f_form_width_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) and GuiExtentOk(ArgI32(Args[1]), 0) then
    SafeFormSize(TForm(c), ArgI32(Args[1]), TForm(c).Height);
  Result := Args[0];
end;

function f_form_width_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) then Result := ValInt(TForm(c).Width)
  else Result := ValInt(0);
end;

function f_form_height_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) and GuiExtentOk(0, ArgI32(Args[1])) then
    SafeFormSize(TForm(c), TForm(c).Width, ArgI32(Args[1]));
  Result := Args[0];
end;

function f_form_height_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) then Result := ValInt(TForm(c).Height)
  else Result := ValInt(0);
end;

function f_form_show(const Args: array of TValue; out Err: TPhosphorError): TValue;
var c: TComponent;
begin
  Err := NoError;
  if GuiResolve(Args[0].Hnd, TForm, c) and GuiMayShow('form_show@', Err) then
  begin
    // The closer has been there since form@ made the form (CloserOf); finding it
    // again here only keeps a form_onclose@ binding where it is.
    CloserOf(TForm(c));
    TForm(c).Show;
  end;
  Result := Args[0];
end;

// --- the two form-lifetime events ------------------------------------------
function f_form_onclose(AVM: TObject; const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent; br: TGuiEventBridge;
begin
  E := NoError; Result := A[0];
  if not GuiResolve(A[0].Hnd, TForm, c) then Exit;
  if A[1].Str = '' then
    CloserOf(TForm(c)).UserBridge := nil          // unbind, keeping the terminator
  else
  begin
    br := GuiBridgeOf(c, 'onclose');
    br.Bind(TPhosphorVM(AVM), A[1].Str, A[0].Hnd);
    CloserOf(TForm(c)).UserBridge := br;
  end;
end;

function f_form_onclosequery(AVM: TObject; const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent;
begin
  E := NoError; Result := A[0];
  if GuiResolve(A[0].Hnd, TForm, c) then
    TForm(c).OnCloseQuery := GuiCloseQueryHandler(AVM, c, 'onclosequery', A[1].Str, A[0].Hnd);
end;

{ Ask the form to close, the way the X button does -- so a headless test can
  exercise OnCloseQuery and OnClose without a window manager. }
function f_form_close(const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent;
begin
  E := NoError; Result := A[0];
  if not GuiResolve(A[0].Hnd, TForm, c) then Exit;
  { A form in a hook-run modal session closes the way a modal one does:
    TCustomForm.Close sets mrCancel when fsModal is set, and nothing else. }
  if InHookModal(c) then
  begin
    TForm(c).ModalResult := mrCancel;
    Exit;
  end;
  // THE FORM BELONGS TO THE LCL FOR THE LENGTH OF Close. Close runs OnCloseQuery
  // and OnClose, then goes on writing CloseAction and hiding the window; any BASIC
  // routine reached from inside that -- the close handlers themselves, or an
  // onchange a hide happens to fire -- must not be able to destroy the object the
  // unwinding code is still standing on. The two close bridges mark the sender
  // themselves; marking it here as well covers every other callback the close
  // sequence can reach. GuiInUse only makes control_free ANSWER gui_error 1
  // instead of freeing, so the window still dies at ResetHandles as it always has.
  GuiEnterCallback(c);
  try
    TForm(c).Close;
  finally
    GuiLeaveCallback(c);
  end;
end;

{ SHOW IT MODALLY: the program waits here, inside this call, until the form is
  answered -- and the event handlers of the form's own controls run meanwhile, so
  a dialog built from a form behaves as one does anywhere else. Answers the
  ModalResult (the LCL's mr* values: 1 OK, 2 Cancel, 6 Yes, 7 No, ...); closing it
  with [X] or form_close@ answers 2, which is what TCustomForm.Close sets on a
  modal form. A form the LCL cannot make modal -- one already shown, disabled, or
  already modal -- is refused as every GUI refusal is: 0 and gui_error 1, never
  the EInvalidOperation ShowModal raises. The form stays alive while it is modal:
  marked in use, so a handler's control_free of it is refused, like a closing
  form's. It is not shown afterwards, and it can be shown modally again. }
type
  TFormAccess = class(TForm);   // DoClose is protected; derived from TForm, the type it casts

  { Between the messages of a real modal session: free what was born inside
    it (GuiFlushFreesSince's reasoning). }
  TModalIdle = class
    Mark: Int64;
    Depth: Integer;
    procedure Idle(Sender: TObject; var Done: Boolean);
  end;

procedure TModalIdle.Idle(Sender: TObject; var Done: Boolean);
begin
  GuiFlushFreesSince(Mark, Depth);
end;

{ What TCustomForm.CloseModal does with a non-zero ModalResult: ask CloseQuery,
  then DoClose; a veto -- or an OnClose that answers caNone -- puts the result
  back to 0 and the session goes on. }
procedure EmulateCloseModal(F: TForm);
var ca: TCloseAction;
begin
  ca := caNone;
  if F.CloseQuery then
  begin
    ca := caHide;
    TFormAccess(F).DoClose(ca);
  end;
  if ca = caNone then F.ModalResult := mrNone;
end;

procedure AddHookModal(F: TCustomForm);
begin
  SetLength(GHookModal, Length(GHookModal) + 1);
  GHookModal[High(GHookModal)] := F;
end;

procedure RemoveHookModal(F: TCustomForm);
var i, j: Integer;
begin
  for i := High(GHookModal) downto 0 do
    if GHookModal[i] = F then
    begin
      for j := i to High(GHookModal) - 1 do GHookModal[j] := GHookModal[j + 1];
      SetLength(GHookModal, Length(GHookModal) - 1);
      Exit;
    end;
end;

function f_form_showmodal(AVM: TObject; const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TComponent; f: TForm; r, round, depth: Integer;
  mark: Int64;
  idle: TModalIdle;
begin
  E := NoError; Result := ValInt(0);
  if not GuiResolve(A[0].Hnd, TForm, c) then Exit;
  if not GuiMayShow('form_showmodal', E) then Exit;
  f := TForm(c);
  { A form parented inside another is refused too (round 5): its buttons answer
    the TOP form (TCustomButton.Click uses GetParentForm), so its session could
    never end by its own buttons, and GTK complains it is not a window. }
  { The parent asked is the one counted (GuiEffectiveParent): a move a handler
    asked for has not landed yet, and is refused for a modal form when it does
    -- so the form is judged as already where it was asked to go (round 8).
    And a form still held by a host whose move OUT waits (round 9: a form
    whose host was freed under a walk) is not a window yet either: refused
    the same way until the move has landed. }
  if f.Visible or (not f.Enabled) or (fsModal in f.FormState) or
     (GuiEffectiveParent(f) <> nil) or (f.Parent <> nil) or InHookModal(f) then
  begin
    GGuiError := 1;
    Exit;
  end;
  r := 0;
  mark := GuiBirthMark();   // what is born after this may be freed inside
  depth := GuiDispatchDepth();
  GuiEnterCallback(c);
  try
    try
      if Assigned(FormShowModalHook) then
      begin
        f.ModalResult := mrNone;
        AddHookModal(f);
        try
          { fsModal, as ShowModal sets it (round 6): LCL code reads it -- a Close
            BitBtn answers mrClose on a modal form and calls Close on any other --
            so without it the hook took the non-modal path the real one never does. }
          Include(TFormAccess(f).FFormState, fsModal);
          f.Visible := True;
          round := 0;
          while f.ModalResult = mrNone do
          begin
            Inc(round);
            if not FormShowModalHook(AVM, f, A[0].Hnd, round) then
            begin
              f.ModalResult := mrCancel;   // nobody left to act: as if closed
              Break;
            end;
            GuiFlushFreesSince(mark, depth);
            if TPhosphorVM(AVM).Halted then
            begin
              if f.ModalResult = mrNone then f.ModalResult := mrCancel;
              Break;
            end;
            if f.ModalResult <> mrNone then EmulateCloseModal(f);
          end;
          r := f.ModalResult;
        finally
          Exclude(TFormAccess(f).FFormState, fsModal);
          RemoveHookModal(f);
          f.Visible := False;
        end;
      end
      else
      begin
        idle := TModalIdle.Create;
        idle.Mark := mark;
        idle.Depth := depth;
        Application.AddOnIdleHandler(@idle.Idle, False);
        try
          r := f.ShowModal;
        finally
          Application.RemoveOnIdleHandler(@idle.Idle);
          idle.Free;
        end;
      end;
    except
      on Ex: Exception do
      begin
        GGuiError := 1;
        r := 0;
      end;
    end;
  finally
    GuiLeaveCallback(c);
  end;
  Result := ValInt(r);
end;

{ Answer a modal form: setting a non-zero result ends its modal session with that
  value. On a form that is not modal it is only stored, which is what lets the
  same OK handler serve a form shown either way. }
function f_form_modalresult_set(const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent;
begin
  E := NoError; Result := A[0];
  if GuiResolve(A[0].Hnd, TForm, c) then TForm(c).ModalResult := ArgI32(A[1]);
end;
function f_form_modalresult_get(const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent;
begin
  E := NoError; Result := ValInt(0);
  if GuiResolve(A[0].Hnd, TForm, c) then Result := ValInt(TForm(c).ModalResult);
end;

{ True while the form is still visible: what a program reads after asking it to
  close, to see whether an OnCloseQuery handler vetoed. }
function f_form_visible(const A: array of TValue; out E: TPhosphorError): TValue;
var c: TComponent;
begin
  E := NoError; Result := ValInt(0);
  if GuiResolve(A[0].Hnd, TForm, c) then Result := ValInt(Ord(TForm(c).Visible));
end;

procedure RegisterFormFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('form@:',   @f_form);
  Reg.Add('form@:$',  @f_form);
  Reg.Add('form@:$nn', @f_form);   // int w,h widen to n
  Reg.Add('form_caption@:@$', @f_form_caption_set);
  Reg.Add('form_caption$:@',  @f_form_caption_get);
  Reg.Add('form_width@:@n',   @f_form_width_set);
  Reg.Add('form_width:@',     @f_form_width_get);
  Reg.Add('form_height@:@n',  @f_form_height_set);
  Reg.Add('form_height:@',    @f_form_height_get);
  Reg.Add('form_show@:@',      @f_form_show);
  Reg.Add('form_close@:@',    @f_form_close);
  Reg.Add('form_visible:@',   @f_form_visible);
  Reg.Add('form_taskbar@:@?', @f_form_taskbar_set);
  Reg.Add('form_taskbar?:@',  @f_form_taskbar_get);
  Reg.Add('app_taskbar?:?',   @f_app_taskbar_set);
  Reg.Add('app_taskbar?:',    @f_app_taskbar_get);
  Reg.AddHost('form_onclose@:@$',      @f_form_onclose);
  Reg.AddHost('form_onclosequery@:@$', @f_form_onclosequery);
  Reg.AddHost('form_showmodal:@', @f_form_showmodal);
  Reg.Add('form_modalresult@:@n', @f_form_modalresult_set);
  Reg.Add('form_modalresult:@',   @f_form_modalresult_get);
end;

end.
