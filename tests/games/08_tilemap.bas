rem Maps of tiles. The picture has four tiles of 4 by 4: red, green, blue, and half red.
a$ = "gametest-08.png"
p$ = "gametest-08-shot.png"
t$ = ""
for i = 1 to 4
  t$ = t$ + "rrrrgggg" + chr$(10)
next
for i = 1 to 4
  t$ = t$ + "bbbbhhhh" + chr$(10)
next
test_picture(a$, t$)
red = 255
green = 65280
blue = 16711680
g@ = game_open@("m", 40, 40)
m@ = tilemap@(g@, a$, 4, 4, 20, 5)
assert_true(ishandle?(m@), "a map")
assert_int(tilemap_get(m@, 1, 1), 0, "empty at first")
tilemap_set@(m@, 1, 1, 1)
tilemap_set@(tilemap_set@(m@, 2, 1, 2), 3, 1, 3)
tilemap_set@(m@, 2, 2, 4)
tilemap_set@(m@, 20, 5, 2)
assert_int(tilemap_get(m@, 3, 1), 3, "what was put there")
assert_int(tilemap_get(m@, 0, 1), 0, "nothing left of the map")
assert_int(tilemap_get(m@, 21, 5), 0, "nor right of it")
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), red, "the corner of the map is 0, 0")
assert_int(test_pixel(p$, 3, 3), red, "and its tile is 4 by 4")
assert_int(test_pixel(p$, 4, 3), green, "the next one begins at 4")
assert_int(test_pixel(p$, 8, 0), blue, "from the second row of the picture")
assert_int(test_pixel(p$, 12, 0), 0, "an empty place is empty")
assert_true(abs(test_pixel(p$, 5, 5) - 128) <= 1, "half red over black")

rem The camera moves it as it moves sprites; what is past the edge is not there.
game_camera@(g@, 78, 17)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), green, "the last place, 76 to 80 across and 16 to 20 down")
assert_int(test_pixel(p$, 2, 1), 0, "and nothing after it")
game_camera@(g@, -10, -10)
shot(g@, p$)
assert_int(test_pixel(p$, 9, 10), 0, "nothing before the first")
assert_int(test_pixel(p$, 10, 10), red, "the first")
game_camera@(g@, 5000, 0)
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), 0, "far from it, nothing")
game_camera@(g@, 0, 0)

rem Behind every sprite, the older map behind the newer, all over the background.
n@ = tilemap_set@(tilemap@(g@, a$, 4, 4, 3, 1), 1, 1, 3)
s@ = sprite_layer@(sprite_move@(sprite_frames@(sprite@(g@, a$), 4, 4), 6, 2), -5)
game_background@(g@, 16777215)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), blue, "the newer map in front")
assert_int(test_pixel(p$, 5, 1), red, "a sprite in front of both, whatever its layer")
assert_int(test_pixel(p$, 9, 1), blue, "the older one where the newer is empty")
assert_int(test_pixel(p$, 20, 1), 16777215, "the background behind")
tilemap_free@(n@)
assert_int(test_pixel(p$, 1, 1), blue, "the saved picture is what it was")
game_save@(g@, p$)
assert_int(test_pixel(p$, 1, 1), blue, "and the last frame still has it")
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), red, "until the next")
assert_false(ishandle?(n@), "it is gone")
tilemap_set@(n@, 1, 1, 1)
assert_eq(game_error(), 1, "and does nothing")

rem With the camera between two pixels no line opens between two tiles.
tilemap_load@(m@, "1,1,1,1,1,1" + chr$(10) + "1,1,1,1,1,1")
sprite_visible@(s@, false)
game_background@(g@, 0)
gaps = 0
for i = 0 to 9
  game_camera@(g@, i / 10, i / 7)
  shot(g@, p$)
  for x = 1 to 20
    if test_pixel(p$, x, 3) <> red or test_pixel(p$, x, 4) <> red then gaps = gaps + 1
  next
next
assert_int(gaps, 0, "no line between two tiles")
game_camera@(g@, 0, 0)

rem Nor does a card that smooths them show a tile's neighbour in the picture: each has its
rem own pixels around it, 6 by 6 for 4 by 4. The green one goes from 6 to 11 across.
assert_int(test_edged(a$, 4, 0, 0), red, "a corner outside the first")
assert_int(test_edged(a$, 4, 5, 2), red, "right of it")
assert_int(test_edged(a$, 4, 6, 2), green, "left of the second")
assert_int(test_edged(a$, 4, 11, 5), green, "its last corner")
assert_int(test_edged(a$, 4, 2, 5), red, "under the first")
assert_int(test_edged(a$, 4, 2, 6), blue, "over the third")

test_picture(p$, "rrrr" + chr$(10) + "gggg" + chr$(10) + "gggg" + chr$(10) + "bbbb")
assert_int(test_edged(p$, 4, 2, 0), red, "over a tile, its own first row")
assert_int(test_edged(p$, 4, 2, 5), blue, "and under it its last")

rem The two ways a CSV counts.
tilemap_load@(m@, "1,2,3" + chr$(13) + chr$(10) + " 4 , 0;2," + chr$(10) + chr$(10) + ",1")
assert_int(tilemap_get(m@, 1, 1), 1, "row 1")
assert_int(tilemap_get(m@, 3, 1), 3, "column 3")
assert_int(tilemap_get(m@, 4, 1), 0, "what the text does not reach is empty")
assert_int(tilemap_get(m@, 1, 2), 4, "blanks do not count")
assert_int(tilemap_get(m@, 3, 2), 2, "nor does a comma at the end")
assert_int(tilemap_get(m@, 4, 2), 0, "of a row")
assert_int(tilemap_get(m@, 1, 3), 0, "nor a line with nothing")
assert_int(tilemap_get(m@, 2, 3), 1, "nothing between two commas is empty")
assert_int(tilemap_get(m@, 20, 5), 0, "and all that was there before is gone")
tilemap_load@(m@, "0,-1,3")
assert_int(tilemap_get(m@, 1, 1), 1, "with a -1 they count from 0")
assert_int(tilemap_get(m@, 2, 1), 0, "and -1 is empty")
assert_int(tilemap_get(m@, 3, 1), 4, "3 is the fourth")
assert_int(tilemap_get(m@, 4, 1), 0, "the rest is still empty")

rem A text that is wrong changes nothing.
sub wrong(m@, text$, why$)
  game_clearerror()
  tilemap_load@(m@, text$)
  assert_eq(game_error(), 3, text$ + ": error 3")
  assert_true(instr(game_errmsg$(), why$) > 0, game_errmsg$())
  assert_int(tilemap_get(m@, 3, 1), 4, "and the map is as it was")
endsub
wrong(m@, "1,2" + chr$(10) + "1,x", "not a number, in row 2")
wrong(m@, "5", "no tile 5")
wrong(m@, "-1,4", "count from 0")
wrong(m@, "-2", "no tile -2")
wrong(m@, "2147483650", "turned or mirrored")
wrong(m@, "1 2", "not a number")
wrong(m@, "1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1", "more than 20 columns")
wrong(m@, "1" + chr$(10) + "1" + chr$(10) + "1" + chr$(10) + "1" + chr$(10) + "1" + chr$(10) + "1", "more than 5 rows")

rem What is solid. The wall is tile 2 at column 5, row 3: 16 to 20 across, 8 to 12 down.
tilemap_load@(m@, "1,1,1,1,1" + chr$(10) + "1,1,1,1,1" + chr$(10) + "1,1,1,1,2")
sprite_visible@(s@, true)
sprite_move@(s@, 18, 10)
assert_false(sprite_hitsmap?(s@, m@), "nothing is solid until it is said to be")
tilemap_solid@(m@, 2, true)
assert_true(sprite_hitsmap?(s@, m@), "in the wall")
sprite_move@(s@, 14, 10)
assert_false(sprite_hitsmap?(s@, m@), "beside it: 12 to 16")
sprite_move@(s@, 14.5, 10)
assert_true(sprite_hitsmap?(s@, m@), "half a pixel in")
sprite_move@(s@, 18, 6)
assert_false(sprite_hitsmap?(s@, m@), "standing on it: 4 to 8")
sprite_move@(s@, 14, 6)
sprite_hitcircle@(s@, 2.5)
assert_false(sprite_hitsmap?(s@, m@), "a circle whose box reaches the corner, 2.83 away")
sprite_hitcircle@(s@, 3)
assert_true(sprite_hitsmap?(s@, m@), "and one that does")
sprite_hitbox@(s@, 4, 4)
sprite_move@(s@, 13.5, 10)
assert_false(sprite_hitsmap?(s@, m@), "2.5 from it")
sprite_angle@(s@, 45)
assert_true(sprite_hitsmap?(s@, m@), "a turned box reaches 2.83")
sprite_visible@(s@, false)
assert_false(sprite_hitsmap?(s@, m@), "a hidden one hits nothing")
sprite_visible@(s@, true)
tilemap_solid@(m@, 2, false)
assert_false(sprite_hitsmap?(s@, m@), "no longer solid")
tilemap_solid@(m@, 1, 1)
sprite_scale@(sprite_move@(s@, -500, -500), 400)
assert_true(sprite_hitsmap?(s@, m@), "a sprite larger than the map")
sprite_move@(s@, 1000000, 1000000)
assert_false(sprite_hitsmap?(s@, m@), "far away")

rem What cannot be raises.
said$ = ""
on error goto fault
tilemap_set@(m@, 21, 1, 1)
on error goto 0
assert_eq(said$, "tilemap_set@: there is no place 21, 1: this map has 20 columns and 5 rows", "no such place")
on error goto fault
tilemap_set@(m@, 1, 1, 5)
on error goto 0
assert_eq(said$, "tilemap_set@: there is no tile 5: this picture has 4", "no such tile")
on error goto fault
tilemap_solid@(m@, 0, 1)
on error goto 0
assert_eq(said$, "tilemap_solid@: there is no tile 0: this picture has 4", "nothing is not solid")
on error goto fault
x@ = tilemap@(g@, a$, 16, 16, 5, 5)
on error goto 0
assert_eq(said$, "tilemap@: a tile of 16 by 16 is not inside a picture of 8 by 8", "a tile larger than the picture")
on error goto fault
x@ = tilemap@(g@, a$, 4, 4, 100000, 100000)
on error goto 0
assert_true(instr(said$, "at most 4000000 places") > 0, "a map too large")
on error goto fault
x@ = tilemap@(g@, a$, 1, 4, 5, 5)
on error goto 0
assert_true(instr(said$, "between 4 and") > 0, "a tile too small")
x@ = tilemap@(g@, "gametest-none.png", 4, 4, 5, 5)
assert_eq(game_error(), 2, "no file")
assert_false(ishandle?(x@), "no map")
assert_false(sprite_hitsmap?(s@, x@), "and nothing is in it")
assert_true(instr(game_errmsg$(), "gametest-none.png") > 0, "the reason is still the file: " + game_errmsg$())
s2@ = sprite_visible@(s@, true)
tilemap_set@(x@, 1, 1, 1)
assert_eq(game_error(), 2, "later too: that 0 is its answer")
tilemap_set@(never@, 1, 1, 1)
assert_eq(game_error(), 1, "one that never was is a mistake of its own")
tilemap_set@(tilemap@(g@, "gametest-none.png", 4, 4, 5, 5), 1, sprite_x(s@), 1)
assert_eq(game_error(), 2, "a missing picture, whatever else was asked: " + game_errmsg$())
z = game_clearerror()
sprite_move@(sprite_svg@(g@, "gametest-none.svg", 9, 9), game_width(g@), 1)
assert_eq(game_error(), 2, "a missing drawing too: " + game_errmsg$())

game_close@(g@)
assert_false(ishandle?(m@), "the map went with its game")
kill(a$)
kill(p$)
end
fault:
said$ = errmsg$()
resume next
sub shot(g@, p$) local ok?
  ok? = game_step?(g@)
  game_save@(g@, p$)
endsub
