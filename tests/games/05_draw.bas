rem Lines, boxes, circles and text over the game, not moved by the camera.
p$ = "gametest-05.png"
RED = 255 : GREEN = 65280
g@ = game_open@("d", 60, 40)
game_camera@(g@, 5, 5)
draw_line@(g@, 0, 0, 9, 0, RED)
draw_rect@(g@, 10, 10, 6, 4, GREEN)
draw_fillrect@(g@, 20, 10, 6, 4, RED)
draw_circle@(g@, 40, 15, 6, GREEN)
draw_fillcircle@(g@, 40, 30, 6, RED)
draw_text@(g@, 0, 20, "I" + chr$(10) + "I", 16777215)
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), RED, "a line's first pixel")
assert_int(test_pixel(p$, 9, 0), RED, "and its last")
assert_int(test_pixel(p$, 10, 0), 0, "and no more")
assert_int(test_pixel(p$, 10, 10), GREEN, "a box's corner")
assert_int(test_pixel(p$, 15, 13), GREEN, "the opposite one")
assert_int(test_pixel(p$, 12, 12), 0, "nothing inside it")
assert_int(test_pixel(p$, 20, 10), RED, "a filled one's corner")
assert_int(test_pixel(p$, 25, 13), RED, "to the other")
assert_int(test_pixel(p$, 26, 13), 0, "and no more")
assert_int(test_pixel(p$, 40, 15), 0, "a circle is empty")
assert_int(test_pixel(p$, 46, 15), GREEN, "its edge is a radius away")
assert_int(test_pixel(p$, 40, 30), RED, "a filled one is not")
assert_int(test_pixel(p$, 35, 24), 0, "nor is it a box")
n = 0 : m = 0
for y = 20 to 27
  for x = 0 to 7
    if test_pixel(p$, x, y) <> 0 then n = n + 1
    if test_pixel(p$, x, y + 10) <> 0 then m = m + 1
  next
next
assert_true(n > 8 and n < 40, "a letter")
assert_eq(m, n, "the same one on the next line, 10 below")

rem Asked for once, shown once.
shot(g@, p$)
assert_int(test_pixel(p$, 20, 10), 0, "the next frame has none of it")

rem No size draws nothing; a size below nothing is a mistake.
draw_fillrect@(g@, 0, 0, 0, 5, RED)
draw_circle@(g@, 5, 5, 0, RED)
draw_text@(g@, 5, 5, "", RED)
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), 0, "nothing")
on error goto fault
m$ = ""
draw_rect@(g@, 0, 0, -1, 5, RED)
on error goto 0
assert_true(instr(m$, "draw_rect@: the width must be between 0") > 0, "negative")
on error goto fault
m$ = ""
draw_line@(g@, 0, 0, sqr(-1), 5, RED)
on error goto 0
assert_true(m$ <> "", "not a number")
draw_line@(pointer@(0), 0, 0, 1, 1, RED)
assert_eq(game_error(), 1, "no game")
game_close@(g@)
kill(p$)
end
fault:
m$ = errmsg$()
resume next
sub shot(g@, p$) local ok?
  ok? = game_step?(g@)
  game_save@(g@, p$)
endsub
