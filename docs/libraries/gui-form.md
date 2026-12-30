# gui-form — the window, the two events that end it, and the modal dialog

`host/gui/libs/PhosphorFormLib.pas` · 18 functions · GUI package (the `phosphor`
host registers it only where a graphical session is reachable — always on Windows,
`DISPLAY` or `WAYLAND_DISPLAY` on Unix. Where there is none, `form@()` is an
ordinary catchable *no function form@* error and every non-GUI library still works)

## What it is for

A form is the window, and in Phosphor it is also the **owning** handle. Every
other control is built onto a parent and its handle does not own anything; the
form's does, so freeing it at the end of the run frees the whole control tree
underneath it exactly once. That is why this library is small: it registers the
window's own properties — caption, width, height, visibility — and leaves
position, fonts, colours, focus and everything else a *control* has to
`control_*`, which a form answers as readily as a button does.

The shape of the calls is the shape of the whole GUI surface. **A constructor
answers a handle, a setter answers the same handle back, a getter reads the
property.** Because a setter answers its own subject, setters nest and read as one
chain. And the naming does the typing: `form_width@` is the setter (it answers a
handle), `form_width` is the getter (it answers a number).

Errors are values here too, and this library never raises one. A fabricated,
freed or wrong-class handle — a button passed where a form was wanted — is
recorded in `gui_error()` and the call still answers something: a setter answers
the handle it was given, unchanged and unapplied; `form_caption$` answers `""`;
`form_width`, `form_height` and `form_visible` answer `0`. A program checks
`gui_error()` when it wants to know, and `gui_clearerror()` before the next thing
it wants to know about. Nothing in this library aborts a program.

The one behaviour a caller would not guess is what happens to **OnClose**.
`form_show` quietly installs a closer on the form so that shutting the window
ends the message loop, the way a main form would — otherwise the X button would
dispose of the window and leave `app_run()` spinning on a program with nothing to
show. The closer *asks*; `app_run()` decides once every handler has returned, and
ends only if no window is left on screen (see
[gui-core](gui-core.md#functions) for exactly what counts). It never terminates
the application. A form has only one OnClose and two things must happen on it, so the closer
does not get replaced when the program binds `form_onclose@`: whichever call comes
first installs the closer, the program's handler runs first when the event fires,
and the closer runs after it. Unbinding with `""` removes the program's
handler and keeps the closer. And `form_close@` plus `form_visible` exist so
that all of this is reachable **headless**: a test asks the form to close exactly
as the X does, then reads `form_visible` to see whether the veto handler stopped
it, with no window manager anywhere in the picture.

## Functions

| function | what it answers |
| --- | --- |
| `form@() → handle` · `form@(caption$) → handle` · `form@(caption$, w, h) → handle` | a new top-level window, and the owning handle for it and everything later parented on it. There is no failing case and no in-between arity: `form@("Notes", 480)` matches no overload and fails as an unknown function (code `4`), it does not default the height |
| `form_caption@(f@, s$) → handle` | set the title bar text; answers `f@` so the call chains. On a bad handle: `gui_error()` becomes `1`, nothing is set, and `f@` still comes back |
| `form_caption$(f@) → str` | the title bar text; `""` when the handle is not a live form — indistinguishable from a form whose caption really is empty, so read `gui_error()` if the difference matters |
| `form_width@(f@, n) → handle` | set the window width in pixels; answers `f@`. Bad handle: recorded, unapplied, handle returned. A width past 32000 — the ceiling every control is held to, see [gui-control](gui-control.md#geometry) — is refused the same way, with `gui_error() = 1`; `form@(caption$, w, h)` keeps its default size for one |
| `form_width(f@) → num` | the window width; `0` on a bad handle |
| `form_height@(f@, n) → handle` | set the window height in pixels; answers `f@`. Bad handle: recorded, unapplied, handle returned. Past 32000: refused, `gui_error() = 1` |
| `form_height(f@) → num` | the window height; `0` on a bad handle |
| `form_show@(f@) → handle` | realize the window: install the closer if it is not there yet, then show it. Answers the form, as `form_close@` does. On a bad handle nothing is shown and `gui_error()` is `1`. Headless, it makes the form visible without a window on screen, which is what `form_visible` then reports |
| `form_close@(f@) → handle` | ask the form to close, along exactly the path the X button takes: `form_onclosequery@` first, then `form_onclose@`, then hide. Answers `f@` whether the close happened or was vetoed — ask `form_visible` which it was. Bad handle: nothing is asked |
| `form_visible(f@) → num` | `1` while the form is still up, `0` once it has closed — and `0`, indistinguishably, for a handle that is not a live form |
| `form_taskbar@(f@, on?) → handle` | whether this window has a button on the taskbar. From then on `app_taskbar?` leaves this window alone. Answers `f@`; a handle that is not a form sets `gui_error()` and changes nothing |
| `form_taskbar?(f@) → bool` | what was asked for this window; `false` for a bad handle |
| `app_taskbar?(on?) → bool` | the same for every window of the program, those already made and those to come, except the ones `form_taskbar@` was asked about. Answers what the setting was |
| `app_taskbar?() → bool` | the setting: `true` until the program says otherwise |
| `form_onclose@(f@, name$) → handle` | bind the BASIC routine named by `name$` to run when the form actually closes; it is called with one argument, `sender@`, the form's own handle. `""` unbinds it *and still leaves the closer installed*, so closing the window can still end `app_run()`. Answers `f@`; a non-form handle sets `gui_error()` and binds nothing |
| `form_showmodal(f@) → num` | show the form **modally**: the program waits inside this call — while the form's own buttons, edits and handlers keep working — until the form is answered, and then answers its result. A button with `button_modalresult@` set answers its value when pressed; `form_modalresult@` answers one from code; closing the form with **[X]** or `form_close@` answers `2`. The values are the LCL's: `1` OK, `2` Cancel, `3` Abort, `4` Retry, `5` Ignore, `6` Yes, `7` No. The form is hidden afterwards and can be shown modally again. It is held alive while it is modal (a `control_free` of it from a handler is refused with `gui_error()` 1). A form already shown, a disabled one, one that is already modal, one parented inside another form, or whose move into one or out of one is still waiting (see `control_parent@` in [gui-control](gui-control.md#functions)) (its buttons would answer the top form; `control_parent@` of a form while it is modal is refused for the same reason), or a handle that is not a form answers `0` with `gui_error()` 1 — never the exception the LCL raises. `END` in a handler while a modal is up ends the program, modal and all. Controls a handler frees inside the session are released between its messages, not when it ends, if they were **made inside the session**; anything older waits until no handler is running at all, because the code that opened the session may still be working on it — not only a handler's sender: a radio button whose check the LCL was carrying out, or a sibling its loop had yet to reach (a dialog that makes and frees controls in a loop is the case that would otherwise pile up, and those are all made inside). Its handle is dead at once either way; answering a modal never ends `app_run`, even when no other window is shown, and a modal dialog does not keep the application alive either: closing the last other window from inside it ends `app_run` once the dialog is answered — unless, by the time every handler has returned, a window is shown again (the handler that opened the dialog may show the main window when it is answered). Called from an event handler it nests, as a dialog does; called before `app_run()` it runs its own loop, so a login window can come first |
| `form_modalresult@(f@, n) → handle` | answer the modal form with `n`: a non-zero value ends its `form_showmodal` with that result. On a form that is not modal it is only stored, so one OK handler can serve a form shown either way. Answers `f@` |
| `form_modalresult(f@) → num` | the result the form was last answered with — `0` until then, and on a bad handle |
| `form_onclosequery@(f@, name$) → handle` | bind a routine that is asked *whether* the form may close; it takes the same single `sender@` argument. **Only an explicit boolean `false` vetoes** — so the routine's name must carry `?` (and the bound string must carry it too, the suffix being part of the name), because a handler that answers anything else, or falls off its end, cannot make a window impossible to close. `""` unbinds it entirely. Answers `f@` |

### On the taskbar

A window has a button on the taskbar, with the icon of the program: Phosphor's under
`phosphor run`, and another for an executable made by `pack`. Not every window wants one.
A palette beside the main window, or a program that lives in the tray, asks for none:

```basic
main@ = form@("Editor", 600, 400)
tools@ = form_taskbar@(form@("Tools", 160, 400), false)
```

For a program with no button at all, say `was? = app_taskbar?(false)` before the first
window. Such a program needs another way back to its window, a `trayicon@` for one.

A form shown by `form_showmodal` over another window belongs to that window, as any
dialog does, and has no button of its own whatever was asked. On Linux the window manager
is told and decides, and it may show an icon of its own for a program that is not
installed in its menu: Ubuntu 26.04 shows a gear, though the window has Phosphor's. On macOS there is nothing to set: the Dock shows programs, not
windows.

### A dialog of your own

```basic
dlg@ = form@("Rename", 300, 130)
name@ = edit@(dlg@)
control_bounds@(name@, 12, 12, 270, 24)
ok@ = button@(dlg@)
button_caption@(ok@, "OK")
control_bounds@(ok@, 120, 60, 75, 28)
button_modalresult@(ok@, 1)            rem pressing OK answers 1
cancel@ = button@(dlg@)
button_caption@(cancel@, "Cancel")
control_bounds@(cancel@, 205, 60, 75, 28)
button_modalresult@(cancel@, 2)

edit_text@(name@, "draft.txt")
if form_showmodal(dlg@) = 1 then println "renamed to " + edit_text$(name@)
```

**In a test**, a modal form is never left waiting: `tests/gui`'s runner installs
`FormShowModalHook` (exported by `PhosphorFormLib`, `nil` by default, which shows
the form for real) and a test queues, with `gui_test_modal(fn$)`, functions that
run **inside** the next modal form with its handle — typing and pressing buttons as
a person would. Each is one round of a person's actions, and `PhosphorFormLib`
runs the session between rounds the way `ShowModal` does: the form is visible and
refuses a second modal, `form_close@` answers 2, and an answer goes through
`onclosequery` and `onclose` — a veto keeps the form open and the **next** queued
function acts on it, as a person tries again. A modal form shown with nothing
queued, a function never used, or a form left open when the queue runs out fails
the file. `tests/gui/31_modal_form.bas` is
the example; block AE of `scripts/test.{ps1,sh}` shows a real one, answered by a
timer from inside its loop.

## A worked example

A window that refuses to close while there is unsaved work. Because the X button
and `form_close@` take the same path, this program's close logic is exercisable by
a headless test that never opens a window.

```basic
rem Save, then close. Closing before saving is refused by the query handler.

dirty? = true

f@ = form@("Notes", 420, 300)
form_height@(form_width@(f@, 480), 320)     rem a setter answers its form, so it nests

b@ = button@(f@)
button_caption@(b@, "Save")
control_bounds@(b@, 20, 20, 120, 32)
button_onclick@(b@, "on_click")

form_onclosequery@(f@, "on_query?")         rem the '?' is part of the name
form_onclose@(f@, "on_close")

form_show@(f@)
println form_caption$(f@) + " is " + str$(form_width(f@)) + "x" + str$(form_height(f@))
println "gui_error = " + str$(gui_error())
app_run()

function on_click(sender@)
  dirty? = false
  form_caption@(f@, "Notes (saved)")
  form_close@(f@)                           rem ask, exactly as the X asks
  return 0
end function

function on_query?(sender@)
  if dirty? = true then println "refusing to close: unsaved work"
  return not dirty?
end function

function on_close(sender@)
  println "closing " + form_caption$(sender@)
  return 0
end function
```

Two things worth noticing:

- **Nothing calls `app_quit()`.** Closing the form ends `app_run()` by itself,
  because `form_show` installed the closer and this was the only window on
  screen — and `on_close` running first is the program seeing the event before
  the closer asks the loop to end.
- **The veto is a `?` function, and its handle argument is live.** `sender@` is the
  form itself, not a copy: `form_caption$(sender@)` in `on_close` reads the caption
  the click handler had just written through `f@`.

## Notes

- `form_show@` used to be the one name here whose answer did not match its own
  suffix: until 2026-09-06 it was registered as `form_show`, promising a number
  while handing back the handle it was given. It carries `@` now, so it reads and
  chains like every other setter on this page — `form_height@(form_show@(f@), 320)`
  is legal — and `form_show(f@)` no longer exists (*no function form_show:@*).
  Assigning it to a number, `n = form_show@(f@)`, is still the ordinary *cannot
  store handle into number variable* every `@` function gives you.
  `scripts/check-suffix.py` is the gate that keeps this from coming back.
- Handles are watched. If a form is freed while a program still holds handles to
  the controls inside it, those handles resolve to `gui_error() = 1` rather than
  dereferencing a dead pointer — the rule this library states as *a bad handle is
  answered, never raised*.
- The rest of the window's surface is elsewhere: geometry, fonts, focus, the
  parent chain and the six input events in `control_*`; `app_run`, `app_quit`,
  `gui_error` and `gui_clearerror` in gui-core; and every widget you would put on
  a form in its own package under `host/gui/libs/`.
