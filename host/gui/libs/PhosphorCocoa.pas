{ What a macOS host needs that the LCL's Cocoa widgetset does not do.

  Compiled on macOS only: the console host and the GUI test runner name it inside
  an IFDEF DARWIN, and no other unit does. }
unit PhosphorCocoa;

{$mode objfpc}{$H+}
{$codepage UTF8}
{$modeswitch objectivec1}

interface

{ Is there a window server this process may talk to?

  macOS has no DISPLAY to read, and creating the application object without a
  window server ends the process. The session dictionary is the question Apple
  provides for it: NIL when the caller has no graphical session. }
function MacSessionReachable: Boolean;

{ Become an ordinary application (Dock icon, menu bar, keyboard focus) when the
  first window shows, and not before.

  A program started from a terminal is not one to macOS: its windows appear
  behind the others and never take the keyboard. Becoming one at start-up would
  be wrong too -- this host is also a console interpreter, and
  `phosphor run hello.bas` must not bounce an icon in the Dock. }
procedure MacActivateOnFirstWindow;

{ The same, now: for a system dialog, which shows with no form of ours. }
procedure MacActivate;

{ Make a wait for events return.

  A Cocoa timer, and a call posted to the main thread, run INSIDE the wait: it
  goes on waiting afterwards, where Windows and gtk2 return from theirs. So
  whatever a handler decided -- leave the loop, close the dialog, free this later
  -- was not looked at until the next key or mouse move, and with no window there
  is none: app_quit() from a timer hung. An event of our own ends the wait. }
procedure MacWakeLoop;

implementation

uses
  CocoaAll, CGSession, CFBase, CFDictionary, Classes, Forms;

function MacSessionReachable: Boolean;
var
  session: CFDictionaryRef;
begin
  session := CGSessionCopyCurrentDictionary();
  Result := session <> nil;
  if Result then CFRelease(session);
end;

procedure MacWakeLoop;
begin
  NSApplication.sharedApplication.postEvent_atStart(
    NSEvent.otherEventWithType_location_modifierFlags_timestamp_windowNumber_context_subtype_data1_data2(
      NSApplicationDefined, NSMakePoint(0, 0), 0, 0, 0, nil, 0, 0, 0), False);
end;

type
  TActivator = class
    procedure VisibleChanged(Sender: TObject; Form: TCustomForm);
    procedure ActivateNow(Data: PtrInt);
  end;

var
  GActivator: TActivator = nil;
  GActive: Boolean = False;

procedure TActivator.ActivateNow(Data: PtrInt);
begin
  NSApplication.sharedApplication.activateIgnoringOtherApps(True);
end;

{ macOS ignores an activation asked for before the event loop runs, so it is
  asked for again from inside it. }
procedure MacActivate;
begin
  if GActive then Exit;
  GActive := True;
  NSApplication.sharedApplication.setActivationPolicy(NSApplicationActivationPolicyRegular);
  NSApplication.sharedApplication.activateIgnoringOtherApps(True);
  if GActivator <> nil then Application.QueueAsyncCall(@GActivator.ActivateNow, 0);
end;

procedure TActivator.VisibleChanged(Sender: TObject; Form: TCustomForm);
begin
  if Form.Visible then MacActivate();
end;

procedure MacActivateOnFirstWindow;
begin
  if GActivator <> nil then Exit;
  GActivator := TActivator.Create();
  Screen.AddHandlerFormVisibleChanged(@GActivator.VisibleChanged);
end;

finalization
  if GActivator <> nil then
  begin
    if Screen <> nil then Screen.RemoveHandlerFormVisibleChanged(@GActivator.VisibleChanged);
    GActivator.Free;
  end;

end.
