rem Where a sprite is drawn, and how: every pixel is worked out by hand here.
rem One pixel is one pixel (game_smooth@ off), and a sprite's x, y is its centre.
a$ = "gametest-02a.png" : p$ = "gametest-02.png"
RED = 255 : GREEN = 65280 : BLUE = 16711680 : WHITE = 16777215
test_picture(a$, "rg" + chr$(10) + "bw")
g@ = game_smooth@(game_open@("s", 20, 20), false)
s@ = sprite@(g@, a$)
assert_eq(sprite_width(s@), 2, "its width")
sprite_move@(s@, 5, 5)
shot(g@, p$)
assert_int(test_pixel(p$, 4, 4), RED, "top left of a 2 by 2 centred on 5, 5")
assert_int(test_pixel(p$, 5, 4), GREEN, "top right")
assert_int(test_pixel(p$, 4, 5), BLUE, "bottom left")
assert_int(test_pixel(p$, 5, 5), WHITE, "bottom right")
assert_int(test_pixel(p$, 6, 5), 0, "and no more of it")

rem A quarter turn, clockwise: the top left goes to the top right.
sprite_angle@(s@, 90)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 4), RED, "turned: red on the right")
assert_int(test_pixel(p$, 4, 4), BLUE, "blue where red was")
assert_eq(sprite_angle(sprite_turn@(s@, 300)), 30, "a turn comes round")
sprite_angle@(s@, 0)

rem Flips.
sprite_flip@(s@, true, false)
shot(g@, p$)
assert_int(test_pixel(p$, 4, 4), GREEN, "flipped sideways")
sprite_flip@(s@, false, true)
shot(g@, p$)
assert_int(test_pixel(p$, 4, 4), BLUE, "flipped upside down")
sprite_flip@(s@, 0, 0)

rem Twice as big, about the same centre.
sprite_scale@(s@, 2)
shot(g@, p$)
assert_int(test_pixel(p$, 3, 3), RED, "scaled: starts at 3")
assert_int(test_pixel(p$, 4, 4), RED, "red is 2 by 2 now")
assert_int(test_pixel(p$, 5, 4), GREEN, "green after it")
assert_eq(sprite_width(s@), 4, "its width as drawn")
assert_eq(sprite_scale(s@), 2, "its scale")
sprite_scale@(s@, 1)

rem Tint and opacity: white times the tint, then so much of it over the background.
sprite_tint@(s@, 33023)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), 33023, "white takes the tint")
sprite_tint@(s@, WHITE)
sprite_opacity@(s@, 0)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), 0, "invisible")
sprite_opacity@(s@, 128)
shot(g@, p$)
c = test_pixel(p$, 5, 5) mod 256
assert_true(abs(c - 128) <= 1, "half of white over black")
sprite_opacity@(s@, 255)

rem Hidden, and moved by the camera.
sprite_visible@(s@, false)
assert_false(sprite_visible?(s@), "hidden")
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), 0, "is not drawn")
sprite_visible@(s@, true)
game_camera@(g@, 2, 1)
shot(g@, p$)
assert_int(test_pixel(p$, 2, 3), RED, "the camera moved right and down")
game_camera@(g@, 0, 0)

rem Order: the later in front, until a layer says otherwise.
t@ = sprite_tint@(sprite_copy@(s@), GREEN)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), GREEN, "the copy is in front")
sprite_layer@(s@, 1)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), WHITE, "a higher layer is in front")

rem Moves, and what is read back.
sprite_moveby@(sprite_move@(t@, 10.5, 3), -0.5, 4)
assert_eq(sprite_x(t@), 10, "x")
assert_eq(sprite_y(t@), 7, "y")

rem The last frame, whatever happened to its sprites since.
sprite_free@(t@)
sprite_free@(s@)
game_save@(g@, p$)
assert_int(test_pixel(p$, 5, 5), WHITE, "the last frame still has them")
assert_eq(sprite_x(s@), 0, "but they are gone")
assert_eq(game_error(), 1, "and say so")
game_clearerror()
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), 0, "and the next frame is empty")

rem Half a pixel that is not all there: red at half over black, and nothing round it.
test_picture(a$, "h.")
s@ = sprite_move@(sprite@(g@, a$), 5, 5.5)
shot(g@, p$)
c = test_pixel(p$, 4, 5)
assert_true(abs(c - 128) <= 1, "red at half opacity")
assert_int(test_pixel(p$, 5, 5), 0, "a clear pixel is clear")

rem A picture that is not there, and one that is not a picture.
b@ = sprite@(g@, "gametest-none.png")
assert_false(ishandle?(b@), "no such file")
assert_eq(game_error(), 2, "is error 2")
assert_true(instr(game_errmsg$(), "gametest-none.png") > 0, "and names it")
game_clearerror()
b@ = sprite_layer@(sprite_move@(sprite@(g@, "gametest-none.png"), 1, 1), 2)
assert_eq(game_error(), 2, "and stays error 2 through the calls written round it")
assert_true(instr(game_errmsg$(), "gametest-none.png") > 0, game_errmsg$())
file_writealltext(a$, "this is no picture at all")
b@ = sprite@(g@, a$)
assert_eq(game_error(), 3, "not a picture is error 3")
b@ = sprite@(g@, "../../../../../../../etc/passwd")
assert_eq(game_error(), 2, "outside the sandbox")
assert_true(instr(game_errmsg$(), "is outside what this program may read") > 0, game_errmsg$())
game_save@(g@, "../../../../../../../gametest-02-out.png")
assert_true(instr(game_errmsg$(), "this program may not write") > 0, game_errmsg$())
game_clearerror()
sprite_move@(b@, 1, 1)
assert_eq(game_error(), 1, "a sprite that never was does nothing")
c@ = sprite_copy@(s@)
sprite_free@(c@)
b@ = sprite@(g@, "gametest-none.png")
sprite_move@(c@, 1, 1)
assert_eq(game_error(), 1, "one that is gone says so, whatever came before")
b@ = sprite@(g@, "gametest-none.png")
assert_false(sprite_hits?(s@, b@), "nothing hits what is not there")
assert_eq(game_error(), 2, "a failure is told as long as nothing else was done")
draw_text@(g@, font@(g@, "gametest-none.ttf", 9), 1, 1, "x", 255)
assert_true(instr(game_errmsg$(), "gametest-none.ttf") > 0, game_errmsg$())
sprite_free@(sprite_firsthit@(s@, "nobody"))
assert_eq(game_error(), 1, "then a 0 is a mistake of its own")
assert_true(instr(game_errmsg$(), "sprite_free@: ") = 1, game_errmsg$())
rem The reason goes with the 0, whatever the other arguments ask on their way.
sprite_move@(sprite@(g@, "gametest-none.png"), game_width(g@) / 2, sprite_y(s@))
assert_eq(game_error(), 2, "a missing picture in the middle: " + game_errmsg$())
z = game_clearerror()
draw_text@(g@, font@(g@, "gametest-none.ttf", 9), game_width(g@) / 2, 1, "x", 255)
assert_eq(game_error(), 2, "a missing font in the middle: " + game_errmsg$())
z = game_clearerror()
b? = sprite_hits?(sprite@(g@, "gametest-none.png"), sprite_move@(s@, sprite_x(s@), sprite_y(s@)))
assert_eq(game_error(), 2, "a missing picture and one that is there: " + game_errmsg$())
z = game_clearerror()
rem A list of sprites, one of them missing, is walked by FOR EACH in most games.
lost@ = pdim@()
arr_push@(lost@, sprite@(g@, "missing.png"))
for each one@ in lost@
  z = number(sprite_move@(one@, 1, 1))
next
assert_eq(game_error(), 2, "a missing picture in a list: " + game_errmsg$())
z = game_clearerror()
arr_clear@(lost@)
arr_push@(lost@, pointer@(0))
for each one@ in lost@
  z = number(sprite_move@(one@, 1, 1))
next
assert_eq(game_error(), 1, "and a 0 that no call answered: " + game_errmsg$())
sprite_angle@(sprite_move@(never@, 1, 1), sprite_x(s@))
assert_true(instr(game_errmsg$(), "sprite_move@: ") = 1, "the inner one: " + game_errmsg$())
b@ = sprite@(g@, "gametest-none.png")
sprite_move@(sprite_free@(sprite_copy@(s@)), 1, 1)
assert_eq(game_error(), 1, "what was let go was no failure")
sprite_flip@(sprite_flip@(s@, true, 0), 0, true)

on error goto fault
m$ = ""
sprite_scale@(s@, -1)
on error goto 0
assert_true(instr(m$, "sprite_scale@: the scale must be between 0") > 0, "no scale below 0")
on error goto fault
m$ = ""
sprite_opacity@(s@, 300)
on error goto 0
assert_true(instr(m$, "between 0 and 255") > 0, "no opacity past 255")
on error goto fault
m$ = ""
sprite_play@(s@, 1, 1, 0, true)
on error goto 0
assert_true(instr(m$, "between 0.001 and 1000") > 0, "a point, whatever the machine writes: " + m$)
game_close@(g@)
assert_false(ishandle?(s@), "the game took its sprites with it")
kill(a$)
kill(p$)
end
fault:
m$ = errmsg$()
resume next
sub shot(g@, p$) local ok?
  ok? = game_step?(g@)
  game_save@(g@, p$)
endsub
