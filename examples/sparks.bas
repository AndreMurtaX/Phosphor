rem SPARKS: four small scenes made of particles, with no picture from a file.
rem
rem  1 fireworks, 2 a fire, 3 snow, 4 a fountain; SPACE goes to the next.
rem  Hold the mouse on the fireworks to send up your own, and move it over
rem  the fire to carry it. ESC leaves.
rem
rem  Each scene is a routine that makes its sources and leaves them to
rem  flow. Copy one into a game of yours: it needs g@, the colours it
rem  names and keep@(), which only remembers what to free at the end.

const WIDE = 320
const HIGH = 200
const WHITE = 16777215
const GOLD = 5296383
const ORANGE = 33023
const RED = 1052880
const BLUE = 16754752
const PALE = 16771260
const EARTH = 1514532
const WOOD = 2375258
const STONE = 6312010

g@ = game_open@("Sparks", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
endif
randomize()
kept@ = pdim@()
names$ = "FIREWORKS FIRE SNOW FOUNTAIN"
scene = 1
begin_scene()

while game_step?(g@)
  if key_hit?("escape") then break
  for i = 1 to 4
    if key_hit?(str$(i)) then
      scene = i
      begin_scene()
    endif
  next
  if key_hit?("space") then
    scene = scene mod 4 + 1
    begin_scene()
  endif
  dt = game_delta(g@)
  if scene = 1 then fly_rocket(dt)
  if scene = 2 and mouse_y() > 0 then carry_fire(mouse_x(), mouse_y())
  show()
endwhile
game_close@(g@)
end

sub begin_scene() local p@
  for each p@ in kept@
    particles_free@(p@)
  next
  arr_clear@(kept@)
  if scene = 1 then make_fireworks()
  if scene = 2 then make_fire(WIDE / 2, 158)
  if scene = 3 then make_snow()
  if scene = 4 then make_fountain(WIDE / 2, 160)
endsub

function keep@(p@)
  arr_push@(kept@, p@)
  return p@
endfunction

rem --- fireworks ---
rem A rocket is only a place that rises: its tail is what is seen of it.
sub make_fireworks()
  tail@ = keep@(particles_blend@(particles@(g@), "light"))
  particles_speed@(particles_life@(tail@, 0.3, 0.6), 0, 12)
  particles_scale@(particles_tint@(tail@, GOLD, RED), 0.5, 0.1)
  bang@ = keep@(particles_blend@(particles@(g@), "light"))
  particles_speed@(particles_life@(bang@, 0.8, 1.8), 20, 120)
  particles_scale@(particles_pull@(bang@, 0, 40), 0.65, 0.25)
  rising? = false
  rest = 0.3
endsub

sub fly_rocket(dt) local tint
  if rising? then
    rockety -= 150 * dt
    particles_move@(tail@, rocketx, rockety)
    if rockety <= top then
      rising? = false
      rest = 0.2 + rnd() * 0.6
      particles_flow@(tail@, 0)
      particles_move@(bang@, rocketx, rockety)
      rem A colour of its own for each, and a white heart in the middle.
      tint = val(word$("5296383 16754752 8453888 16744640 8388863", 1 + rnd(5), " "))
      particles_burst@(particles_tint@(bang@, tint, tint), 110)
      particles_burst@(particles_tint@(bang@, WHITE, tint), 40)
    endif
    return
  endif
  rest -= dt
  if rest > 0 and not mouse_down?(1) then return
  rising? = true
  rocketx = 40 + rnd(WIDE - 80)
  top = 30 + rnd(60)
  if mouse_down?(1) then
    rocketx = mouse_x()
    top = min(mouse_y(), HIGH - 40)
  endif
  rockety = HIGH
  particles_flow@(particles_move@(tail@, rocketx, rockety), 120)
endsub

rem --- a fire ---
rem Smoke behind, then a glow on everything near, flames, and embers.
sub make_fire(x, y)
  smoke@ = keep@(particles@(g@))
  particles_speed@(particles_life@(smoke@, 1.8, 3), 14, 26)
  particles_pull@(particles_angle@(smoke@, -90, 40), 6, -8)
  particles_scale@(particles_tint@(smoke@, 5263440, 3158064), 1, 5)
  particles_flow@(particles_opacity@(smoke@, 120, 0), 14)

  glow@ = keep@(particles_blend@(particles@(g@), "light"))
  particles_speed@(particles_life@(glow@, 0.3, 0.6), 0, 6)
  particles_scale@(particles_tint@(glow@, ORANGE, RED), 16, 20)
  particles_flow@(particles_opacity@(glow@, 26, 0), 12)

  flame@ = keep@(particles_blend@(particles@(g@), "light"))
  particles_speed@(particles_life@(flame@, 0.4, 0.9), 15, 45)
  particles_pull@(particles_angle@(flame@, -90, 50), 0, -40)
  particles_scale@(particles_tint@(flame@, ORANGE, RED), 2.2, 0.3)
  particles_flow@(particles_opacity@(particles_area@(flame@, 18, 4), 200, 0), 90)

  ember@ = keep@(particles_blend@(particles@(g@), "light"))
  particles_speed@(particles_life@(ember@, 1, 2), 30, 60)
  particles_pull@(particles_angle@(ember@, -90, 60), 0, -10)
  particles_flow@(particles_scale@(particles_tint@(ember@, GOLD, RED), 0.25, 0.15), 6)
  carry_fire(x, y)
endsub

sub carry_fire(x, y)
  firex = x
  firey = y
  particles_move@(smoke@, x, y - 20)
  particles_move@(glow@, x, y - 10)
  particles_move@(flame@, x, y)
  particles_move@(ember@, x, y - 10)
endsub

rem --- snow ---
rem Far flakes are small and slow. To begin with, some are everywhere at once.
sub make_snow()
  flakes(26, 0.25, 130)
  flakes(48, 0.5, 200)
endsub

sub flakes(speed, size, light) local p@, life
  life = (HIGH + 10) / speed
  p@ = keep@(particles@(g@))
  particles_speed@(particles_life@(p@, life, life), speed, speed)
  particles_scale@(particles_opacity@(p@, light, light), size, size)
  particles_angle@(p@, 80, 20)                    : rem a little wind from the left
  particles_area@(particles_move@(p@, WIDE / 2 - 15, HIGH / 2), WIDE + 60, HIGH)
  particles_burst@(p@, 90)
  particles_area@(particles_move@(p@, WIDE / 2 - 15, -4), WIDE + 60, 0)
  particles_flow@(p@, 180 / life)
endsub

rem --- a fountain ---
sub make_fountain(x, y) local jet@, spray@
  jet@ = keep@(particles_move@(particles@(g@), x, y - 24))
  particles_speed@(particles_life@(jet@, 1.45, 1.55), 120, 140)
  particles_pull@(particles_angle@(jet@, -90, 24), 0, 200)
  particles_scale@(particles_tint@(jet@, WHITE, BLUE), 0.4, 0.7)
  particles_flow@(particles_opacity@(jet@, 230, 120), 260)
  rem What the water throws up where it falls.
  spray@ = keep@(particles_area@(particles_move@(particles@(g@), x, y - 6), 90, 2))
  particles_speed@(particles_life@(spray@, 0.2, 0.5), 10, 35)
  particles_pull@(particles_angle@(spray@, -90, 100), 0, 120)
  particles_flow@(particles_scale@(particles_tint@(spray@, PALE, BLUE), 0.3, 0.2), 160)
endsub

rem --- what stands still, in front of it all ---
sub show() local i
  if scene = 2 then
    draw_fillrect@(g@, 0, 170, WIDE, HIGH - 170, EARTH)
    for i = -1 to 1
      draw_line@(g@, firex - 16, firey + 8 + i, firex + 16, firey + 2 + i, WOOD)
      draw_line@(g@, firex - 16, firey + 2 + i, firex + 16, firey + 8 + i, WOOD)
    next
  endif
  if scene = 3 then draw_fillrect@(g@, 0, HIGH - 14, WIDE, 14, PALE)
  if scene = 4 then
    draw_fillrect@(g@, WIDE / 2 - 3, 136, 6, 26, STONE)
    draw_fillrect@(g@, WIDE / 2 - 62, 158, 124, 8, STONE)
    draw_fillrect@(g@, 0, 166, WIDE, HIGH - 166, EARTH)
  endif
  draw_text@(g@, 6, HIGH - 11, str$(scene) + " " + word$(names$, scene, " "), 8421504)
endsub
