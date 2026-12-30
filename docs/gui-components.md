# Phosphor BASIC — GUI component study

Which components of the Free Pascal **LCL** make up Phosphor's GUI library, how they
are grouped into isolated packages, and in what order they were built. This began as
a study written when increment 3 (form + button + one event) was all that stood; it
is now also the record of what was built from it.

> **STATUS 2026-09-05 — the plan is built.** All **17** proposed packages exist
> under `host/gui/libs/`, registering **426 distinct names**, covered by **18**
> byte-exact test files that run headless on Windows and Linux (`scripts/test-gui`).
> The **Verdict** column below is measured against the registry, not intended.
>
> **This paragraph is where the page counts, and the count is a measured one.** The
> closing section used to answer 412 names and 15 files where this block answered
> 426 and 16, and the package layout added a non-existent eighteenth unit on top —
> three readings, no way for a reader to tell which was current, and all three
> written as fact. Re-measured 2026-09-06: `host/gui/libs/*.pas` holds **17** units
> and nothing else, registering **426** distinct `Reg.Add`/`Reg.AddHost` names;
> `tests/gui/manifest.txt` lists **18** files, each byte-compared to its own
> `.expected`. The unit count is repeated once below, over the table that IS the
> list of 17; the other two are not repeated anywhere.
>
> An audit against the code on 2026-09-05 found sixteen in-scope items this page
> named and nobody had built — the largest being seven of the eight event
> signatures. **All of them have since been built**, in the same day: the full event
> model, `inputbox$`, `fontdialog@`, `openpicture$`/`savepicture$`, `idletimer@`,
> `radiogroup@`, `checkgroup@`, `popupmenu@`, `tabcontrol@`, `imagelist@`,
> `trayicon@`, `paintbox@` with the arc/pie/polygon/polyline primitives, and the
> backbone helpers `control_parent@`, `control_anchors$`/`control_anchors@`,
> `control_tabstop`, `control_taborder`, plus the `BorderSpacing`/`Constraints` this
> page claimed were exposed and were not. What remains deliberately unbuilt is listed
> under **Recommended build order**, with the reason.

Two inputs are crossed:

- **The LCL palette** — the authoritative set of components Lazarus ships
  (`lcl/registerlcl.pas` and each unit's `Register`). This is what Phosphor can
  actually expose, because the GUI is LCL-native.
- **The Plan9Basic GUI vocabulary** — the reference's `tests/gui/` oracle and its
  `Libs/GUI` packages, which prove *what a BASIC program actually reached for*.

## The "not a port" line, drawn once

Plan9Basic's GUI is **FireMonkey (FMX)** — a retained **scene graph**. The LCL is a
thin wrapper over **native widgets** (Win32/GTK/Qt). That difference decides the
whole surface:

- The reference's **interactive-widget** vocabulary — form, button, label, edit,
  memo, checkbox, radio, combobox, listbox, trackbar, progressbar, panel, layout,
  scrollbox, stringgrid, image, timer, focus, events — maps **directly** onto LCL
  and is the core of Phosphor's GUI.
- The reference's **scene-graph** vocabulary — vector **shapes** as live controls
  (`rectangle#`/`circle#`/`arc#`/`pie#`/`callout#`), the retained **path**
  builder, the ~64 bitmap **effects**, the **animation** objects
  (`floatani#`/`colorani#`/…), per-control **opacity/rotation**, and the **media
  player** — has **no LCL equivalent**. LCL is not a scene graph; it does not
  composite, filter, or tween native widgets. Reproducing that would mean
  shipping a second rendering engine, which is a non-goal.
- LCL, being desktop-native, **offers what the reference lacked**: tree and list
  views, tabbed notebooks, real menus and toolbars, a status bar, native file /
  color / font dialogs, spin and mask edits, a calendar, splitters. These are
  Phosphor's additions.

So Phosphor's GUI = (reference interactive vocabulary ∩ LCL) ∪ (LCL desktop
richness) − (FMX scene features). Where a scene feature has a *native* answer we
take that instead: **`TShape`** for a basic filled shape, and **`TCanvas` on a
`TPaintBox`/`TImage`** (immediate-mode `MoveTo`/`LineTo`/`Rectangle`/`Ellipse`/
`Polygon`/`TextOut`/`Arc`/`Pie`) for custom drawing. Timer-driven property changes
are the native answer to simple animation, deferred until the widget set is broad.

## The uniform surface (adopt the reference's shape)

The reference generates its entire API from one pattern, and it is a good one —
consistent, learnable, and mostly mechanical to implement. Phosphor adopts it,
mapped to its own conventions (`@` handle suffix, base-1, strict boolean):

| Form | Meaning |
|---|---|
| `x@(parent@)` | constructor → a handle; parent first for a control, none for form/timer/dialog. **Position is always a second call** — `control_bounds@(h@, x, y, w, h)` or `control_move@`/`control_size@`; the original plan's `[, left, top, w, h]` tail is on no constructor, and nothing takes a left/top at all. Seven constructors do carry extra arities, listed below. |
| `x_prop(h@)` / `x_prop$(h@)` | numeric / string getter |
| `x_prop@(h@, value)` | setter; returns the handle so calls read left to right |
| `x_onevent@(h@, "func")` | bind an event to a BASIC function by name; `""` unbinds. **There is no read-back getter** — the planned `x_onevent$(h@)` was never built, and none of the **28** registered binders has a `$` counterpart. |
| `x_verb@(h@[, …])` | imperative action (show, focus, bringtofront, start…) |
| `x_free(h@)` | destroy; 1 the first time, 0 (and an error) on a double free. There is exactly ONE of these — the generic `control_free(h@)` — rather than one per family, because freeing is the same act for every handle the registry holds, so the backbone owns it |

The setter-`@` vs getter-no-`@` distinction is load-bearing, exactly as in the
reference: `form_width@(f@, 800)` sets, `form_width(f@)` reads.

**The constructors with extra arities.** Seven of them, and the page named only
the first for a long time. Read off the registrations, they are:

| constructor | arities |
|---|---|
| `form@` | `form@()`, `form@(caption$)`, `form@(caption$, w, h)` |
| `label@` | `label@(parent@)`, `label@(parent@, caption$)` |
| `statictext@` | `statictext@(parent@)`, `statictext@(parent@, caption$)` |
| `radiogroup@` | `radiogroup@(parent@)`, `radiogroup@(parent@, caption$)` |
| `checkgroup@` | `checkgroup@(parent@)`, `checkgroup@(parent@, caption$)` |
| `menuitem@` | `menuitem@(parent@)`, `menuitem@(parent@, caption$)` |
| `imagelist@` | `imagelist@()`, **`imagelist@(w, h)`** |

Six of the seven follow one shape: the extra argument is a **caption**, saving the
`x_caption@` call that would otherwise follow every construction. `imagelist@` is
the odd one, and the one real exception to "size is a second call": its extra arity
is `(w, h)`, the pixel size of the images the list will hold. It has to be, because
an image list is **not a control** — `control_size@` and even the generic property
bridge resolve a `TControl`, and `TImageList` is not one, so `control_set@(il@,
"Width", 48)` records `gui_error` 1 and writes nothing. The `imagelist_*` family
has no width or height helper of its own either, so the size arrives at
construction or not at all. `form@(caption$, w, h)` sizes a window at construction
too, as a convenience — a form has no parent to be positioned inside, so a size is
the only geometry a constructor is ever given.

### Shared control "chrome" — `PhosphorControlLib` (the backbone)

Every visual LCL control descends from `TControl` / `TWinControl` and shares a
large published-property set. Rather than repeat it per control, one package
exposes it generically for **any** control handle:

- **Geometry / state:** `control_left/top/width/height`, `control_align`,
  `control_anchors$`/`control_anchors@`, `control_visible`, `control_enabled`,
  `control_color`, `control_hint$`, `control_cursor`, `control_tag`,
  `control_tabstop`, `control_taborder`, `control_spacing`, the four constraints
  (`control_minwidth`, `control_maxwidth`, `control_minheight`,
  `control_maxheight`), and font (`control_fontname$`,
  `control_fontsize`, `control_fontcolor`, `control_bold/italic/underline`).
- **Verbs:** `control_move@(x,y)`, `control_size@(w,h)`,
  `control_bounds@(x,y,w,h)`, `control_bringtofront@`, `control_sendtoback@`,
  `control_setfocus@`, `control_focused`, `control_invalidate@`,
  `control_parent@(child@, newparent@)`, `control_free`. `control_parent@` has to be
  a named helper: `TControl.Parent` is public rather than published, so RTTI — and
  therefore the bridge — cannot see it.
- **Events:** the key and mouse binders listed under *The event model* below, plus
  the synthesisers (`control_keydown@`, `control_mousedown@`, …) that make them
  reachable without a window manager.
- **The generic property bridge.** LCL controls carry full published-property
  RTTI, so `control_set@(h@, "PropName", value)` and `control_get(h@, "PropName")`
  / `control_get$(...)` reach **every** published property by name through
  `TypInfo` (`SetOrdProp`/`GetOrdProp`, `SetStrProp`, `SetFloatProp`, and the
  `GetPropInfo` kind check). This is the multiplier: the named helpers above cover
  the hot path and read well, while the bridge covers the long tail with no
  hand-written code. It is Phosphor's answer to `08_property_roundtrip`.

Per-family packages then add only what is specific to a control (a button's
`Default`, an edit's selection, a grid's cells).

### The event model

Binding is by name, as in the reference: `button_onclick@(b@, "on_click")`; `""`
unbinds. The handler is an ordinary function taking the sender handle first, and,
for richer events, the event's data:

```
function on_click(sender@)          ' TNotifyEvent
function on_key(sender@, key%, mods$)   ' TKeyEvent: key code + "S C A" modifier string
function on_mouse(sender@, button%, x%, y%, mods$)  ' TMouseEvent: button 0/1/2
```

A handler may have more parameters than its event gives when they have
[default values](language-reference.md#default-values), so that the program can call it with
more: `sub on_click(sender@, many = 1)`. One with fewer than the event gives is not found, and
`gui_error()` is `2`.

**All eight are built.** Each of the LCL signatures — `TNotifyEvent`, `TKeyEvent`,
`TKeyPressEvent`, `TMouseEvent`, `TMouseMoveEvent`, `TMouseWheelEvent`,
`TCloseEvent`, `TCloseQueryEvent` — has a `TGuiEventBridge` variant packing its
arguments into a `CallUserFunc(name, [...])` call. Modifier keys encode as a short
string (`"S C A"` = shift/ctrl/alt, joined by spaces) and mouse button as 0/1/2.

Key and mouse events bind on **any control** rather than being repeated per widget:

| binder | handler shape |
|---|---|
| `control_onkeydown@` / `control_onkeyup@` | `on_key(sender@, key%, mods$)` |
| `control_onkeypress@` | `on_press(sender@, ch$)` |
| `control_onmousedown@` / `control_onmouseup@` | `on_mouse(sender@, button%, x%, y%, mods$)` |
| `control_onmousemove@` | `on_move(sender@, x%, y%, mods$)` |
| `control_onmousewheel@` | `on_wheel(sender@, delta%, x%, y%, mods$)` |
| `form_onclose@` / `form_onclosequery@` | `on_close(sender@)` |

**Two of them read the handler's answer back**, because their LCL signature has a
`var` parameter whose whole purpose is to let the handler decide: returning the
boolean `false` from an `OnCloseQuery` handler vetoes the close, and returning `true`
from a wheel handler consumes the event. **Only an explicit boolean counts** — a
handler that answers a number, or falls off its end, leaves the default alone,
because the other choice makes a forgotten `return` into a window that cannot be
closed. For the same reason `TKeyEvent`'s `var Key` and `TCloseEvent`'s
`var CloseAction` are deliberately *not* wired to the return value.

`form_onclose@` **chains** rather than replaces: the form's own closer is what makes
the window's X button end the program, so a program's handler runs first and the
terminator still runs after.

Events can also be **synthesised** — `control_keydown@`, `control_mousedown@`,
`control_mousewheel`, … — the way `button_click@` already synthesised a click. That
is what makes the whole surface reachable from a headless suite, and it is what a
macro or an accessibility path needs anyway.

A handler that answers a bool is named with `?`, and **the name it is bound by
carries the `?` too**, because the suffix is part of the name:
`form_onclosequery@(f@, "on_query?")`.

Caveat carried from the reference and confirmed for LCL: **a programmatic change
does not raise its event** (setting `Value` does not fire `OnChange` the way a user
drag does), and timers/animations fire only under a running message loop. Headless
tests therefore assert *wiring* (bind + read-back, and `button_click@` to fire
`OnClick` synchronously), not spontaneous firing — which is exactly what
`tests/gui/01_events` already does.

### Freeing from inside an event

A handler may free its own control, the form that owns it, or any other control,
and `control_free` answers `1` at once: the handle is dead, every handle into what
dies with it is dead, and none of it raises another event. What waits is the
**memory**. The LCL is usually not finished when the handler returns —
`TButtonControl.Click` runs the change event and then `inherited Click` on the same
object, a check box goes on reading its own state, a list box calls `Changed` on
itself, a radio group's change arrives from inside one of its own buttons — so the
object is held until no handler is running and freed at the next GUI call made from
top-level code, when the message loop has finished the message, or at the end of
the run. Until 2026-10-09 it was freed at once, and `checkbox_checked@`,
`radio_checked@`, `togglebox_checked@`, `edit_text@`, `spinedit_value@`,
`radiogroup_itemindex@` and a list's click (among others) went on into freed memory
— silently on the release heap, an access violation on one that poisons freed
blocks. A bitmap is freed at once: nothing the framework dispatches stands on one.
The single exception is the form being closed, from its own `form_onclose@` /
`form_onclosequery@`: that free is refused with `gui_error() = 1`.
`tests/gui/27_free_in_handler.bas` crosses every event kind with each victim.
Finding what dies costs what dies -- the controls, menu items, nodes and items
the free destroys -- and not the number of handles the program holds; until
2026-10-12 it asked every live handle, and `tests/gui/35_free_cost.bas` pins
the difference.

### Error and handle model

- **Shared `gui_error()` / `gui_clearerror()`** (increment 3's choice), not the
  reference's per-library slot. With one uniform handle registry and one
  `GuiResolve`, almost every error is "this handle is not a live control of the
  expected class", which one slot conveys; per-lib slots would be boilerplate for
  ~15 packages. *(Revisitable: if a control ever needs a domain error distinct
  from bad-handle — an image's file-not-found, code 6/7 in the reference — that
  library adds its own code to the shared slot rather than a parallel slot.)*
- **No exceptions cross into BASIC.** A fabricated, freed, or wrong-class handle is
  recorded and answered with a benign value (`""`, `0`), never raised — the
  phase-1 contract and the reference's `02_handles` behaviour, already honoured.
  **And a value the widgetset cannot hold is refused before the LCL sees it**, on a
  shown form as on a hidden one: a position outside `-32768..32767` and a size past
  32000 are `gui_error` 1 (a shown window raised for both, after storing them, and
  a spin edit wider than ~32780 px ended the process from inside its window
  procedure); every control a handle is made for carries a `ConstrainedResize`
  hook that holds whatever the LCL sizes for itself — an autosized caption, an
  alignment — to the same 32000; and a write the layout still refuses is undone.
  Synthesised events on a form that was never shown treat the focus a grid or a
  tree view asks for as the same no-op `control_setfocus@` is. Round 4 of
  2026-10-09 found every one of those raising; `tests/gui/28_setter_ranges.bas` and
  `tests/gui/29_shown_form.bas` pin them.
- **Lifetime.** Controls live in the engine handle registry wrapped in
  `TGuiHandle`; only a form owns its tree, so `ResetHandles` frees each tree once
  (increment 3). LCL's `TComponent.FreeNotification` **is wired**: `TGuiHandle` is a
  `TComponent` that asks each control it wraps to say when it dies, and drops the
  reference on `opRemove`, so a child handle whose parent form was freed resolves to
  `gui_error` 1 like any other stale handle. Before that it held a dangling pointer
  which the resolver dereferenced to ask its class — an **access violation reachable
  from ordinary BASIC**, and a breach of this page's own rule that a freed handle is
  answered rather than raised.

  A handle wrapping a **non-component** cannot be watched itself, because
  `FreeNotification` is a `TComponent` service. A `bitmap@` is owned by its handle
  and dies only through it. A `treenode@` or a `listitem@` is owned by its tree or
  list view, which *is* a component — so the handle watches that control instead,
  and freeing the tree, the list or the form above them answers `gui_error` 1 for
  every node or item handle into them. Freeing a node with `control_free(node@)`
  drops the handles of its whole subtree first. Until 2026-10-05 this paragraph
  said "do not free a tree while holding handles to its nodes", and doing so was a
  **double free** on the next `control_free(node@)` — heap corruption that passed
  quietly on Windows. `tests/gui/22_node_lifetime.bas` pins every one of those deaths.
- **Alignment is LCL-native and smaller.** `TAlign` has 7 values
  (`alNone/alTop/alBottom/alLeft/alRight/alClient/alCustom`), not FMX's 20. Phosphor
  exposes those plus **anchors** (`akLeft/akTop/akRight/akBottom`) through
  `control_align@` and `control_anchors@/$`. `BorderSpacing` and `Constraints` are
  class-typed sub-objects, which the property bridge refuses (it reaches ordinals,
  floats, strings, enums and sets, and records `gui_error` 3 for anything else), so
  they have named helpers instead: `control_spacing@/`, `control_minwidth@/`,
  `control_maxwidth@/`, `control_minheight@/`, `control_maxheight@/`.

## The complete LCL palette — inventory and scope

Grouped by Lazarus palette page. **Tier** = suggested build order (1 = core,
first). "Defer" = real but later; "Out" = out of scope with reason.

### Standard
| Component | Phosphor name | Verdict |
|---|---|---|
| TForm | `form@` | **Built** |
| TButton | `button@` | **Built** (also `bitbtn@`, `speedbutton@`) |
| TLabel | `label@` | **Built** |
| TEdit | `edit@` | **Built** |
| TMemo | `memo@` | **Built** |
| TCheckBox | `checkbox@` | **Built** |
| TRadioButton | `radiobutton@` | **Built** — note the helpers are `radio_*` (`radio_checked@`), not `radiobutton_*` |
| TToggleBox | `togglebox@` | **Built** |
| TComboBox | `combobox@` | **Built** — helpers are `combo_*` |
| TListBox | `listbox@` | **Built** — helpers are `list_*` |
| TGroupBox | `groupbox@` | **Built** |
| TPanel | `panel@` | **Built** |
| TRadioGroup / TCheckGroup | `radiogroup@` / `checkgroup@` | **Built** — helpers use the full prefix (`radiogroup_itemindex@`, `checkgroup_checked@`), not an abbreviation |
| TScrollBar | `scrollbar@` | **Built** |
| TFrame | — | Out (design-time composite; no BASIC analogue) |
| TMainMenu / TPopupMenu | `mainmenu@` / `popupmenu@` / `menuitem@` | **Built**. `popupmenu@(ctl@)` creates AND attaches, since `PopupMenu` is object-typed and no bridge reaches it; `popupmenu_attach@` shares one menu with a second control |
| TActionList | — | Defer (an action/command layer; later) |

### Additional
| Component | Phosphor name | Verdict |
|---|---|---|
| TImage | `image@` | **Built** (with `bitmap@`) |
| TStaticText | `statictext@` | **Built** |
| TShape | `shape@` | **Built** (rect/ellipse/circle/roundrect/triangle/star) |
| TBevel | `bevel@` | **Built** |
| TPaintBox | `paintbox@` + `canvas_*` | **Built**. The canvas target is now anything with a canvas — a `bitmap@` or a `paintbox@` — so the same drawing calls serve both; `paintbox_onpaint@` draws when the widget is asked to paint |
| TSplitter | `splitter@` | **Built** |
| TScrollBox | `scrollbox@` | **Built** |
| TFlowPanel | `flowpanel@` | Defer |
| TCheckListBox | `checklistbox@` | **Built** — helpers are `checklist_*` |
| TStringGrid / TDrawGrid | `stringgrid@` / `drawgrid@` | **Built**. `OnDrawCell` is a drawing PROTOCOL rather than another event — the handler gets a cell, a rectangle and a state, and paints into the grid's own canvas — which is why it waited for the canvas target to widen to any control that paints itself. `drawgrid_drawcell@` draws one cell on demand, as `button_click@` fires one click |
| TValueListEditor | `valuelist@` | Defer |
| TColorBox / TColorListBox | `colorbox@` | Defer |
| TMaskEdit | `maskedit@` | **Built** |
| TLabeledEdit | `labelededit@` | Defer |
| TPairSplitter | `pairsplitter@` | Defer |
| TControlBar / TTrayIcon | — / `trayicon@` | Defer / **Built** — configured headless (`trayicon_hint@`, `trayicon_show@`); clicking it needs a running message loop, like every other user gesture |

### Common Controls
| Component | Phosphor name | Verdict |
|---|---|---|
| TTrackBar | `trackbar@` | **Built** |
| TProgressBar | `progressbar@` | **Built** |
| TPageControl / TTabSheet | `pagecontrol@` / `tabsheet@` | **Built** |
| TTabControl | `tabcontrol@` | **Built** (in `PhosphorContainerLib`, which the layout table had never assigned it to) |
| TTreeView | `treeview@` / `treenode@` | **Built** |
| TListView | `listview@` / `listitem@` | **Built** |
| TStatusBar | `statusbar@` | **Built** |
| TToolBar / TToolButton | `toolbar@` | **Built** (this row said Defer while the package table assigned it to `PhosphorMenuLib`; it was built) |
| TUpDown | `updown@` | **Built** (same contradiction as TToolBar; it was built) |
| THeaderControl | — | Defer |
| TCoolBar | — | Out (niche) |
| TImageList | `imagelist@` | **Built**. Not a control: `imagelist_attach@` points a `toolbar@`, `treeview@` or `listview@` at it, because `Images` is object-typed |

### Dialogs (high value, low cost — no form lifecycle to manage)
| Component | Phosphor name | Verdict |
|---|---|---|
| ShowMessage / MessageDlg | `msgbox` / `msgbox_confirm` | **Built** — the yes/no form is spelled **confirm**, not yesno as this plan first proposed |
| InputQuery / InputBox | `inputbox$` | **Built** — `inputbox$(prompt$)`, `(prompt$, default$)`, `(title$, prompt$, default$)`. Modal, so interactive-host only. It cannot distinguish cancel from an empty answer; LCL returns the default on cancel |
| TOpenDialog / TSaveDialog | `openfile$` / `savefile$` | **Built** (also the retained `opendialog@` / `savedialog@` with `dialog_filter@`, `dialog_title@`, `dialog_execute`) |
| TSelectDirectoryDialog | `selectdir$` | **Built** (also `selectdirdialog@`) |
| TColorDialog | `colordialog@` | **Built** — as a retained handle, not the one-shot `colordialog` this row promised: `colordialog@()`, `dialog_execute()`, `colordialog_color()` |
| TFontDialog | `fontdialog@` | **Built** — `fontdialog_fontname@/$`, `fontdialog_fontsize@/`, `fontdialog_fontcolor@/`, executed through the shared `dialog_execute` |
| TOpenPictureDialog / TSavePictureDialog | `openpicture$` / `savepicture$` | **Built**, with the preview pane `openfile$` does not have |
| TFindDialog / TReplaceDialog | — | Defer |
| TCalendarDialog / TCalculatorDialog | `calendardialog` / `calcdialog` | Defer |

### Misc
| Component | Phosphor name | Verdict |
|---|---|---|
| TSpinEdit / TFloatSpinEdit | `spinedit@` / `floatspinedit@` | **Built** |
| TCalendar | `calendar@` | **Built** |
| TColorButton | `colorbutton@` | **Built** (this row said Defer; it was built) |
| TComboBoxEx / TCheckComboBox | — | Defer |
| TEditButton family (TFileNameEdit, TDirectoryEdit, TDateEdit, TTimeEdit, TCalcEdit) | `filenameedit@` etc. | Defer |
| TFileListBox / TFilterComboBox | — | Defer |
| TShellTreeView / TShellListView | — | Defer |
| TArrow / TButtonPanel | — | Out (niche) |
| Ini/JSON/XML PropStorage | — | Out (engine already has config/json libs) |

### System / Data Controls
| Component | Verdict |
|---|---|
| TTimer / TIdleTimer | `timer@` and `idletimer@` both **built**. Every `timer_*` helper resolves the common base, so the two are interchangeable through the same surface |
| TAsyncProcess | Defer (a process lib, not GUI) |
| THTMLHelp… | Out |
| **TDB\*** (TDBGrid, TDBEdit, TDBNavigator, …, 15 controls) | **Out** — data-aware controls need `Data.DB` and a dataset, the same external-dependency line phase 1 drew for sqlite/http/rag. A future data phase. |

### FMX-only reference vocabulary → LCL disposition
| Reference feature | LCL disposition |
|---|---|
| Shapes as controls (`rectangle#`/`circle#`/`arc#`/`pie#`/`callout#`/`line#`/`roundrect#`/`ellipse#`) | `shape@` (TShape: rect/ellipse/circle/roundrect/triangle/star) for a live filled shape; everything else via `canvas_*` on a `bitmap@` or a `paintbox@`, now including `canvas_arc@`, `canvas_pie@`, `canvas_line@`, `canvas_roundrect@`, `canvas_polygon@` and `canvas_polyline@`. Only `callout#` has no answer — it is a speech bubble, drawable but not a primitive |
| `path#` retained vector path | `canvas_*` immediate-mode drawing onto a `bitmap@` or a `paintbox@`, including Polyline, Polygon, Arc and Pie. Points are written `"x,y x,y x,y"`; angles are in DEGREES, not the LCL's sixteenths. Still no retained path object, by design — that is the scene graph this project does not have |
| ~64 `effect#` bitmap filters | **Out** — no LCL compositor to filter native widgets |
| `floatani#`/`colorani#`/`pathani#`/… animations | **Out** now; timer-driven property tweening is the native path, revisit after breadth |
| per-control `opacity`, `rotation` | **Out** — native widgets don't composite; `TShape`/canvas can rotate drawings, widgets cannot |
| `media_player#` / `media_control#` | **Out** — no LCL media widget; an external-dependency phase |

## Proposed package layout (isolated units, like `engine/libs/`)

Under `host/gui/libs/`, one unit per family, each `RegisterXxxFuncs(engine.Registry)`.
They MAY use the LCL; the boundary check scans only `engine/`.

**All 19 units below exist, and `host/gui/libs/` holds nothing else.** The *(done)*
markers were written when three did; the list is complete as a set of units, and
every control assigned to one has since been built — see the Verdict column above.

This paragraph used to add an eighteenth file, `PhosphorDisplayGuard.pas`, "the
headless-display guard, which registers nothing". **There is no such file.** It was
deleted by the one-binary merge, along with `phosphorgui`, `build-gui.{ps1,sh}` and
the `uses`-clause ordering check that existed only to protect the guard's trick. The
trick was to sit ahead of `Interfaces` in the `uses` clause so that unit's
initialization could not open the display; `phosphor` now names the widgetset unit
directly (`Win32Int`/`Gtk2Int`) and makes the `CreateWidgetset` call itself, after
`GuiPossible` has answered, so there is nothing left for a guard to get in front of
(see [architecture.md](architecture.md), "One host, and how it can be both").
Directory count and unit count are the same number again.

| Unit | Controls | Tier |
|---|---|---|
| `PhosphorGuiCore` | handle wrapper, event bridge(s), `gui_error`, `app_*` | 1 |
| `PhosphorControlLib` | shared chrome + generic `control_set@` / `control_get` TypInfo bridge + common events | **1 (next)** |
| `PhosphorFormLib` | `form@`, window/geometry/state, form events | 1 |
| `PhosphorButtonLib` | `button@`, `bitbtn@`, `speedbutton@` | 1 |
| `PhosphorLabelLib` | `label@`, `statictext@` | 1 |
| `PhosphorEditLib` | `edit@`, `memo@`, `maskedit@`, `spinedit@`, selection/clipboard | 1–3 |
| `PhosphorChoiceLib` | `checkbox@`, `radiobutton@`, `togglebox@`, `radiogroup@`, `checkgroup@`, `combobox@`, `listbox@`, `checklistbox@` | 1–3 |
| `PhosphorContainerLib` | `panel@`, `groupbox@`, `scrollbox@`, `pagecontrol@`/`tabsheet@`, `splitter@`, `bevel@` | 2–3 |
| `PhosphorRangeLib` | `trackbar@`, `progressbar@`, `scrollbar@`, `updown@` | 2 |
| `PhosphorGridLib` | `stringgrid@`, `drawgrid@` (columns/cells/rows/sort/CSV) | 3 |
| `PhosphorTreeListLib` | `treeview@`/`treenode@`, `listview@`/`listitem@` | 3 |
| `PhosphorImageLib` | `image@`, `imagelist@` | 2 |
| `PhosphorCanvasLib` | `paintbox@`, `shape@`, `canvas_*` drawing primitives | 4 |
| `PhosphorBitmapLib` | `bitmap_load@`, `bitmap_save@`, transparency, `canvas_draw@` *(2026-12-28)* | — |
| `PhosphorChartLib` | `chart@`, `chart_series@`, `series_*`, over TAChart *(2026-12-28)* | — |
| `PhosphorGameGui` | `sprite@` from a bitmap, and no form while a game is open *(2026-12-28)* | — |
| `PhosphorMenuLib` | `mainmenu@`, `popupmenu@`, `menuitem@`, `toolbar@`, `statusbar@` | 2–3 |
| `PhosphorDialogLib` | `msgbox`, `inputbox$`, `openfile$`, `savefile$`, `selectdir$`, `colordialog@`, `fontdialog@` | 1–2 |
| `PhosphorTimerLib` | `timer@`, `idletimer@` | 2 |
| `PhosphorMiscLib` | `calendar@`, `colorbutton@`, `trayicon@` | 3–4 |

## Recommended build order

1. **`PhosphorControlLib` — the shared backbone + the generic property bridge.**
   *(Increment 4.)* This is the highest-leverage step: once `control_*` and the
   `TypInfo` bridge exist, every later control inherits geometry, visibility,
   colour, font, focus and the property long-tail for free, and each family unit
   only writes its specifics. Adapt `08_property_roundtrip` and `10_geometry`.
2. **Dialogs — `PhosphorDialogLib`.** `msgbox`/`inputbox$`/`openfile$`/`savefile$`/
   `selectdir$`. Cheap, no form lifecycle, immediately useful for real programs.
3. **Core input controls — Label, Edit/Memo, Choice.** The controls a form needs
   to be an actual application; adapt `01_controls`, `17_lists_text_image`,
   `22_focus_and_edit`, `11_form_events` (onchange).
4. **Layout & feedback — Container, Range, Timer, Image, Menu.** Panels, tabs,
   trackbar/progressbar, timer (needs the interactive host loop), image, menus and
   a status bar. Adapt `21_shapes_containers`, `05_progress_scale`, `14_timer`.
5. **Rich controls — Grid, Tree/List.** `stringgrid@` (adapt `15_stringgrid`),
   `treeview@`, `listview@`.
6. **Custom drawing — `PhosphorCanvasLib`.** `paintbox@` + `canvas_*` + `shape@`:
   the native answer to the reference's shapes/path, immediate-mode.

Each step: one isolated unit (or a few), an adapted GUI oracle file byte-exact
green **headless on Windows and Linux** (the increment-3 harness), the interactive
host exercised by hand. Deferred throughout, as in phase 1: DB controls
(`Data.DB`), media, FMX effects/animations, and the niche palette entries.

**All six steps were carried out**, and a seventh closed the sixteen items an audit
found named-but-unbuilt. What that left standing is counted once, at the top of this
page, and deliberately not recounted here — this sentence used to answer 412 names
and 15 files while the STATUS block answered 426 and 16, and neither had been
re-measured since the day it was typed.

**Every item this document ever named is now built.** The last two — the
`FreeNotification` lifetime hook and `drawgrid@` — closed together, and each turned
out to be the other's prerequisite in one direction or another: the grid needed the
canvas to reach any control that paints itself, and the lifetime hook needed a
handle that could receive a notification at all.

What is still open, and why:

1. **The palette entries this document always marked Out or Defer**: DB controls
   (`Data.DB`), media, FMX effects and animations, `TFrame`, `TActionList`,
   `TFlowPanel`, `TValueListEditor`, the `TEditButton` family, and the shell views.
2. **`callout#`** from the FMX vocabulary — a speech bubble. Drawable with the
   canvas primitives now present, but not a control and not a primitive.
