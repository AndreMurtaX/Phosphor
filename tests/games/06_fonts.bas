rem Text in a font. box.ttf has one visible letter, a solid square as tall and as wide as
rem the size, which A and the snowman show: so every pixel is known by arithmetic.
rem make_box_font.py makes it.
p$ = "gametest-06.png"
RED = 255 : GREEN = 65280
g@ = game_open@("f", 100, 60)
a$ = "tests/games/box.ttf"
f@ = font@(g@, a$, 20)
assert_int(game_error(), 0, game_errmsg$())
assert_true(draw_text@(g@, f@, 10, 5, "A A", RED) = g@, "it answers the game")
draw_text@(g@, f@, 70, 30, chr$(9731), GREEN)
sub shot(g@, p$) local ok?
  ok? = game_step?(g@)
  game_save@(g@, p$)
endsub
shot(g@, p$)
rem Squares of 20 at 10 and 50, a space of 20 between them.
assert_int(test_pixel(p$, 10, 5), RED, "the first corner")
assert_int(test_pixel(p$, 29, 24), RED, "the opposite one")
assert_int(test_pixel(p$, 9, 5), 0, "nothing to the left")
assert_int(test_pixel(p$, 30, 10), 0, "nor in the space")
assert_int(test_pixel(p$, 50, 10), RED, "the second letter")
assert_int(test_pixel(p$, 70, 10), 0, "and nothing after")
assert_int(test_pixel(p$, 20, 25), 0, "or below")
assert_int(test_pixel(p$, 80, 40), GREEN, "a character past ASCII")

rem Two lines, one size of line apart; the same text in another colour.
draw_text@(g@, f@, 0, 0, "A" + chr$(10) + "A", RED)
draw_text@(g@, f@, 40, 0, "A", GREEN)
shot(g@, p$)
assert_int(test_pixel(p$, 10, 19), RED, "the first line")
assert_int(test_pixel(p$, 10, 20), RED, "the second starts where it ends")
assert_int(test_pixel(p$, 10, 40), 0, "and there are two")
assert_int(test_pixel(p$, 50, 10), GREEN, "each asks for its colour")

rem Another size of the same file is another font.
s@ = font@(g@, a$, 5)
draw_text@(g@, s@, 0, 0, "A", RED)
shot(g@, p$)
assert_int(test_pixel(p$, 4, 4), RED, "5 by 5")
assert_int(test_pixel(p$, 5, 5), 0, "and no more")

rem What is no font, and what is not there.
x@ = font@(g@, "tests/games/06_fonts.bas", 20)
assert_false(ishandle?(x@), "a program is no font")
assert_int(game_error(), 3, "and is told as content")
game_clearerror()
x@ = font@(g@, "none.ttf", 20)
assert_int(game_error(), 2, "a missing file")
game_clearerror()
draw_text@(g@, x@, 0, 0, "A", RED)
assert_int(game_error(), 1, "and a font that is 0")
game_clearerror()
game_close@(g@)
assert_false(ishandle?(f@), "a font goes with its game")
kill(p$)
