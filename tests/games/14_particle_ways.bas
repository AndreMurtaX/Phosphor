rem Particles, the rest of 12_particles.bas: how they turn and spread, the dot, those that live less
rem than a step, and that each has its own moment. What each should be is worked out beside it.
rem The picture is 4 by 4, white and solid. The dot is 8 across, and solid to half of it.
w$ = "gametest-14-white.png"
p$ = "gametest-14-shot.png"
q$ = "gametest-14-again.png"
h$ = "gametest-14-half.png"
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

rem Of 12 there is none ready, so the next larger is made smaller: smoothly, whatever pictures are.
game_smooth@(g@, false)
k@ = particles_scale@(still@(particles@(g@)), 1.5, 1.5)
particles_burst@(particles_move@(k@, 30, 20), 1)
ok? = game_step?(g@)
game_save@(g@, q$)
game_smooth@(g@, true)
shot()
assert_true(test_same?(p$, q$), "one of 12")
particles_free@(k@)

rem ----- lives shorter than a step -----------------------------------------------------------------
rem A step is 1/60, so those that live 0.01 are there for the last 0.01 of it. The others are
rem dead by then: they take no room, whatever they are, and no time.
k@ = particles_life@(particles@(g@), 0.01, 0.01)
particles_flow@(k@, 5000000)
ok? = game_step?(g@)
least = 5000000 * min(0.01, game_delta(g@))          : rem a step that catches up is shorter
assert_true(abs(particles_count(k@) - least) <= 1, "0.01 of 5,000,000 a second: " + str$(particles_count(k@)))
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

rem ----- to the side, and each at its own moment -------------------------------------------------
rem A pull of 100 across: 50 T T to the right after T seconds.
game_close@(g@)
g@ = game_open@("wide", 200, 40)
k@ = still@(particles@(g@, w$))
particles_burst@(particles_pull@(particles_move@(k@, 20, 20), 100, 0), 1)
wait(1)
shot0()
assert_int(test_pixel(p$, int(20 + 50 * age * age), 20), white, "pulled across")
particles_free@(k@)
rem 7 a second at 100 pixels a second: the k-th is at 100 (T - k / 7), wherever the steps fell.
k@ = particles_speed@(still@(particles@(g@, w$)), 100, 100)
particles_flow@(particles_angle@(particles_move@(k@, 10, 20), 0, 0), 7)
wait(1.4)
shot0()
bad = 0
for i = 1 to int(age * 7)
  x = 10 + 100 * (age - i / 7)
  if test_pixel(p$, int(x), 20) <> white then bad += 1
  if test_pixel(p$, int(x) + 4, 20) <> 0 then bad += 1
  if x > 14 and test_pixel(p$, int(x) - 4, 20) <> 0 then bad += 1
next
assert_eq(bad, 0, "each at its moment")
rem The n-th of a source is the same however many came at a time.
for i = 1 to 2
  game_close@(g@)
  g@ = game_open@("same", 60, 40)
  k@ = particles_area@(particles_move@(still@(particles@(g@, w$)), 30, 20), 50, 30)
  particles_scale@(particles_life@(k@, 60, 60), 0.5, 0.5)
  if i = 1 then particles_burst@(k@, 20)
  while particles_count(k@) < 20
    particles_flow@(k@, min(137, (20 - particles_count(k@)) * 9))
    ok? = game_step?(g@)
  endwhile
  assert_eq(particles_count(k@), 20, "twenty")
  particles_flow@(k@, 0)
  ok? = game_step?(g@)
  if i = 1 then game_save@(g@, p$) else game_save@(g@, q$)
next
assert_true(test_same?(p$, q$), "the n-th is the n-th")
game_close@(g@)
kill(w$)
kill(p$)
kill(q$)
kill(h$)
end

function still@(p@)
  particles_speed@(p@, 0, 0)
  particles_opacity@(p@, 255, 255)
  return particles_life@(p@, 9, 9)
end function

sub shot()
  ok? = game_step?(g@)
  game_save@(g@, p$)
  age = game_delta(g@)
end sub

sub shot0() local d
  ok? = game_step?(g@)
  game_save@(g@, p$)
end sub

sub wait(seconds)
  age = 0
  while age < seconds
    ok? = game_step?(g@)
    age = age + game_delta(g@)
  endwhile
end sub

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

function turned(from_, to_)
  if to_ < from_ then return to_ + 360 - from_
  return to_ - from_
end function

function ring(angle)
  return test_pixel(p$, int(30 + 45 * age * cos(degtorad(angle))), int(20 + 45 * age * sin(degtorad(angle))))
end function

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

function near?(c, r, g, b) local r1, g1, b1
  r1 = c mod 256
  g1 = int(c / 256) mod 256
  b1 = int(c / 65536)
  return abs(r1 - r) <= 3 and abs(g1 - g) <= 3 and abs(b1 - b) <= 3
end function
