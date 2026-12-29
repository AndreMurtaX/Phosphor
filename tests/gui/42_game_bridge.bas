rem A game and the windows of one program (host/gui/libs/PhosphorGameGui.pas): each
rem would read the other's events, so it is one or the other. The runner draws games in
rem memory (SDL_VIDEO_DRIVER=dummy) and skips this file where SDL is not in bin/.

assert_true(game_available?(), "SDL is here")
ticks = 0
t@ = timer@()
timer_interval@(t@, 10)
timer_ontimer@(t@, "tick")
timer_enabled@(t@, 1)
f@ = form@("window", 80, 60)

rem Not while a form is shown.
form_show@(f@)
m$ = ""
on error goto fault
g@ = game_open@("g", 40, 30)
on error goto 0
assert_true(instr(m$, "a form is shown") > 0, "a form keeps the game out: " + m$)
control_visible@(f@, 0)

g@ = game_open@("g", 40, 30)
assert_int(game_error(), 0, "hidden, it does not: " + game_errmsg$())
assert_true(ishandle?(g@), "a game")

rem Not one window while a game is open, by whatever door.
rem Each of the five says why, and says it is the game.
refused = 0
on error goto counted
form_show@(f@)
control_visible@(f@, 1)
control_set@(f@, "Visible", 1)
answer = form_showmodal(f@)
app_run()
on error goto 0
assert_int(refused, 5, "form_show@, control_visible@, control_set@, form_showmodal, app_run")
assert_int(control_visible(f@), 0, "and it is hidden")
control_visible@(f@, 0)
control_set@(f@, "Visible", 0)
assert_int(gui_error(), 0, "hiding is no showing")

rem Timers wait for the end of the game.
ticks = 0
for i = 1 to 12
  ok? = game_step?(g@)
  processmessages()
next
assert_int(ticks, 0, "no tick in 200 ms of game")

rem Nor does a handler run the game: the event it answers would never end.
l@ = listbox@(f@)
list_onclick@(l@, "clicked")
inside = 0
gui_clearerror()
z = gui_test_fire(l@, "click")
assert_int(inside, 1, "the handler ran, up to its step")
assert_int(gui_error(), 2, "which raised")
assert_int(gui_test_handler_faults(), 1, "once")
gui_clearerror()
assert_true(game_step?(g@), "and outside it the game goes on")

rem Nor does it open one, which would keep the forms and the timers waiting for ever.
game_close@(g@)
list_onclick@(l@, "launch")
z = gui_test_fire(l@, "click")
assert_int(gui_test_handler_faults(), 1, "opening one there raises")
gui_clearerror()
g@ = game_open@("g", 40, 30)
assert_true(ishandle?(g@), "and none is left open")

rem A sprite from a bitmap: its size, its colours, and what it is transparent in.
b@ = bitmap@(6, 4)
canvas_brushcolor@(b@, 255)
canvas_clear@(b@)
s@ = sprite_move@(sprite@(g@, b@), 20, 15)
assert_eq(sprite_width(s@), 6, "as wide")
assert_eq(sprite_height(s@), 4, "as high")
control_free(b@)
ok? = game_step?(g@)
p$ = path_combine$(sandboxroot$(), "bin/gametest-42.png")
game_save@(g@, p$)
assert_int(game_error(), 0, game_errmsg$())
r@ = bitmap_load@(p$)
assert_int(bitmap_pixel(r@, 20, 15), 255, "red in the middle, the bitmap being gone")
assert_int(bitmap_pixel(r@, 16, 15), 0, "and not beside it")
kill(p$)

rem What is no bitmap is a game's mistake, not the GUI's.
gui_clearerror()
x@ = sprite@(g@, f@)
assert_false(ishandle?(x@), "a form is no bitmap")
assert_int(game_error(), 1, "a handle of another kind")
assert_int(gui_error(), 0, "told once")

rem Everything comes back with the end of the game.
game_close@(g@)
form_show@(f@)
assert_int(control_visible(f@), 1, "the form shows")
from = gettime()
while ticks = 0 and abs(gettime() - from) * 86400 < 5
  processmessages()
endwhile
assert_true(ticks > 0, "and the timer ticks")
end

fault:
m$ = errmsg$()
resume next

counted:
if instr(errmsg$(), "a game is open") > 0 then refused = refused + 1
resume next

function launch(sender@) local other@
  other@ = game_open@("inside", 40, 30)
endfunction

function clicked(sender@) local ok?
  inside = 1
  ok? = game_step?(g@)
  inside = 2
endfunction

function tick(sender@)
  ticks = ticks + 1
endfunction
