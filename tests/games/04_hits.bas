rem Who hits whom, and frames in a picture. Pictures here are 10 by 10 unless said.
a$ = "gametest-04.png"
r$ = "rrrrrrrrrr"
t$ = r$
for i = 2 to 10
  t$ = t$ + chr$(10) + r$
next
test_picture(a$, t$)
g@ = game_open@("h", 60, 60)
a@ = sprite_move@(sprite@(g@, a$), 20, 20)
b@ = sprite_move@(sprite@(g@, a$), 29, 20)
assert_true(sprite_hits?(a@, b@), "one pixel in")
sprite_move@(b@, 30, 20)
assert_false(sprite_hits?(a@, b@), "side by side is not a hit")
sprite_move@(b@, 29, 31)
assert_false(sprite_hits?(a@, b@), "apart downwards")
assert_false(sprite_hits?(a@, a@), "never itself")

rem Turned by 45 degrees its corner reaches 5 * sqr(2) = 7.07.
sprite_move@(b@, 32, 20)
sprite_angle@(b@, 45)
assert_true(sprite_hits?(a@, b@), "the corner reaches: 12 < 5 + 7.07")
sprite_move@(b@, 32.1, 20)
assert_false(sprite_hits?(a@, b@), "12.1 is past it")
sprite_move@(b@, 31, 31)
assert_false(sprite_hits?(a@, b@), "but a turned box has no corner on the diagonal")
sprite_angle@(b@, 0)

rem Scale counts.
sprite_move@(b@, 34, 20)
assert_false(sprite_hits?(a@, b@), "14 apart")
sprite_scale@(b@, 2)
assert_true(sprite_hits?(a@, b@), "until one is twice as big")
sprite_scale@(b@, 1)

rem Smaller shapes about the same centre.
sprite_move@(b@, 27, 20)
sprite_hitbox@(a@, 4, 10)
sprite_hitbox@(b@, 4, 10)
assert_false(sprite_hits?(a@, b@), "narrow boxes: 7 apart, 2 + 2")
sprite_move@(b@, 23, 20)
assert_true(sprite_hits?(a@, b@), "3 apart")
sprite_hitcircle@(a@, 5)
sprite_hitcircle@(b@, 5)
sprite_move@(b@, 27, 27)
assert_true(sprite_hits?(a@, b@), "circles 9.9 apart")
sprite_move@(b@, 27.2, 27.2)
assert_false(sprite_hits?(a@, b@), "10.2 apart, though their boxes meet")
sprite_hitbox@(b@, 10, 10)
assert_true(sprite_hits?(a@, b@), "a circle and a box: its corner is 3.1 away")
assert_true(sprite_hits?(b@, a@), "and the other way round")
sprite_move@(b@, 29, 29)
assert_false(sprite_hits?(a@, b@), "the corner is 5.66 away")

rem By tag, the first in order of creation; a hidden one is not there.
sprite_hitbox@(a@, 10, 10)
sprite_move@(b@, 22, 20)
c@ = sprite_move@(sprite_tag@(sprite_copy@(b@), "coin"), 21, 20)
assert_eq(sprite_tag$(c@), "coin", "its tag")
assert_false(ishandle?(sprite_firsthit@(a@, "wall")), "no wall")
assert_true(sprite_firsthit@(a@, "coin") = c@, "the coin")
sprite_tag@(b@, "coin")
assert_true(sprite_firsthit@(a@, "coin") = b@, "the older one first")
sprite_visible@(b@, false)
assert_true(sprite_firsthit@(a@, "coin") = c@, "a hidden one hits nothing")
assert_false(sprite_hits?(a@, b@), "either way")
sprite_free@(c@)
assert_false(ishandle?(sprite_firsthit@(a@, "coin")), "none left")

rem Frames: 5 by 2, so four, and rows after columns.
s@ = sprite_frames@(sprite@(g@, a$), 5, 2)
assert_int(sprite_frame(s@), 1, "the first")
assert_eq(sprite_width(s@), 5, "a frame's width")
assert_eq(sprite_height(s@), 2, "a frame's height")
sprite_frame@(s@, 10)
assert_int(sprite_frame(s@), 10, "two columns, five rows: ten of them")
on error goto fault
m$ = ""
sprite_frame@(s@, 11)
on error goto 0
assert_eq(m$, "sprite_frame@: there is no frame 11: this sprite has 10", "and no more")

rem Playing: to its end and stops there; round and round; and asked twice it goes on.
sprite_play@(s@, 2, 4, 1000, false)
assert_true(sprite_playing?(s@), "it plays")
assert_int(sprite_frame(s@), 2, "from its first frame")
ok? = game_step?(g@)
assert_int(sprite_frame(s@), 4, "17 frames later it is at the last")
assert_false(sprite_playing?(s@), "and has stopped")
sprite_play@(s@, 1, 2, 10, true)
n = 0
for i = 1 to 15
  ok? = game_step?(g@)
  sprite_play@(s@, 1, 2, 10, true)
  if sprite_frame(s@) = 2 then n = n + 1
next
assert_true(n >= 4 and n <= 11, "said at every step, it still moves on")
assert_true(sprite_playing?(s@), "a loop does not end")
sprite_stop@(s@)
assert_false(sprite_playing?(s@), "until it is stopped")

rem One that plays once begins again when it is asked after its end.
sprite_play@(s@, 2, 4, 1000, false)
ok? = game_step?(g@)
assert_int(sprite_frame(s@), 4, "at its end")
sprite_play@(s@, 2, 4, 1000, false)
assert_int(sprite_frame(s@), 2, "and at its beginning")

rem 60 images a second are one for each step: the image is the one its time asks for. A
rem step is a sixtieth to the last bit or nearly, and nearly is not one image less.
sprite_play@(s@, 1, 4, 60, true)
n = 0
t = 0
for i = 1 to 60
  ok? = game_step?(g@)
  t = t + game_delta(g@)
  if sprite_frame(s@) <> int(t * 60 + 0.01) mod 4 + 1 then n = n + 1
next
assert_int(n, 0, "every image in its time")

rem Edges that only touch, turned by whole quarters: the squares are where they were.
rem s1 reaches from 45 to 55 across, s2 from 55 to 65.
test_picture(a$, sq$())
s1@ = sprite_move@(sprite@(g@, a$), 50, 50)
s2@ = sprite_copy@(s1@)
for angle = -720 to 720 step 90
  sprite_angle@(s1@, angle)
  sprite_angle@(s2@, angle)
  n = 0
  for y = -9 to 9
    sprite_move@(s2@, 60, 50 + y)
    if sprite_hits?(s1@, s2@) then n = n + 1
    sprite_move@(s2@, 59.99, 50 + y)
    if not sprite_hits?(s1@, s2@) then n = n + 1
  next
  assert_int(n, 0, "side by side, turned by " + str$(angle))
next
rem At 45 degrees the half diagonal is 7.0711: corners meet at 14.1421 and sides at 10.
sprite_angle@(s1@, 45)
sprite_angle@(s2@, 45)
d = 10 * sqr(0.5)
sprite_move@(s2@, 50 + d, 50 + d)
assert_false(sprite_hits?(s1@, s2@), "side to side, both at 45")
sprite_move@(s2@, 50 + d - 0.001, 50 + d - 0.001)
assert_true(sprite_hits?(s1@, s2@), "and a thousandth in")
sprite_hitcircle@(s1@, 5)
sprite_hitcircle@(s2@, 5)
sprite_move@(s2@, 56, 58)
assert_false(sprite_hits?(s1@, s2@), "circles 6 and 8 away are 10 away")
rem A circle beside a box, for a hundred radii that are no whole numbers.
sprite_hitbox@(sprite_angle@(s2@, 0), 20, 10)
sprite_move@(s2@, 0, 0)
n = 0
for i = 1 to 100
  sprite_hitcircle@(s1@, i / 10)
  sprite_move@(s1@, 10 + i / 10, 0)
  if sprite_hits?(s1@, s2@) then n = n + 1
  sprite_move@(s1@, 10 + i / 10 - 0.000001, 0)
  if not sprite_hits?(s1@, s2@) then n = n + 1
  sprite_move@(s1@, 0, -5 - i / 10)
  if sprite_hits?(s1@, s2@) then n = n + 1
next
assert_int(n, 0, "touching is no hit, and a millionth in is one")
sprite_free@(s1@)
sprite_free@(s2@)

rem Many come and go; the ones that stay keep their order.
k@ = pdim@(200)
for i = 1 to 200
  k@[i] = sprite_tag@(sprite_move@(sprite_copy@(a@), 20, 20), "k" + str$(i))
next
for i = 1 to 200
  if i mod 7 <> 0 then sprite_free@(k@[i])
next
ok? = game_step?(g@)
assert_true(sprite_firsthit@(a@, "k7") = k@[7], "k7 stayed")
assert_true(sprite_firsthit@(a@, "k196") = k@[196], "k196 stayed")
assert_false(ishandle?(sprite_firsthit@(a@, "k8")), "k8 went")
game_close@(g@)
assert_false(ishandle?(k@[7]), "all gone with the game")

rem Closing takes time by the sprite: 100,000 took 3 s when each looked for its place.
g@ = game_open@("many", 100, 80)
s@ = sprite@(g@, a$)
for i = 1 to 100000
  sprite_copy@(s@)
next
t = gettime()
game_close@(g@)
t = (gettime() - t) * 86400
assert_true(t < 1, "100,000 sprites close in less than a second: " + str$(t))

rem With no card a step takes the time its drawings take, and the time limit counts it.
rem One that alone is surely too long is not begun: 16,380 by 16,380, turned, is 4.8 s.
sub timed(limit) local ok?
  m$ = ""
  test_limit(limit)
  t = gettime()
  on error goto fault
  ok? = game_step?(g@)
  on error goto 0
  t = (gettime() - t) * 86400
  test_limit(20000)
endsub
g@ = game_open@("large", 100, 80)
s@ = sprite_move@(sprite@(g@, a$), 50, 40)
sprite_angle@(sprite_scale@(s@, 1638), 30)
timed(1000)
assert_true(instr(m$, "game_step?: that would take") = 1, "one too large is refused: " + m$)
assert_true(t < 1, "and not begun: " + str$(t) + " s")
game_close@(g@)

rem The rest is stopped by the clock, asked before each drawing that is large: turned and
rem mirrored sprites, slanted lines, and full circles larger than the game.
sub stopped(kind, why$) local s@, i
  g@ = game_open@("large", 3000, 2000)
  s@ = sprite_visible@(sprite_move@(sprite@(g@, a$), 1500, 1000), kind <= 2)
  sprite_scale@(s@, 400)
  if kind = 1 then sprite_angle@(s@, 30)
  if kind = 2 then sprite_flip@(s@, true, false)
  for i = 1 to 400
    if kind <= 2 then sprite_copy@(s@)
  next
  for i = 1 to 60000
    if kind = 3 then draw_line@(g@, 0, 0, 2999, 1999, 255)
    if kind = 4 and i <= 60 then draw_fillcircle@(g@, 500, 400, 16384, 255)
  next
  timed(500)
  assert_true(instr(m$, "game_step?: ") = 1, why$ + " are stopped: " + m$)
  assert_true(t < 2.5, why$ + ", soon after half a second: " + str$(t))
  game_close@(g@)
endsub
stopped(1, "turned")
stopped(2, "mirrored")
stopped(3, "lines")
stopped(4, "circles")
rem What a step paints is the window: a game of one pixel that fills the screen paints the
rem whole of it with each letter, 3,000 of them for most of a minute.
g@ = game_open@("small", 1, 1)
game_fullscreen@(g@, true)
ok? = game_step?(g@)
for i = 1 to 3000
  draw_text@(g@, 0, 0, "H", 255)
next
timed(300)
assert_true(instr(m$, "game_step?: ") = 1, "a small game on the whole screen is stopped: " + m$)
assert_true(t < 2, "soon after its time: " + str$(t))
game_close@(g@)
rem And a circle of 28 million pixels in a window that has less than one is no work.
g@ = game_open@("wide", 8000, 6000)
draw_fillcircle@(g@, 4000, 3000, 3000, 255)
timed(400)
assert_eq(m$, "", "a circle larger than the window has time")
game_close@(g@)
rem A save is drawn at the size of the game, whatever the window's.
g@ = game_open@("saved", 5000, 4000)
for i = 1 to 60
  draw_fillcircle@(g@, 2500, 2000, 4000, 255)
next
ok? = game_step?(g@)
m$ = ""
test_limit(2000)
t = gettime()
on error goto fault
game_save@(g@, "gametest-04-large.png")
on error goto 0
t = (gettime() - t) * 86400
test_limit(20000)
assert_true(instr(m$, "game_save@: ") = 1, "a save is stopped: " + m$)
assert_true(t < 5, "soon after two seconds: " + str$(t))
game_close@(g@)

rem A long thin one turns in a box as wide as it is high, and that is what is drawn.
t$ = ""
for i = 1 to 2000
  t$ = t$ + "r"
next
test_picture("gametest-04-thin.png", t$)
g@ = game_open@("thin", 640, 480)
s@ = sprite_angle@(sprite_move@(sprite@(g@, "gametest-04-thin.png"), 320, 240), 45)
for i = 1 to 3000
  sprite_copy@(s@)
next
timed(300)
assert_true(instr(m$, "game_step?: ") = 1, "beams: " + m$)
assert_true(t < 0.7, "beams, soon: " + str$(t))
game_close@(g@)
kill("gametest-04-thin.png")

rem Nothing that has time is refused. A hundred thousand small ones are some 15 ms, and a
rem sprite upside down costs little more than one that is not.
g@ = game_open@("dots", 640, 480)
for i = 1 to 100000
  draw_fillrect@(g@, i mod 640, i mod 480, 2, 2, 255)
next
timed(400)
assert_eq(m$, "", "100,000 small boxes in 400 ms: they take " + str$(t))
s@ = sprite_move@(sprite_scale@(sprite@(g@, a$), 100), 320, 240)
sprite_angle@(s@, 180)
for i = 1 to 60
  sprite_copy@(s@)
next
timed(20000)
i = int(t * 1000) * 2 + 100
timed(i)
assert_eq(m$, "", "upside down, in twice the time they take: " + str$(i) + " ms")
game_close@(g@)

rem A drawing that takes a moment may be saved: slanted lines are long, and not wide.
g@ = game_open@("plot", 3000, 2000)
for i = 1 to 2500
  draw_line@(g@, 0, i / 5, 2999, 1999 - i / 5, 255)
next
m$ = ""
on error goto fault
ok? = game_step?(g@)
game_save@(g@, "gametest-04-plot.png")
on error goto 0
assert_eq(m$, "", "2,500 lines are shown and saved")
kill("gametest-04-plot.png")
game_close@(g@)

kill(a$)
end
function sq$() local i, t$
  t$ = ""
  for i = 1 to 10
    t$ = t$ + "rrrrrrrrrr" + chr$(10)
  next
  return t$
endfunction
fault:
m$ = errmsg$()
resume next
