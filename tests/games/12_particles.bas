rem Particles: where they are, what colour, how many and in which order. What each should be
rem is worked out beside it: nothing here was read off a run.
rem The picture is 4 by 4, white and solid. The dot is 8 across, and solid to half of it.
w$ = "gametest-12-white.png"
p$ = "gametest-12-shot.png"
q$ = "gametest-12-again.png"
h$ = "gametest-12-half.png"
t$ = ""
for i = 1 to 4
  t$ = t$ + "wwww" + chr$(10)
next
test_picture(w$, t$)
red = 255
green = 65280
blue = 16711680
white = 16777215
g@ = game_open@("particles", 60, 40)

rem ----- a burst --------------------------------------------------------------------------
a@ = particles@(g@)
assert_true(ishandle?(a@), game_errmsg$())
assert_eq(particles_count(a@), 0, "none at first")
assert_true(particles_move@(a@, 30, 20) = a@, "it answers the source")
particles_burst@(a@, 25.9)
assert_eq(particles_count(a@), 25, "the whole part, and at once")
shot()
rem All at the place itself: a dot whose centre is white, and nothing 5 pixels away.
assert_int(test_pixel(p$, 30, 20), white, "drawn first, where it was born")
assert_int(test_pixel(p$, 30, 25), 0, "the dot ends at 4 pixels")
assert_int(test_pixel(p$, 35, 20), 0, "to the side too")
wait(0.4)
assert_eq(particles_count(a@), 25, "none lives less than half a second")
wait(0.7)
assert_eq(particles_count(a@), 0, "nor more than one")

rem ----- where one is ----------------------------------------------------------------------
rem Speed 60 to the right and a pull of 40 down: after T seconds it is 60 T to the right and
rem 20 T T down.
b@ = still@(particles@(g@, w$))
particles_angle@(particles_speed@(b@, 60, 60), 0, 0)
particles_pull@(b@, 0, 40)
particles_burst@(particles_move@(b@, 10, 10), 1)
wait(0.5)
shot0()
x = 10 + 60 * age
y = 10 + 20 * age * age
assert_int(test_pixel(p$, int(x), int(y)), white, "speed and pull, at " + str$(age))
assert_int(test_pixel(p$, int(x) - 4, int(y)), 0, "and not behind")
assert_int(test_pixel(p$, int(x), int(y) - 4), 0, "nor above")
rem It is there whatever becomes of its source, and goes on as it was going.
particles_move@(b@, 15, 25)
game_save@(g@, p$)
assert_int(test_pixel(p$, int(x), int(y)), white, "a step that was shown")
age = age + game_delta(g@)
shot0()
x = 60 * age
y = 20 * age * age
assert_int(test_pixel(p$, int(10 + x), int(10 + y)), white, "on its own way")
assert_int(test_pixel(p$, int(15 + x), int(25 + y)), 0, "and not on one from where the source is now")
particles_clear@(b@)
assert_eq(particles_count(b@), 0, "cleared")
rem 90 degrees is down, and -90 up.
particles_pull@(b@, 0, 0)
particles_burst@(particles_angle@(particles_move@(b@, 20, 20), 90, 0), 1)
particles_burst@(particles_angle@(particles_move@(b@, 40, 20), -90, 0), 1)
wait(0.2)
shot0()
assert_int(test_pixel(p$, 20, int(20 + 60 * age)), white, "down")
assert_int(test_pixel(p$, 40, int(20 - 60 * age)), white, "up")
particles_clear@(b@)

rem ----- from the first to the last ------------------------------------------------------------
rem At half of its life each is half way: 100 of 200, and red and blue half of each. The
rem size goes from 1 to 5 times 4 pixels, so 12: 6 to each side of its centre.
particles_speed@(b@, 0, 0)
particles_life@(b@, 1, 1)
particles_opacity@(b@, 255, 255)
particles_tint@(b@, red, blue)
particles_scale@(b@, 1, 5)
particles_burst@(particles_move@(b@, 30, 20), 1)
wait(0.5)
shot0()
half = 255 * age
assert_true(near?(test_pixel(p$, 30, 20), 255 - half, 0, half), "between red and blue")
assert_true(test_pixel(p$, 25, 20) > 0, "5 to the left is in it")
assert_int(test_pixel(p$, 20, 20), 0, "and 10 is not")
rem Changed now, it counts for those born from now on.
particles_tint@(b@, green, green)
shot0()
assert_true(test_pixel(p$, 30, 20) <> green, "the one that lives keeps its colours")
particles_clear@(b@)
particles_scale@(b@, 1, 1)
particles_tint@(b@, white, white)
particles_life@(b@, 2, 2)
particles_opacity@(b@, 200, 0)
particles_burst@(b@, 1)
shot()
assert_true(near?(test_pixel(p$, 30, 20), 200, 200, 200), "the first opacity")
wait(1 - age)
shot0()
o = 200 * (1 - age / 2)
assert_true(near?(test_pixel(p$, 30, 20), o, o, o), "and half way to the last")
particles_clear@(b@)

rem ----- in front of what -----------------------------------------------------------------------
still@(b@)
particles_tint@(b@, red, red)
particles_burst@(b@, 1)
particles_tint@(b@, green, green)
particles_burst@(b@, 1)
shot()
assert_int(test_pixel(p$, 30, 20), green, "of one source the newest is in front")
s@ = sprite_tint@(sprite_move@(sprite@(g@, w$), 30, 20), blue)
shot()
assert_int(test_pixel(p$, 30, 20), blue, "a sprite made after it is in front")
c@ = still@(particles@(g@, w$))
particles_burst@(particles_move@(c@, 30, 20), 1)
shot()
assert_int(test_pixel(p$, 30, 20), white, "and a source made after that")
particles_layer@(c@, -1)
shot()
assert_int(test_pixel(p$, 30, 20), blue, "a lower layer is behind")
particles_layer@(b@, 1)
shot()
assert_int(test_pixel(p$, 30, 20), green, "a higher one in front")
sprite_visible@(s@, false)
particles_clear@(c@)

rem ----- light, the camera, a pause ----------------------------------------------------------------
game_background@(g@, 50)
particles_clear@(b@)
particles_blend@(particles_tint@(b@, 100, 100), "light")
particles_burst@(b@, 2)
shot()
assert_int(test_pixel(p$, 30, 20), 250, "50 and twice 100")
game_background@(g@, 0)
game_camera@(g@, 10, 0)
shot()
assert_int(test_pixel(p$, 20, 20), 200, "it is in the world")
particles_camera@(b@, 0, 0)
shot()
assert_int(test_pixel(p$, 30, 20), 200, "and in the window")
game_camera@(g@, 0, 0)
particles_life@(particles_clear@(b@), 0.2, 0.2)
particles_burst@(b@, 3)
particles_flow@(particles_pause@(b@, true), 600)
wait(0.4)
assert_eq(particles_count(b@), 3, "paused, none dies and none comes")
particles_burst@(b@, 1)
assert_eq(particles_count(b@), 4, "a burst is born")
particles_flow@(particles_pause@(b@, 0), 0)
wait(0.3)
assert_eq(particles_count(b@), 0, "and goes on when the pause ends")

rem ----- a flow -----------------------------------------------------------------------------------
rem So many as the time says, one more or less: it may be on an edge.
particles_life@(b@, 60, 60)
gone = 0
for i = 1 to 90
  particles_flow@(b@, 75)
  ok? = game_step?(g@)
  gone = gone + game_delta(g@)
next
assert_true(abs(particles_count(b@) - int(75 * gone)) <= 1, "75 a second for " + str$(gone) + ": " + str$(particles_count(b@)))
rem Half of the wait for the next one is kept while it stands.
particles_flow@(particles_clear@(b@), 0)
d@ = still@(particles@(g@))
particles_life@(d@, 60, 60)
gone = 0
particles_flow@(d@, 2)
while gone < 0.3
  ok? = game_step?(g@)
  gone = gone + game_delta(g@)
endwhile
particles_flow@(d@, 0)
wait(0.5)
assert_eq(particles_count(d@), 0, "the first comes after half a second, and nothing flows at 0")
particles_flow@(d@, 2)
while particles_count(d@) = 0 and gone < 2
  ok? = game_step?(g@)
  gone = gone + game_delta(g@)
endwhile
assert_true(gone >= 0.5 and gone < 0.61, "0.3 of it had gone by: " + str$(gone))
rem Those of one step have ages of their own: at 600 a second and 60 pixels a second they
rem are a tenth of a pixel apart, a line with no hole from the source on.
particles_free@(d@)
e@ = particles_angle@(particles_speed@(still@(particles@(g@, w$)), 600, 600), 0, 0)
particles_life@(particles_flow@(particles_move@(e@, 0, 20), 600), 0.09, 0.09)
wait(0.3)
shot0()
line = 0
for x = 1 to 50
  if test_pixel(p$, x, 20) = white then line = line + 1
next
assert_eq(line, 50, "a flow has no holes between two steps")
assert_false(ishandle?(particles_free@(e@)), "it is gone")
shot()
assert_int(test_pixel(p$, 20, 20), 0, "and its particles with it")

rem ----- as many as there may be ----------------------------------------------------------------------
particles_life@(b@, 60, 60)
particles_burst@(b@, 60000)
particles_burst@(c@, 1000000000000000)
assert_eq(particles_count(b@), 60000, "one of 60,000")
assert_eq(particles_count(c@), 40000, "a game has 100,000 and no more, and says nothing")
particles_burst@(b@, 1)
assert_eq(particles_count(b@), 60000, "there is no room")
particles_free@(c@)
particles_burst@(b@, 1)
assert_eq(particles_count(b@), 60001, "now there is")
particles_clear@(b@)
assert_int(game_error(), 0, game_errmsg$())

rem ----- the same again ---------------------------------------------------------------------------------
rem The sixth of a source is where it is, whether the five before it found room or not.
game_close@(g@)
for i = 1 to 2
  g@ = game_open@("the sixth", 60, 40)
  f@ = particles_area@(particles_move@(still@(particles@(g@, w$)), 30, 20), 50, 30)
  c@ = particles@(g@)
  if i = 2 then particles_burst@(c@, 100000)
  particles_burst@(f@, 5)
  assert_eq(particles_count(f@), 10 - 5 * i, "five, or no room")
  particles_clear@(c@)
  particles_burst@(particles_clear@(f@), 1)
  ok? = game_step?(g@)
  if i = 1 then game_save@(g@, p$) else game_save@(g@, q$)
  if i = 1 then game_close@(g@)
next
assert_true(test_same?(p$, q$), "the sixth is the sixth")
assert_true(test_count(p$, white, 0) > 0, "and is seen")
rem The first source of a game throws what the first source of another does, and the second not.
game_close@(g@)
assert_false(ishandle?(b@), "they go with the game")
for i = 1 to 2
  g@ = game_open@("again", 60, 40)
  f@ = scatter@()
  ok? = game_step?(g@)
  if i = 1 then game_save@(g@, p$) else game_save@(g@, q$)
  if i = 1 then game_close@(g@)
next
assert_true(test_same?(p$, q$), "the same")
particles_clear@(f@)
f@ = scatter@()
ok? = game_step?(g@)
game_save@(g@, q$)
assert_false(test_same?(p$, q$), "another source, others")
rem A box of 40 by 20 round 30, 20, and a pixel more for the size of each: what is painted
rem over in black was all there is.
particles_clear@(f@)
f@ = particles_area@(particles_move@(particles@(g@, w$), 30, 20), 40, 20)
particles_burst@(particles_scale@(f@, 0.25, 0.25), 30)
shot()
some = 2400 - test_count(p$, 0, 0)
assert_true(some > 20, "there are some: " + str$(some))
particles_burst@(particles_clear@(f@), 300)
draw_fillrect@(g@, 9, 9, 42, 22, 0)
shot()
assert_eq(test_count(p$, 0, 0), 2400, "none is born out of the box")
rem And in each quarter of it, what is not painted over: 300 leave one empty once in 10 ^ 37.
for i = 0 to 3
  particles_burst@(particles_clear@(f@), 300)
  draw_fillrect@(g@, 9, 9 + 11 * (i mod 2), 42, 11, 0)
  draw_fillrect@(g@, 9 + 21 * int(i / 2), 9, 21, 22, 0)
  shot()
  assert_true(test_count(p$, 0, 0) < 2380, "in quarter " + str$(i))
next

rem ----- how they turn, and between least and most ------------------------------------------------
rem Its left half is white, so the white is at 180 degrees while it stands upright.
t$ = ""
for i = 1 to 4
  t$ = t$ + "ww.." + chr$(10)
next
test_picture(h$, t$)
particles_clear@(f@)
k@ = particles_scale@(still@(particles@(g@, h$)), 5, 5)
particles_burst@(particles_move@(k@, 30, 20), 1)
shot()
assert_true(abs(way(30) - 180) < 4, "upright: " + str$(way(30)))
particles_spin@(particles_clear@(k@), 180, 60)
particles_burst@(particles_move@(k@, 15, 20), 1)
particles_burst@(particles_move@(k@, 45, 20), 1)
shot()
first = way(15)
second = way(45)
assert_true(abs(first - second) > 10 and abs(first - 180) > 5 and abs(second - 180) > 5, "each begins at an angle of its own")
gone = age
wait(0.4)
gone = gone + age
shot0()
fast = turned(first, way(15)) / gone
slow = turned(second, way(45)) / gone
assert_true(fast > 48 and fast < 192 and slow > 48 and slow < 192, "clockwise, 60 to 180 a second: " + str$(fast) + ", " + str$(slow))
assert_true(abs(fast - slow) > 12, "and not at one pace")
particles_spin@(particles_clear@(k@), -90, -90)
particles_burst@(particles_move@(k@, 30, 20), 1)
shot()
first = way(30)
gone = age
wait(0.4)
gone = gone + age
shot0()
assert_true(abs(turned(way(30), first) - 90 * gone) < 6, "below 0, the other way")
particles_free@(k@)
rem 200 of them at 20 to 80 a second, and 1000 that are not seen and live 0.2 to 0.6.
k@ = particles_angle@(particles_speed@(still@(particles@(g@, w$)), 80, 20), 0, 0)
particles_burst@(particles_move@(k@, 10, 20), 200)
l@ = particles_scale@(particles_life@(particles@(g@), 0.6, 0.2), 0, 0)
particles_burst@(l@, 1000)
wait(0.4)
left = particles_count(l@)
assert_true(abs(left - 1000 * (0.6 - age) / 0.4) < 80, "at 0.4 half of them live: " + str$(left))
shot0()
assert_int(test_pixel(p$, int(10 + 20 * age) - 4, 20), 0, "none is slower than the least")
assert_true(test_pixel(p$, int(11 + 20 * age), 20) > 0, "some are as slow")
assert_true(test_pixel(p$, int(9 + 80 * age), 20) > 0, "some as fast as the most")
assert_int(test_pixel(p$, int(10 + 80 * age) + 4, 20), 0, "and none faster")
rem Of a flow, too, the most may be written first.
particles_flow@(particles_life@(particles_clear@(l@), 1, 0.01), 100000)
ok? = game_step?(g@)
assert_true(particles_count(l@) > 95000 * game_delta(g@), "nearly all outlive their step")
particles_clear@(particles_flow@(l@, 600))
wait(0.1)
assert_true(particles_count(l@) > 0, "cleared, it flows on")
particles_free@(l@)
rem A quarter of a turn wide round 0: 45 degrees to each side, 18 pixels away.
particles_angle@(particles_speed@(particles_clear@(k@), 45, 45), 0, 90)
particles_burst@(particles_move@(k@, 30, 20), 300)
wait(0.4)
shot0()
for i = -1 to 1 step 2
  assert_true(ring(40 * i) > 0, "as wide as it was told, " + str$(40 * i))
  assert_int(ring(65 * i), 0, "and no wider, " + str$(65 * i))
next
assert_int(ring(180), 0, "nor behind")

rem ----- shade, and the camera down ---------------------------------------------------------------
particles_speed@(particles_clear@(k@), 0, 0)
game_background@(g@, 200)
particles_blend@(particles_tint@(k@, 128, 128), "shade")
particles_burst@(k@, 1)
shot()
assert_true(near?(test_pixel(p$, 30, 20), 100, 0, 0), "200 times 128 of 255")
game_background@(g@, 0)
particles_blend@(particles_tint@(particles_clear@(k@), white, white), "normal")
particles_burst@(k@, 1)
game_camera@(g@, 0, 10)
particles_camera@(k@, 1, 0)
shot()
assert_int(test_pixel(p$, 30, 20), white, "not moved down")
particles_camera@(k@, 1, 1)
shot()
assert_int(test_pixel(p$, 30, 10), white, "with the camera")
game_camera@(g@, 0, 0)
particles_free@(k@)

rem ----- the dot ----------------------------------------------------------------------------------
rem White to half of its radius, and from there evenly to nothing. In the game's own pixels
rem one of 32; in a window of 4 times the game, where a small one is not small, those of 2, 4 and 8.
k@ = still@(particles@(g@))
particles_burst@(particles_move@(particles_scale@(k@, 4, 4), 30, 20), 1)
shot()
assert_true(round?(32, 1), "one of 32")
for size = 1 to 3
  particles_scale@(particles_clear@(k@), 2 ^ size / 8, 2 ^ size / 8)
  particles_burst@(k@, 1)
  shot()
  test_larger@(g@, p$, 4)
  assert_true(round?(2 ^ size, 4), "one of " + str$(2 ^ size) + " in a larger window")
next
particles_free@(k@)

rem ----- lives shorter than a step -----------------------------------------------------------------
rem A step is 1/60, so those that live 0.01 are there for the last 0.01 of it. The others are
rem dead by then: they take no room, whatever they are, and no time.
k@ = particles_life@(particles@(g@), 0.01, 0.01)
particles_flow@(k@, 5000000)
ok? = game_step?(g@)
assert_true(abs(particles_count(k@) - 50000) <= 1, "0.01 of 5,000,000 a second: " + str$(particles_count(k@)))
particles_flow@(k@, 1000000000)
ok? = game_step?(g@)
assert_eq(particles_count(k@), 100000, "as many as there may be")
particles_free@(k@)
rem The first source made is served first, though its layer is in front.
k@ = particles_layer@(particles_life@(particles@(g@), 60, 60), 5)
l@ = particles_life@(particles@(g@), 60, 60)
particles_flow@(k@, 1000000000)
particles_flow@(l@, 1000000000)
ok? = game_step?(g@)
assert_eq(particles_count(k@), 100000, "all to the first")
assert_eq(particles_count(l@), 0, "and none to the second")
particles_flow@(particles_clear@(k@), 0)
particles_flow@(particles_clear@(l@), 0)
particles_burst@(k@, 99990)
particles_flow@(particles_life@(l@, 0.01, 0.01), 6000)
least = 100
for i = 1 to 5
  ok? = game_step?(g@)
  least = min(least, particles_count(l@))
next
assert_eq(least, 10, "60 would live, and there is room for 10")
particles_free@(k@)
particles_free@(l@)
rem A thousand sources of ten million that die at once: a step of all took 3 seconds.
for i = 1 to 1000
  k@ = particles_flow@(particles_life@(particles@(g@), 0.01, 0.01), 1000000000)
next
start = now()
ok? = game_step?(g@)
ok? = game_step?(g@)
took = millisecondsbetween(now(), start)
assert_true(took < 1500, "two steps in " + str$(took) + " ms")

rem ----- mistakes ------------------------------------------------------------------------------------
assert_false(ishandle?(particles@(g@, "nowhere.png")), "no such file")
assert_int(game_clearerror(), 2, "is told as a sprite's")
particles_burst@(pointer@(0), 5)
assert_int(game_clearerror(), 1, "no source")
s@ = sprite@(g@, w$)
particles_burst@(s@, 5)
assert_true(instr(game_errmsg$(), "not a source of particles") > 0, game_errmsg$())
z = game_clearerror()
assert_eq(told$("burst"), "particles_burst@: how many must be 0 or more", "how many")
assert_eq(told$("flow"), "particles_flow@: how many must be 0 or more", "how many a second")
assert_eq(told$("life"), "particles_life@: the least must be between 0.01 and 60", "life")
assert_eq(told$("speed"), "particles_speed@: the most must be between 0 and 10000", "speed")
assert_eq(told$("angle"), "particles_angle@: the width must be between 0 and 360", "angle")
assert_eq(told$("pull"), "particles_pull@: y must be between -10000 and 10000", "pull")
assert_eq(told$("scale"), "particles_scale@: the last must be between 0 and 4096", "16384 of 4")
assert_eq(told$("opacity"), "particles_opacity@: the first must be between 0 and 255", "opacity")
assert_eq(told$("spin"), "particles_spin@: the least must be between -1000000 and 1000000", "spin")
assert_eq(told$("area"), "particles_area@: the width must be between 0 and 1000000", "area")
assert_eq(told$("move"), "particles_move@: x must be between -1000000 and 1000000", "place")
assert_eq(told$("camera"), "particles_camera@: the share down must be between -10 and 10", "share")
assert_eq(told$("blend"), "particles_blend@: a particle is drawn as " + chr$(34) + "normal" + chr$(34) + ", " + chr$(34) + "light" + chr$(34) + " or " + chr$(34) + "shade" + chr$(34), "blend")
game_close@(g@)
kill(w$)
kill(p$)
kill(q$)
kill(h$)
end

rem What is asked wrongly, and what is said of it.
function told$(what$)
  m$ = ""
  on error goto fault
  if what$ = "burst" then particles_burst@(f@, -1)
  if what$ = "flow" then particles_flow@(f@, -0.1)
  if what$ = "life" then particles_life@(f@, 0, 1)
  if what$ = "speed" then particles_speed@(f@, 0, 10001)
  if what$ = "angle" then particles_angle@(f@, 0, 361)
  if what$ = "pull" then particles_pull@(f@, 0, 10001)
  if what$ = "scale" then particles_scale@(f@, 1, 4097)
  if what$ = "opacity" then particles_opacity@(f@, 256, 0)
  if what$ = "spin" then particles_spin@(f@, -1000001, 0)
  if what$ = "area" then particles_area@(f@, -1, 0)
  if what$ = "move" then particles_move@(f@, 1000001, 0)
  if what$ = "camera" then particles_camera@(f@, 0, 11)
  if what$ = "blend" then particles_blend@(f@, "bright")
  on error goto 0
  return m$
end function

rem One that does not move, fade or end soon.
function still@(p@)
  particles_speed@(p@, 0, 0)
  particles_opacity@(p@, 255, 255)
  return particles_life@(p@, 9, 9)
end function

function scatter@() local p@
  p@ = particles_area@(particles_move@(particles@(g@, w$), 30, 20), 50, 30)
  particles_spin@(p@, -90, 90)
  return particles_burst@(p@, 30)
end function

rem One step, and what it showed. shot0() shows and counts the age; both keep the time.
sub shot()
  ok? = game_step?(g@)
  game_save@(g@, p$)
  age = game_delta(g@)
end sub
sub shot0() local d
  ok? = game_step?(g@)
  game_save@(g@, p$)
end sub
rem Steps for so many seconds; age is how long it was by the clock of the game.
sub wait(seconds)
  age = 0
  while age < seconds
    ok? = game_step?(g@)
    age = age + game_delta(g@)
  endwhile
end sub

rem Where the white half of the picture round x, 20 is, in degrees.
function way(x) local i, sx, sy
  sx = 0
  sy = 0
  for i = 0 to 355 step 5
    if test_pixel(p$, int(x + 6 * cos(degtorad(i))), int(20 + 6 * sin(degtorad(i)))) mod 256 > 127 then
      sx = sx + cos(degtorad(i))
      sy = sy + sin(degtorad(i))
    end if
  next
  i = radtodeg(atan2(sy, sx))
  if i < 0 then i = i + 360
  return i
end function

rem How far it is clockwise from one to the other, 0 to 360.
function turned(from_, to_)
  if to_ < from_ then return to_ + 360 - from_
  return to_ - from_
end function

rem What is seen 18 pixels from 30, 20 that way.
function ring(angle)
  return test_pixel(p$, int(30 + 45 * age * cos(degtorad(angle))), int(20 + 45 * age * sin(degtorad(angle))))
end function

rem Whether a dot so wide round 30, 20 is what it should be at each pixel, its box included,
rem in a picture so many times the game.
function round?(size, times) local x, y, r, far, good?
  good? = true
  r = size * times / 2
  for y = -r to r - 1 step max(1, int(r / 8))
    for x = -r to r - 1
      far = sqr((x + 0.5) * (x + 0.5) + (y + 0.5) * (y + 0.5)) / r
      far = 255 * max(0, min(1, 2 * (1 - far)))
      if not near?(test_pixel(p$, 30 * times + x, 20 * times + y), far, far, far) then good? = false
    next
  next
  return good?
end function

rem Within 3 of each part: the age is of the step before.
function near?(c, r, g, b) local r1, g1, b1
  r1 = c mod 256
  g1 = int(c / 256) mod 256
  b1 = int(c / 65536)
  return abs(r1 - r) <= 3 and abs(g1 - g) <= 3 and abs(b1 - b) <= 3
end function
fault:
m$ = errmsg$()
resume next
