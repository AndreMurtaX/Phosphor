rem ===============================================================
rem  SPARKS -- four small scenes made of particles, with no picture
rem            from a file
rem
rem    phosphor examples/sparks.bas
rem
rem  1 fireworks, 2 a fire, 3 snow, 4 a fountain; SPACE, or the lower
rem  button of a pad, goes to the next. Hold the mouse button on the
rem  fireworks to send up your own, and on the fire to carry it.
rem  ESC leaves.
rem
rem  Each scene is a part of its own, between two lines of dashes. Copy
rem  the part into a game of yours: it needs nothing else from here, only
rem  that your game is called g@. What to write in your game is said at
rem  the top of the part. Every scene keeps the list of its sources, and
rem  put_out frees them. docs/libraries/game.md describes every function.
rem ===============================================================

const WIDE = 320
const HIGH = 200
const EARTH = 1514532

g@ = game_open@("Sparks", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
randomize()
names$ = "FIREWORKS FIRE SNOW FOUNTAIN"
sources@ = pdim@()
scene = 1
begin_scene()

while game_step?(g@)
  if key_hit?("escape") then break
  for i = 1 to 4
    if key_hit?(str$(i)) then
      scene = i
      begin_scene()
    end if
  next
  if key_hit?("space") or pad_hit?(1, "south") then
    scene = scene mod 4 + 1
    begin_scene()
  end if
  if scene = 1 then fly_rocket(works@, game_delta(g@))
  if scene = 2 and mouse_down?(1) then
    firex = mouse_x()
    firey = min(mouse_y(), 158)                 : rem lower, the ground would hide it
    carry_fire@(sources@, firex, firey)
  end if
  show()
end while
game_close@(g@)
end

sub begin_scene()
  put_out(sources@)
  firex = WIDE / 2
  firey = 158
  if scene = 1 then
    works@ = make_fireworks@()
    sources@ = works@.sources@
  end if
  if scene = 2 then sources@ = make_fire@(firex, firey)
  if scene = 3 then sources@ = make_snow@()
  if scene = 4 then sources@ = make_fountain@(WIDE / 2, 160)
end sub

rem What is drawn stands in front of every particle.
sub show()
  if scene = 2 then
    draw_fillrect@(g@, 0, 170, WIDE, HIGH - 170, EARTH)
    light_ground(firex, 170, 1 - (158 - firey) / 70)
    draw_fire(firex, firey)
  end if
  if scene = 3 then draw_fillrect@(g@, 0, HIGH - 14, WIDE, 14, 16771260)
  if scene = 4 then
    draw_fillrect@(g@, 0, 166, WIDE, HIGH - 166, EARTH)
    draw_fountain(sources@, WIDE / 2, 160)
  end if
  draw_text@(g@, 6, HIGH - 11, str$(scene) + " " + word$(names$, scene, " "), 8421504)
end sub

rem The glow is behind the ground, so its light on the ground is drawn:
rem lines that are shorter and weaker the nearer they come.
sub light_ground(x, y, strong) local row, part, half
  if strong <= 0 then return
  for row = 0 to 21
    half = 55 * sqr(1 - row * row / 484)
    draw_opacity@(g@, 11 * strong * (1 - row / 22))
    for part = 1 to 8
      draw_line@(g@, x - half * part / 8, y + row, x + half * part / 8, y + row, 33023)
    next
  next
  draw_opacity@(g@, 255)
end sub

rem --- fireworks ----------------------------------------------------
rem Before the loop:   works@ = make_fireworks@()
rem At every step:     fly_rocket(works@, game_delta(g@))
rem A rocket is only a place that rises: its tail is what is seen of it.
rem To end it:         put_out(works@.sources@), and fly_rocket no more
rem With the mouse button held, the rockets go up where the mouse is.
rem They fly in the window, wherever a camera is.
type fireworks
  sources@                                     : rem the tail and the burst
  x, y, top, rest, rising?                     : rem the rocket, and how long until the next
end type

function make_fireworks@() local tail@, bang@
  tail@ = particles_blend@(particles_camera@(particles@(g@), 0, 0), "light")
  particles_speed@(particles_life@(tail@, 0.3, 0.6), 0, 12)
  particles_scale@(particles_tint@(tail@, 5296383, 1052880), 0.5, 0.1)   : rem gold, then red
  bang@ = particles_blend@(particles_camera@(particles@(g@), 0, 0), "light")
  particles_scale@(particles_life@(bang@, 0.8, 1.8), 0.65, 0.25)
  particles_pull@(bang@, 0, 40)
  return fireworks@(arr_push@(arr_push@(pdim@(), tail@), bang@), 0, 0, 0, 0.3)
end function

sub fly_rocket(works@, dt) local tail@, bang@, tint
  tail@ = works@.sources@[1]
  bang@ = works@.sources@[2]
  if works@.rising? then
    works@.y -= game_height(g@) * 0.75 * dt
    particles_move@(tail@, works@.x, works@.y)
    if works@.y <= works@.top then
      works@.rising? = false
      works@.rest = 0.2 + rnd() * 0.6
      particles_flow@(tail@, 0)
      particles_move@(bang@, works@.x, works@.y)
      rem A colour of its own for each, and a white heart: the white ones are slow.
      tint = val(word$("5296383 16754752 8453888 16744640 8388863", 1 + rnd(5), " "))
      particles_speed@(particles_tint@(bang@, tint, tint), 20, 120)
      particles_burst@(bang@, 110)
      particles_speed@(particles_tint@(bang@, 16777215, tint), 0, 35)
      particles_burst@(bang@, 40)
    end if
    return
  end if
  works@.rest -= dt
  if works@.rest > 0 and not mouse_down?(1) then return
  works@.rising? = true
  works@.x = 40 + rnd(game_width(g@) - 80)
  works@.top = game_height(g@) * (0.15 + 0.3 * rnd())
  if mouse_down?(1) then
    works@.x = mouse_x()
    works@.top = min(mouse_y(), game_height(g@) - 40)
  end if
  works@.y = game_height(g@)
  particles_flow@(particles_move@(tail@, works@.x, works@.y), 120)
end sub

rem --- a fire -------------------------------------------------------
rem Before the loop:   fire@ = make_fire@(x, y)
rem At every step:     draw_fire(x, y), for the logs
rem To carry it:       carry_fire@(fire@, x, y)
rem Where game_camera@(g@, cx, cy) was said:  draw_fire(x - cx, y - cy)
rem for the fire is in the world, and what is drawn is in the window.
rem Smoke behind, then a glow around it, flames, and embers.
function make_fire@(x, y) local smoke@, glow@, flame@, ember@, fire@
  smoke@ = particles@(g@)
  particles_speed@(particles_life@(smoke@, 1.8, 3), 14, 26)
  particles_pull@(particles_angle@(smoke@, -90, 40), 6, -8)
  particles_scale@(particles_tint@(smoke@, 5263440, 3158064), 1, 5)      : rem greys
  particles_flow@(particles_opacity@(smoke@, 120, 0), 14)

  glow@ = particles_blend@(particles@(g@), "light")
  particles_speed@(particles_life@(glow@, 0.3, 0.6), 0, 6)
  particles_scale@(particles_tint@(glow@, 33023, 1052880), 16, 20)       : rem orange, then red
  particles_flow@(particles_opacity@(glow@, 26, 0), 12)

  flame@ = particles_blend@(particles@(g@), "light")
  particles_speed@(particles_life@(flame@, 0.4, 0.9), 15, 45)
  particles_pull@(particles_angle@(flame@, -90, 50), 0, -40)
  particles_scale@(particles_tint@(flame@, 33023, 1052880), 2.2, 0.3)
  particles_flow@(particles_opacity@(particles_area@(flame@, 18, 4), 200, 0), 90)

  ember@ = particles_blend@(particles@(g@), "light")
  particles_speed@(particles_life@(ember@, 1, 2), 30, 60)
  particles_pull@(particles_angle@(ember@, -90, 60), 0, -10)
  particles_flow@(particles_scale@(particles_tint@(ember@, 5296383, 1052880), 0.25, 0.15), 6)

  fire@ = arr_push@(arr_push@(pdim@(), smoke@), glow@)
  arr_push@(arr_push@(fire@, flame@), ember@)
  return carry_fire@(fire@, x, y)
end function

function carry_fire@(fire@, x, y)
  particles_move@(fire@[1], x, y - 20)
  particles_move@(fire@[2], x, y - 10)
  particles_move@(fire@[3], x, y)
  particles_move@(fire@[4], x, y - 10)
  return fire@
end function

sub draw_fire(x, y) local i
  for i = -1 to 1
    draw_line@(g@, x - 16, y + 8 + i, x + 16, y + 2 + i, 2375258)
    draw_line@(g@, x - 16, y + 2 + i, x + 16, y + 8 + i, 2375258)
  next
end sub

rem --- snow ---------------------------------------------------------
rem Before the loop:   snow@ = make_snow@()
rem It snows in the window, wherever a camera is.
rem Far flakes are small and slow. To begin with, some are everywhere at once.
function make_snow@()
  return arr_push@(arr_push@(pdim@(), flakes@(26, 0.25, 130)), flakes@(48, 0.5, 200))
end function

function flakes@(speed, size, light) local p@, life, across, down
  across = game_width(g@)
  down = game_height(g@)
  life = (down + 10) / speed
  p@ = particles_camera@(particles@(g@), 0, 0)
  particles_speed@(particles_life@(p@, life, life), speed, speed)
  particles_scale@(particles_opacity@(p@, light, light), size, size)
  particles_angle@(p@, 80, 20)                    : rem a little wind from the left
  particles_area@(particles_move@(p@, across / 2 - 15, down / 2), across + 60, down)
  particles_burst@(p@, 90)
  particles_area@(particles_move@(p@, across / 2 - 15, -4), across + 60, 0)
  return particles_flow@(p@, 180 / life)
end function

rem --- a fountain ---------------------------------------------------
rem Before the loop:   fountain@ = make_fountain@(x, y)
rem At every step:     draw_fountain(fountain@, x, y), for the basin
rem Where game_camera@(g@, cx, cy) was said:  draw_fountain(fountain@, x - cx, y - cy)
rem for the water is in the world, and what is drawn is in the window.
function make_fountain@(x, y) local jet@, spray@
  jet@ = particles_move@(particles@(g@), x, y - 24)
  rem With this speed and this pull a drop is back at the basin after 1.4 seconds.
  particles_speed@(particles_life@(jet@, 1.38, 1.42), 126, 134)
  particles_pull@(particles_angle@(jet@, -90, 24), 0, 200)
  particles_scale@(particles_tint@(jet@, 16777215, 16754752), 0.4, 0.7)  : rem white, then blue
  particles_flow@(particles_opacity@(jet@, 230, 120), 260)
  rem What the water throws up where it falls.
  spray@ = particles_area@(particles_move@(particles@(g@), x, y - 6), 90, 2)
  particles_speed@(particles_life@(spray@, 0.2, 0.5), 10, 35)
  particles_pull@(particles_angle@(spray@, -90, 100), 0, 120)
  particles_scale@(particles_tint@(spray@, 16771260, 16754752), 0.3, 0.2)
  return arr_push@(arr_push@(pdim@(), jet@), spray@)
end function

sub draw_fountain(fountain@, x, y)
  rem 260 drops a second for 1.35 seconds: the first are back, and it splashes.
  if particles_count(fountain@[1]) > 350 then particles_flow@(fountain@[2], 160)
  draw_fillrect@(g@, x - 3, y - 24, 6, 26, 6312010)
  draw_fillrect@(g@, x - 62, y - 2, 124, 8, 6312010)
end sub

rem --- any of them, to end it ---------------------------------------
rem What is written at every step is then not said any more.
sub put_out(all@) local p@
  for each p@ in all@
    particles_free@(p@)
  next
  arr_clear@(all@)
end sub
