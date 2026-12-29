rem ---------------------------------------------------------------
rem A WINDOW HAS A BUTTON ON THE TASKBAR, unless the program says no.
rem
rem Until 2026-12-29 no window of a Phosphor program had one on Windows:
rem the LCL made its hidden application window the owner of each, and the
rem taskbar shows no window that has an owner.
rem
rem form_taskbar? answers what was asked for. gui_test_taskbar? (this
rem runner only) asks the window: on Windows by the shell's documented
rem rule -- unowned and not a tool window, or WS_EX_APPWINDOW -- and
rem elsewhere by the form's property. Expected values come from that
rem rule and from docs/libraries/gui-form.md, not from a run.
rem ---------------------------------------------------------------

test_case("taskbar/a window has a button from birth")
a@ = form@("A", 200, 100)
assert_true(app_taskbar?(), "the program's setting starts on")
assert_true(form_taskbar?(a@), "so the form asks for a button")
assert_true(gui_test_taskbar?(a@), "and its window has one")

test_case("taskbar/one window without, after it was made and back again")
assert_true(form_taskbar@(a@, false) = a@, "the setter answers the form")
assert_false(form_taskbar?(a@), "it no longer asks for one")
assert_false(gui_test_taskbar?(a@), "and the window that already existed has none")
a@ = form_taskbar@(a@, true)
assert_true(gui_test_taskbar?(a@), "asked for again, it is back")

test_case("taskbar/said before the window exists")
b@ = form_taskbar@(form@("B", 200, 100), false)
assert_false(gui_test_taskbar?(b@), "a window made afterwards has none")

test_case("taskbar/on the screen")
rem Here the LCL's own hidden window matters too: it comes up for a form that
rem shares its button, and that button is as unwanted as the form's.
b@ = form_show@(b@)
assert_false(gui_test_taskbar?(b@), "shown, it still has none, nor has the LCL's window")
b@ = form_close@(b@)
a@ = form_show@(a@)
assert_true(gui_test_taskbar?(a@), "A is shown with its button")
a@ = form_taskbar@(a@, false)
assert_false(gui_test_taskbar?(a@), "and loses it while it is on the screen")
assert_eq(form_visible(a@), 1, "without leaving it")
a@ = form_close@(form_taskbar@(a@, true))

test_case("taskbar/the whole program")
c@ = form@("C", 200, 100)
d@ = form_taskbar@(form@("D", 200, 100), true)
assert_true(app_taskbar?(false), "the setter answers what the setting was")
assert_false(app_taskbar?(), "and it is off")
assert_false(gui_test_taskbar?(c@), "a window that was never asked about follows")
assert_true(gui_test_taskbar?(d@), "one that was told keeps what it was told")
e@ = form@("E", 200, 100)
assert_false(gui_test_taskbar?(e@), "a window made afterwards is born without")
assert_false(app_taskbar?(true), "turned on again, it answers that it was off")
assert_true(gui_test_taskbar?(c@), "C has its button")
assert_true(gui_test_taskbar?(e@), "and E")
assert_false(gui_test_taskbar?(b@), "but not B, which was told")

test_case("taskbar/a handle that is no form")
lb@ = button@(a@)
gui_clearerror()
x@ = form_taskbar@(lb@, false)
assert_eq(gui_error(), 1, "a button is refused")
gui_clearerror()
assert_false(form_taskbar?(lb@), "and answers false")
assert_eq(gui_error(), 1, "with gui_error() 1")
gui_clearerror()

end
