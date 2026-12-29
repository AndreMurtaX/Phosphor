rem A window, its steps, its background, and the ways to be refused one.
rem Pixels are read from game_save@, counted from 0. Colours are $BBGGRR.
p$ = "gametest-01.png"
assert_true(game_available?(), "the library is here")
assert_eq(game_error(), 0, "nothing wrong yet")

g@ = game_open@("one", 40, 30)
assert_int(game_width(g@), 40, "its width")
assert_int(game_height(g@), 30, "its height")
assert_eq(game_delta(g@), 1 / 60, "before any step, a sixtieth")
ok? = game_step?(game_background@(g@, 16744512))
assert_true(ok?, "a step of an open game")
game_save@(g@, p$)
assert_int(test_pixel(p$, 0, 0), 16744512, "the background, top left")
assert_int(test_pixel(p$, 39, 29), 16744512, "and bottom right")
assert_int(test_pixel(p$, 40, 0), -1, "the picture is the game's own size")

rem Sixty steps a second and never faster: 30 of them last half a second.
rem Three tries: this is the clock on the wall, and a virtual machine's may be set meanwhile.
for k = 1 to 3
  t = gettime()
  for i = 1 to 30
    ok? = game_step?(g@)
  next
  t = (gettime() - t) * 86400
  if t > 0.45 then break
next
assert_true(t > 0.45, "thirty steps take half a second")
assert_true(game_delta(g@) > 0.01 and game_delta(g@) <= 0.1, "delta is one step")

rem How large it begins: whole multiples in nine tenths of the screen. 1080 * 0.9 is 972, which
rem is 4 times 240 and twice 480; 768 * 0.9 is 691, twice 240; and 1000 fits 1728 once.
assert_eq(test_fit$(320, 240, 2560, 1080), "1280x960", "a small game")
assert_eq(test_fit$(320, 240, 1366, 768), "640x480", "on a small screen")
assert_eq(test_fit$(456, 480, 1920, 1080), "912x960", "a tall one")
assert_eq(test_fit$(1000, 600, 1920, 1080), "1000x600", "one that fits once stays")
assert_eq(test_fit$(3200, 1600, 1600, 1000), "1440x720", "one larger than the screen")
assert_eq(test_fit$(320, 240, 0, 0), "320x240", "a screen that says nothing")

rem Only one, and of a size that exists.
on error goto fault
m$ = ""
h@ = game_open@("two", 40, 30)
on error goto 0
assert_true(instr(m$, "a game is open already") > 0, "a second game")
on error goto fault
m$ = ""
game_save@(g@, "gametest-01.jpg")
on error goto 0
assert_true(instr(m$, "must end in .png") > 0, "only a png")

rem The whole screen and back, and the pace: 60 a second, whatever the machine. The
rem bounds are wide, because a busy machine is late and this is no clock.
assert_true(game_fullscreen@(g@, true) = g@, "it answers the game")
assert_true(game_fullscreen@(g@, 0) = g@, "and back")
assert_int(game_error(), 0, game_errmsg$())

for i = 1 to 40
  ok? = game_step?(g@)
next
assert_true(game_fps(g@) > 5 and game_fps(g@) < 90, "steps a second: " + str$(game_fps(g@)))
rem This runner names no folder, so file names start where it does.
assert_eq(game_folder$(), "", "no folder of its own")
rem How many pads are plugged in is the machine's to say, and never more than 8.
assert_true(pad_count() >= 0 and pad_count() <= 8, "pads")

rem The window is closed: false from then on.
test_window("close")
ok? = game_step?(g@)
assert_false(ok?, "closed")
ok? = game_step?(g@)
assert_false(ok?, "and still closed")
assert_eq(game_error(), 0, "which is no error")

g@ = game_close@(g@)
assert_false(ishandle?(g@), "nothing left of it")
ok? = game_step?(g@)
assert_false(ok?, "a step of no game")
assert_eq(game_error(), 1, "is a handle that is not one")
assert_eq(game_clearerror(), 1, "told once")
assert_eq(game_error(), 0, "and forgotten")

rem Another one after it.
on error goto fault
m$ = ""
h@ = game_open@("bad", 0, 30)
on error goto 0
assert_true(instr(m$, "the width must be between 1 and 16384") > 0, "no width")
g@ = game_open@("three", 8, 8)
assert_true(ishandle?(g@), "a game after a game")
kill(p$)
end
fault:
m$ = errmsg$()
resume next
