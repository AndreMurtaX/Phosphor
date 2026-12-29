rem Far and near, seen through, light and shade, and tiles that move. What a colour becomes
rem is worked out beside each: nothing here was read off a run.
rem The picture has four tiles of 4 by 4: red, green, blue, and half red. The other is white.
a$ = "gametest-10.png"
w$ = "gametest-10-white.png"
p$ = "gametest-10-shot.png"
t$ = ""
for i = 1 to 4
  t$ = t$ + "rrrrgggg" + chr$(10)
next
for i = 1 to 4
  t$ = t$ + "bbbbhhhh" + chr$(10)
next
test_picture(a$, t$)
t$ = ""
for i = 1 to 4
  t$ = t$ + "wwww" + chr$(10)
next
test_picture(w$, t$)
red = 255
green = 65280
blue = 16711680
white = 16777215
g@ = game_open@("light", 60, 40)

rem ----- how much of the camera's way -------------------------------------------------
s@ = sprite_tint@(sprite_move@(sprite@(g@, w$), 30, 10), red)
c@ = sprite_tint@(sprite_move@(sprite@(g@, w$), 30, 20), green)
assert_true(sprite_camera@(c@, 0.5, 0) = c@, "it answers the sprite")
game_camera@(g@, 20, 5)
shot(g@, p$)
assert_int(test_pixel(p$, 10, 5), red, "30 - 20 and 10 - 5, as ever")
assert_int(test_pixel(p$, 20, 20), green, "30 - 10 across, and not moved down")
sprite_camera@(c@, 0, 0)
game_camera@(g@, 1000000, -1000000)
shot(g@, p$)
assert_int(test_pixel(p$, 30, 20), green, "with 0 it stays in the window")
sprite_camera@(c@, 2, 1)
game_camera@(g@, 8, 0)
shot(g@, p$)
assert_int(test_pixel(p$, 14, 20), green, "30 - 16: nearer than the game")
d@ = sprite_move@(sprite_copy@(c@), 30, 30)
shot(g@, p$)
assert_int(test_pixel(p$, 14, 30), green, "a copy goes the same way")
sprite_free@(d@)

rem Who touches whom is judged as it is seen.
game_camera@(g@, 0, 0)
sprite_move@(s@, 30, 20)
sprite_camera@(c@, 0, 0)
assert_true(sprite_hits?(s@, c@), "in the same place")
game_camera@(g@, 100, 0)
assert_false(sprite_hits?(s@, c@), "the camera went, and one of them with it")
sprite_move@(s@, 130, 20)
assert_true(sprite_hits?(s@, c@), "130 - 100 is 30")
assert_true(sprite_hits?(c@, s@), "and the other way round")
sprite_tag@(s@, "it")
assert_true(sprite_firsthit@(c@, "it") = s@, "the first one hit, too")
game_camera@(g@, 0, 0)

rem ----- maps -------------------------------------------------------------------------
sprite_visible@(s@, false)
sprite_visible@(c@, false)
m@ = tilemap@(g@, a$, 4, 4, 3, 2)
tilemap_load@(m@, "1,2,3" + chr$(10) + "3,1,2")
assert_true(tilemap_camera@(m@, 0.5, 1) = m@, "it answers the map")
game_camera@(g@, 8, 4)
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), red, "4 across is the second of the second row")
assert_int(test_pixel(p$, 4, 0), green, "and the third")
assert_int(test_pixel(p$, 8, 0), 0, "and there it ends")
assert_true(tilemap_repeat@(m@, true) = m@, "this too")
shot(g@, p$)
assert_int(test_pixel(p$, 8, 0), blue, "now it begins again")
assert_int(test_pixel(p$, 0, 4), green, "downwards as well: the first row's second")
rem Every place in the window against the rule: column 4 + x and row 4 + y, by fours.
wrong = 0
for y = 1 to 39 step 4
  for x = 1 to 59 step 4
    col = int((x + 4) / 4) mod 3 : row = int((y + 4) / 4) mod 2
    if test_pixel(p$, x, y) <> colour(tilemap_get(m@, col + 1, row + 1)) then wrong = wrong + 1
  next
next
assert_int(wrong, 0, "all over the window")
game_camera@(g@, -2, -1)
shot(g@, p$)
assert_int(test_pixel(p$, 0, 0), green, "before the first: 1 left is the third, 1 up the second row")
assert_int(test_pixel(p$, 1, 1), red, "and the first")
assert_int(tilemap_get(m@, 4, 1), 1, "asked of beyond its edge it goes round")
assert_int(tilemap_get(m@, 0, 0), 2, "either way: the last of the last row")
assert_int(tilemap_get(m@, -2, -1), 1, "and more than once")
rem What is solid goes round with it. The third tile is at 8 to 12 across in the first row.
tilemap_solid@(m@, 3, true)
tilemap_camera@(m@, 1, 1)
game_camera@(g@, 0, 0)
sprite_visible@(s@, true)
sprite_move@(s@, 1210, 2)
assert_true(sprite_hitsmap?(s@, m@), "1208 to 1212 is a hundred times 12, and 8")
sprite_move@(s@, 1206, 2)
assert_false(sprite_hitsmap?(s@, m@), "beside it, not")
sprite_move@(s@, -2, 2)
assert_true(sprite_hitsmap?(s@, m@), "nor does it begin")
tilemap_repeat@(m@, 0)
assert_false(sprite_hitsmap?(s@, m@), "it ends again")
assert_int(tilemap_get(m@, 4, 1), 0, "with nothing after it")
rem A map that goes half as far, and a sprite that goes with the camera: 110 - 100 and 60 - 50.
tilemap_camera@(m@, 0.5, 1)
game_camera@(g@, 100, 0)
sprite_move@(s@, 60, 2)
assert_true(sprite_hitsmap?(s@, m@), "60 seen from a map that is 50 behind is 10")
sprite_move@(s@, 10, 2)
assert_false(sprite_hitsmap?(s@, m@), "where it would be with nothing said")

rem ----- layers -----------------------------------------------------------------------
game_camera@(g@, 0, 0)
tilemap_camera@(m@, 1, 1)
sprite_move@(s@, 2, 2)
sprite_layer@(s@, 5)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), red, "this one is red over red")
sprite_tint@(s@, blue)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), blue, "in front of a map with no layer")
assert_true(tilemap_layer@(m@, 6) = m@, "and this")
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), red, "behind one of a higher layer")
tilemap_layer@(m@, 5)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), blue, "in front of one of its own")
sprite_layer@(s@, -5)
n@ = tilemap_set@(tilemap@(g@, a$, 4, 4, 1, 1), 1, 1, 2)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), red, "a new map has no layer, and is behind them all")
tilemap_layer@(m@, -6)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), blue, "behind every sprite too, whatever its layer")
tilemap_layer@(n@, -6)
sprite_visible@(s@, false)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), green, "of the same layer the newer is in front")
tilemap_free@(n@)
tilemap_free@(m@)

rem ----- seen through -----------------------------------------------------------------
rem Half of 128 of 255: a colour of 200 becomes 200 * 127 / 255, 99.6, and of the red
rem that comes 128 is added.
game_background@(g@, 200 * 65536)
assert_true(draw_opacity@(g@, 128) = g@, "it answers the game")
draw_fillrect@(g@, 0, 0, 10, 10, red)
draw_opacity@(g@, 0)
draw_fillrect@(g@, 10, 0, 10, 10, red)
draw_opacity@(g@, 255)
draw_fillrect@(g@, 20, 0, 10, 10, red)
shot(g@, p$)
assert_true(near?(test_pixel(p$, 5, 5), 128, 0, 100), "half of each")
assert_int(test_pixel(p$, 15, 5), 200 * 65536, "nothing of it")
assert_int(test_pixel(p$, 25, 5), red, "all of it")
draw_opacity@(g@, 128)
shot(g@, p$)
draw_fillrect@(g@, 0, 0, 10, 10, red)
shot(g@, p$)
assert_int(test_pixel(p$, 5, 5), red, "each step begins with all")
rem A box is as whole as when nothing is seen through it, wherever it is and with a
rem size that has a fraction: each hides the other, all but the least shade of it.
game_background@(g@, 65280)
boxes(g@, 254, 255)
shot(g@, p$)
assert_eq(test_count(p$, 16777215, 40), 0, "it paints nothing that a solid one does not")
once = test_count(p$, 0, 40)
assert_true(once > 200, "there are boxes")
boxes(g@, 255, 254)
shot(g@, p$)
assert_eq(test_count(p$, 16777215, 40), 0, "and leaves nothing out")
assert_eq(test_count(p$, 0, 40), once, "they are the same pixels")
game_background@(g@, 13107200)

rem No pixel of a shape is painted twice, not even where its sides meet.
draw_opacity@(g@, 128)
draw_rect@(g@, 2, 2, 12, 8, red)
draw_circle@(g@, 30, 12, 9, red)
draw_fillcircle@(g@, 50, 12, 9, red)
draw_line@(g@, 2, 30, 20, 30, red)
draw_text@(g@, 30, 28, "I", red)
shot(g@, p$)
once = test_count(p$, 100 * 65536 + 128, 1)
assert_eq(painted_twice(p$), 0, "every pixel is as it was, or has the red once")
assert_true(once > 300, "and there are some: the full circle alone has 254")
assert_true(near?(test_pixel(p$, 2, 2), 128, 0, 100), "the corner of a box")
assert_true(near?(test_pixel(p$, 13, 9), 128, 0, 100), "and the opposite one")
assert_int(test_pixel(p$, 8, 5), 200 * 65536, "nothing inside it")
assert_true(near?(test_pixel(p$, 39, 12), 128, 0, 100), "a circle's line, 9 to the right of its middle")
assert_true(near?(test_pixel(p$, 21, 12), 128, 0, 100), "to the left")
assert_true(near?(test_pixel(p$, 30, 3), 128, 0, 100), "above")
assert_true(near?(test_pixel(p$, 30, 21), 128, 0, 100), "and below")
assert_int(test_pixel(p$, 30, 12), 200 * 65536, "not in it")

rem The same wherever the middle of a circle falls, and however large it is.
twice = 0
for i = 0 to 23
  draw_opacity@(g@, 128)
  draw_fillcircle@(g@, 15 + i / 4, 20 + i / 8, 2 + i / 2, red)
  shot(g@, p$)
  twice = twice + painted_twice(p$)
  draw_opacity@(g@, 128)
  draw_circle@(g@, 45 - i / 8, 20 + i / 4, i, red)
  shot(g@, p$)
  twice = twice + painted_twice(p$)
next
assert_eq(twice, 0, "no pixel twice in 48 circles")

rem ----- light and shade --------------------------------------------------------------
game_background@(g@, 50 * 65536 + 50 * 256 + 200)
sprite_visible@(s@, true)
sprite_move@(s@, 10, 10)
sprite_tint@(s@, 100 * 65536 + 0 * 256 + 100)
assert_true(sprite_blend@(s@, "light") = s@, "it answers the sprite")
c@ = sprite_move@(sprite_copy@(s@), 20, 10)
sprite_blend@(c@, "NORMAL")
shot(g@, p$)
assert_true(near?(test_pixel(p$, 10, 10), 255, 50, 150), "200 + 100 is 255 at most, 50 and nothing, 50 + 100")
assert_true(near?(test_pixel(p$, 20, 10), 100, 0, 100), "two copies need not be alike")
sprite_opacity@(s@, 128)
sprite_angle@(s@, 45)
shot(g@, p$)
assert_true(near?(test_pixel(p$, 10, 10), 250, 50, 100), "half of the light, and turned")
assert_true(near?(test_pixel(p$, 7, 7), 200, 50, 50), "outside it nothing")
sprite_angle@(s@, 0)
sprite_opacity@(s@, 255)
sprite_blend@(s@, "shade")
sprite_tint@(s@, 0 * 65536 + 255 * 256 + 128)
shot(g@, p$)
assert_true(near?(test_pixel(p$, 10, 10), 100, 50, 0), "200 by half, 50 by one and 50 by nothing")
sprite_opacity@(s@, 128)
shot(g@, p$)
assert_true(near?(test_pixel(p$, 10, 10), 150, 50, 25), "half of the way there")
sprite_angle@(s@, 45)
shot(g@, p$)
assert_true(near?(test_pixel(p$, 10, 10), 150, 50, 25), "turned as well")
assert_true(near?(test_pixel(p$, 7, 7), 200, 50, 50), "with nothing outside it")
sprite_free@(c@)
sprite_visible@(s@, false)

rem ----- tiles that move --------------------------------------------------------------
game_background@(g@, 0)
m@ = tilemap@(g@, a$, 4, 4, 4, 1)
tilemap_load@(m@, "1,2,3,1")
tilemap_solid@(m@, 1, true)
assert_true(tilemap_animate@(m@, 1, 3, 10) = m@, "it answers the map")
seen$ = ""
together? = true
kept? = true
for i = 1 to 40
  tilemap_animate@(m@, 1, 3, 10)
  shot(g@, p$)
  n$ = named$(test_pixel(p$, 1, 1))
  if right$(seen$, 1) <> n$ then seen$ = seen$ + n$
  if test_pixel(p$, 13, 1) <> test_pixel(p$, 1, 1) then together? = false
  if test_pixel(p$, 5, 1) <> green or test_pixel(p$, 9, 1) <> blue then kept? = false
next
assert_eq(left$(seen$, 6), "rgbrgb", "red, green, blue, and again")
assert_true(together?, "all of one kind together")
assert_true(kept?, "and the others as they are")
assert_int(tilemap_get(m@, 1, 1), 1, "the map says what it said")
sprite_visible@(sprite_angle@(sprite_move@(s@, 2, 2), 0), true)
assert_true(sprite_hitsmap?(s@, m@), "and is solid where it was")
sprite_visible@(s@, false)
tilemap_animate@(m@, 1, 1, 10)
shot(g@, p$)
assert_int(test_pixel(p$, 1, 1), red, "to itself is to stand still")
tilemap_animate@(m@, 3, 1, 30)
seen$ = ""
for i = 1 to 20
  shot(g@, p$)
  n$ = named$(test_pixel(p$, 9, 1))
  if right$(seen$, 1) <> n$ then seen$ = seen$ + n$
next
assert_eq(left$(seen$, 4), "bgrb", "it may go backwards")

rem ----- what is refused --------------------------------------------------------------
on error goto fault
m$ = ""
sprite_camera@(s@, 11, 0)
on error goto 0
assert_true(instr(m$, "the share across must be between -10 and 10") > 0, m$)
on error goto fault
m$ = ""
tilemap_camera@(m@, 0, -11)
on error goto 0
assert_true(instr(m$, "the share down") > 0, m$)
on error goto fault
m$ = ""
sprite_blend@(s@, "glow")
on error goto 0
assert_true(instr(m$, "light") > 0, m$)
on error goto fault
m$ = ""
draw_opacity@(g@, 256)
on error goto 0
assert_true(instr(m$, "between 0 and 255") > 0, m$)
on error goto fault
m$ = ""
tilemap_animate@(m@, 1, 5, 10)
on error goto 0
assert_true(instr(m$, "no tile 5") > 0, m$)
on error goto fault
m$ = ""
tilemap_animate@(m@, 1, 2, 0)
on error goto 0
assert_true(instr(m$, "the tiles a second") > 0, m$)
z = game_clearerror()
tilemap_free@(m@)
tilemap_layer@(tilemap_repeat@(tilemap_camera@(tilemap_animate@(m@, 1, 2, 9), 0, 0), 1), 3)
assert_int(game_error(), 1, "of a map that is gone, nothing")
game_close@(g@)
draw_opacity@(g@, 9)
sprite_blend@(sprite_camera@(s@, 0, 0), "light")
assert_int(game_error(), 1, "nor of a game that is")
kill(a$)
kill(w$)
kill(p$)
end
fault:
m$ = errmsg$()
resume next
sub shot(g@, p$) local ok?
  ok? = game_step?(g@)
  game_save@(g@, p$)
endsub
rem Boxes of all sizes, in two ways: with is what they are drawn with, and under
rem what was drawn before in the same places.
sub boxes(g@, under, over) local i, w, h, x, y
  for i = 0 to 39
    x = (i mod 8) * 7.3 + 0.25 * i - 1
    y = int(i / 8) * 7.7 + 0.35 * (i mod 5)
    w = 0.4 + (i mod 7) * 0.83
    h = 0.3 + (i mod 6) * 0.95
    draw_opacity@(g@, under)
    draw_rect@(g@, x, y, w, h, 16777215)
    draw_opacity@(g@, over)
    draw_rect@(g@, x, y, w, h, 0)
  next
end sub
rem What is neither the background nor the red over it once.
function painted_twice(p$)
  return 2400 - test_count(p$, 200 * 65536, 0) - test_count(p$, 100 * 65536 + 128, 1)
end function
function colour(tile)
  if tile = 1 then return 255
  if tile = 2 then return 65280
  return 16711680
end function
function named$(c)
  if c = 255 then return "r"
  if c = 65280 then return "g"
  if c = 16711680 then return "b"
  return "?"
end function
rem Within one of each: a card and a processor do not round alike.
function near?(c, r, g, b) local r1, g1, b1
  r1 = c mod 256
  g1 = int(c / 256) mod 256
  b1 = int(c / 65536)
  return abs(r1 - r) <= 1 and abs(g1 - g) <= 1 and abs(b1 - b) <= 1
end function
