rem ===============================================================
rem  FACTORY -- a platform game: a robot takes every battery, and
rem  the door opens
rem
rem    phosphor examples/factory.bas
rem
rem  The arrows, or W A S D, walk and climb; SPACE jumps. On a pad: the
rem  stick and the lower button. Jump on a beetle to stop it; touch it
rem  in any other way, or fall on something sharp or green, and it costs
rem  a heart. ESC leaves.
rem
rem  What it shows: ladders, lifts, beetles that turn at an edge, two
rem  levels read from CSV files, and a camera that goes both ways.
rem  The levels say where everything is: a battery in the map is tile
rem  13, a beetle 14, and so on, below. The pictures, the sounds and
rem  the levels are in the folder factory, beside this program;
rem  docs/libraries/game.md describes every function.
rem ===============================================================

const WIDE = 320
const HIGH = 240
const TILE = 16
const LEVELS = 2
const WHITE = 16777215
const NIGHT = 2891284
const YELLOW = 3983615
const RED = 7232255
const WALK = 95                              : rem pixels a second
const CLIMB = 70
const JUMP = 262
const GRAVITY = 640

rem The tiles a program has to know.
const LADDER = 4
const SPIKES = 5
const ACID = 6
const DOOR = 9                               : rem 9 above 10, and 11 above 12 once open
const FIRST_THING = 13                       : rem battery, beetle, heart, lift, robot

rem What moves by itself: a beetle or a lift.
type thing
  pic@, way, squashed, x
end type
type spark
  x, y, vx, vy, life, tint
end type

g@ = game_open@("Factory", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, NIGHT)
game_smooth@(g@, false)                      : rem square pixels, however large the window
robot@ = sprite_layer@(sprite_frames@(sprite@(g@, "factory/robot.png"), 16, 20), 2)
sprite_hitbox@(robot@, 10, 20)
beetle@ = sprite_visible@(sprite_frames@(sprite@(g@, "factory/beetle.png"), 16, 16), false)
sprite_hitbox@(beetle@, 12, 12)
battery@ = sprite_visible@(sprite@(g@, "factory/battery.png"), false)
heart@ = sprite_visible@(sprite@(g@, "factory/heart.png"), false)
lift@ = sprite_visible@(sprite_scale@(sprite@(g@, "factory/lift.png"), 2), false)
if game_error() <> 0 then
  println game_errmsg$()
  end
end if
rem After the check above: with no loudspeaker the game is still a game.
jump_sound@ = sound@(g@, "factory/jump.wav")
battery_sound@ = sound@(g@, "factory/battery.wav")
stomp_sound@ = sound@(g@, "factory/stomp.wav")
hurt_sound@ = sound@(g@, "factory/hurt.wav")
heart_sound@ = sound@(g@, "factory/heart.wav")
door_sound@ = sound@(g@, "factory/door.wav")
music_volume@(g@, 30)
music_play@(g@, "factory/tune.ogg", true)

beetles@ = pdim@()
lifts@ = pdim@()
sparks@ = pdim@()
randomize()                                  : rem or every game would be the same one
begin_game()

while game_step?(g@)
  if key_hit?("esc") then break
  read_keys()
  play(game_delta(g@))
  show(game_delta(g@))
end while
game_close@(g@)
end

sub begin_game()
  level = 1
  hearts = 3
  score = 0
  mode$ = "play"
  load_level()
end sub

rem --- a level: the map, and the things its numbers stand for ---
sub load_level() local text$, line$, column, row, n
  text$ = file_readalltext$(game_folder$() + "factory/level" + str$(level) + ".csv")
  if text$ = "" then stop_with("level" + str$(level) + ".csv", "it is empty, or not there")
  clear_level()
  game_clearerror()                          : rem a sound that failed is no fault of the map
  line$ = word$(text$, 1, chr$(10))
  rows = 0
  while word$(text$, rows + 1, chr$(10)) <> ""
    rows += 1
  end while
  columns = 0
  while word$(line$, columns + 1, ",") <> ""
    columns += 1
  end while
  rem The first map made is the one at the back: the wall far behind.
  wall@ = tilemap@(g@, "factory/tiles.png", TILE, TILE, 60, 24)
  tilemap_load@(wall@, file_readalltext$(game_folder$() + "factory/wall.csv"))
  if game_error() <> 0 then stop_with("wall.csv", game_errmsg$())
  map@ = tilemap@(g@, "factory/tiles.png", TILE, TILE, columns, rows)
  tilemap_load@(map@, text$)
  if game_error() <> 0 then stop_with("level" + str$(level) + ".csv", game_errmsg$())
  for n = 1 to 3
    tilemap_solid@(map@, n, true)
  next
  tilemap_solid@(map@, 8, true)              : rem crates
  for row = 1 to rows
    for column = 1 to columns
      n = tilemap_get(map@, column, row)
      if n = DOOR then
        doorx = column
        doory = row
      end if
      if n >= FIRST_THING then
        tilemap_set@(map@, column, row, 0)
        put(n, (column - 0.5) * TILE, (row - 0.5) * TILE)
      end if
    next
  next
  rise = 0
  climbing? = false
  camx = -1
  said = 0
end sub

sub stop_with(file$, why$)
  println file$ + ": " + why$
  game_close@(g@)
  end
end sub

sub clear_level() local t@, s@
  for each t@ in beetles@
    record_free(t@)
  next
  for each t@ in lifts@
    record_free(t@)
  next
  arr_clear@(beetles@)
  arr_clear@(lifts@)
  for each s@ in sprites_of_level@()
    sprite_free@(s@)
  next
  arr_clear@(placed@)
  if ishandle?(map@) then tilemap_free@(map@)
  if ishandle?(wall@) then tilemap_free@(wall@)
  batteries = 0
end sub

rem Every sprite the level made, to free them with it.
function sprites_of_level@()
  if not ishandle?(placed@) then placed@ = pdim@()
  return placed@
end function

function place@(model@, x, y, what$) local s@
  s@ = sprite_visible@(sprite_copy@(model@), true)
  arr_push@(sprites_of_level@(), s@)
  return sprite_tag@(sprite_move@(s@, x, y), what$)
end function

sub put(n, x, y) local t@
  if n = 13 then
    place@(battery@, x, y, "battery")
    batteries += 1
  elseif n = 14 then
    t@ = thing@()
    t@.pic@ = sprite_play@(place@(beetle@, x, y, ""), 1, 2, 6, true)
    t@.way = -1
    arr_push@(beetles@, t@)
  elseif n = 15 then
    place@(heart@, x, y, "heart")
  elseif n = 16 then
    t@ = thing@()
    rem The picture is twice a tile, and its deck is 8 above its middle.
    t@.pic@ = place@(lift@, x, y + 8, "")
    t@.way = 1
    arr_push@(lifts@, t@)
  elseif n = 17 then
    sprite_move@(robot@, x, y - 2)
    safex = x
    safey = y - 2
  end if
end sub

rem --- what the player asks for ---
sub read_keys() local x, y
  x = pad_axis(1, "leftx")
  y = pad_axis(1, "lefty")
  gox = pressed(key_down?("right") or key_down?("d") or pad_down?(1, "right") or x > 0.4)
  gox -= pressed(key_down?("left") or key_down?("a") or pad_down?(1, "left") or x < -0.4)
  goy = pressed(key_down?("down") or key_down?("s") or pad_down?(1, "down") or y > 0.5)
  goy -= pressed(key_down?("up") or key_down?("w") or pad_down?(1, "up") or y < -0.5)
  jump? = key_hit?("space") or pad_hit?(1, "south")
  held? = key_down?("space") or pad_down?(1, "south")
end sub

function pressed(yes?)
  if yes? then return 1
  return 0
end function

rem --- one step ---
sub play(dt)
  if mode$ <> "play" then
    pause_ -= dt
    if pause_ > 0 then return
    if mode$ = "open" then
      level += 1
      if level > LEVELS then
        mode$ = "won"
      else
        mode$ = "play"
        load_level()
      end if
    elseif jump? then
      begin_game()
    end if
    return
  end if
  move_lifts(dt)
  if climbing? then climb(dt) else walk(dt)
  animate()
  move_beetles(dt)
  touch(dt)
end sub

rem Moves pixel by pixel and stops at what is solid, so that it touches
rem and never enters. Answers whether something stopped it.
function blocked?(s@, dx, dy) local way, part
  way = max(abs(dx), abs(dy))
  while way > 0
    part = min(1, way)
    sprite_moveby@(s@, sgn(dx) * part, sgn(dy) * part)
    if sprite_hitsmap?(s@, map@) then
      sprite_moveby@(s@, -sgn(dx) * part, -sgn(dy) * part)
      return true
    end if
    way -= part
  end while
  return false
end function

function tile_at(x, y)
  return tilemap_get(map@, int(x / TILE) + 1, int(y / TILE) + 1)
end function

function feet()
  return sprite_y(robot@) + 10
end function

sub walk(dt) local x, fell?, top, y
  x = sprite_x(robot@)
  if goy < 0 and tile_at(x, feet() - 2) = LADDER or goy > 0 and tile_at(x, feet() + 2) = LADDER then
    climbing? = true
    rise = 0
    sprite_move@(robot@, (int(x / TILE) + 0.5) * TILE, sprite_y(robot@) + goy)
    return
  end if
  if gox <> 0 then
    blocked?(robot@, gox * WALK * dt, 0)
    sprite_flip@(robot@, gox < 0, false)
  end if

  rem A jump asked for a moment too early or too late is still a jump.
  grounded -= dt
  asked -= dt
  if jump? then asked = 0.12
  if asked > 0 and grounded > 0 then
    leap(JUMP)
    sound_play@(jump_sound@, 50, 0)
  end if
  rem Let go early, and it is a small one.
  if rise < -90 and hop? and not held? then rise = -90

  rise = min(330, rise + GRAVITY * dt)
  if rise < 0 then
    if blocked?(robot@, 0, rise * dt) then rise = 0
    return
  end if
  top = feet()
  fell? = not blocked?(robot@, 0, rise * dt)
  y = floor_under(top)
  if y > 0 then
    sprite_move@(robot@, sprite_x(robot@), y - 10)
    fell? = false
  end if
  if not fell? then
    if rise > 200 then dust(sprite_x(robot@), feet())
    rise = 0
    hop? = false
    grounded = 0.08
    remember()
  end if
end sub

rem The top of a ladder and the deck of a lift hold who comes from above
rem and nobody else. top is where the feet were before this step.
function floor_under(top) local t@, deck, row
  for each t@ in lifts@
    deck = sprite_y(t@.pic@) - 8
    if abs(sprite_x(robot@) - sprite_x(t@.pic@)) < 20 and top <= deck + 2 and feet() >= deck then
      blocked?(robot@, sprite_x(t@.pic@) - t@.x, 0)
      return deck
    end if
  next
  row = int(feet() / TILE)
  if tile_at(sprite_x(robot@), feet()) = LADDER and tile_at(sprite_x(robot@), row * TILE - 1) <> LADDER then
    if top <= row * TILE + 1 then return row * TILE
  end if
  return 0
end function

sub leap(speed)
  rise = -speed
  asked = 0
  grounded = 0
  hop? = speed = JUMP
end sub

rem The last place with firm ground at both sides is where a fall begins again.
sub remember() local x
  x = sprite_x(robot@)
  if firm?(x - 14) and firm?(x + 14) then
    safex = x
    safey = sprite_y(robot@)
  end if
end sub

function firm?(x) local n
  n = tile_at(x, feet() + 4)
  return (n >= 1 and n <= 3 or n = 8) and tile_at(x, feet() - 4) <> SPIKES
end function

sub climb(dt) local x, row
  x = sprite_x(robot@)
  if jump? then
    climbing? = false
    leap(JUMP * 0.7)
    return
  end if
  if blocked?(robot@, 0, goy * CLIMB * dt) and goy > 0 then climbing? = false
  if tile_at(x, feet() - 1) <> LADDER then
    climbing? = false
    rem Over the top: the feet on the last rung.
    row = int((feet() - 1) / TILE) + 1
    if goy < 0 then sprite_move@(robot@, x, row * TILE - 10)
  end if
  rem To one side it lets go, where there is room.
  if gox <> 0 and goy = 0 then climbing? = false
end sub

sub animate()
  if climbing? then
    if goy <> 0 then sprite_play@(robot@, 5, 6, 8, true) else sprite_stop@(robot@)
  elseif grounded <= 0 then
    sprite_frame@(robot@, 4)
  elseif gox <> 0 then
    sprite_play@(robot@, 2, 3, 9, true)
  else
    sprite_frame@(robot@, 1)
  end if
end sub

sub move_lifts(dt) local t@, x, y
  for each t@ in lifts@
    x = sprite_x(t@.pic@)
    y = sprite_y(t@.pic@) - 8
    t@.x = x
    if solid?(tile_at(x + t@.way * 18, y)) then t@.way = -t@.way
    sprite_moveby@(t@.pic@, t@.way * 45 * dt, 0)
  next
end sub

function solid?(n)
  return n >= 1 and n <= 3 or n = 8
end function

sub move_beetles(dt) local t@, x, y
  for each t@ in beetles@
    if t@.squashed > 0 then
      t@.squashed -= dt
      if t@.squashed <= 0 then
        sprite_visible@(t@.pic@, false)
        arr_removeitem@(beetles@, t@)
        record_free(t@)
      end if
    else
      x = sprite_x(t@.pic@)
      y = sprite_y(t@.pic@)
      rem It turns at a wall, at an edge and at spikes.
      if solid?(tile_at(x + t@.way * 9, y)) or not walkable?(x + t@.way * 9, y) then t@.way = -t@.way
      sprite_moveby@(t@.pic@, t@.way * 28 * dt, 0)
      sprite_flip@(t@.pic@, t@.way < 0, false)
    end if
  next
end sub

function walkable?(x, y) local n
  n = tile_at(x, y + TILE)
  return (solid?(n) or n = LADDER) and tile_at(x, y) <> SPIKES
end function

rem --- who the robot touches ---
sub touch(dt) local t@, s@, n, x
  x = sprite_x(robot@)
  s@ = sprite_firsthit@(robot@, "battery")
  if ishandle?(s@) then
    burst(sprite_x(s@), sprite_y(s@), 9498704)
    sprite_visible@(s@, false)
    sound_play@(battery_sound@, 60, 0)
    score += 10
    batteries -= 1
    if batteries = 0 then open_door()
  end if
  s@ = sprite_firsthit@(robot@, "heart")
  if ishandle?(s@) then
    sprite_visible@(s@, false)
    sound_play@(heart_sound@)
    hearts = min(5, hearts + 1)
  end if

  hurt_for = max(0, hurt_for - dt)
  for each t@ in beetles@
    if t@.squashed = 0 and sprite_hits?(robot@, t@.pic@) then
      if rise > 0 and feet() < sprite_y(t@.pic@) + 4 then
        t@.squashed = 0.5
        sprite_frame@(t@.pic@, 3)
        leap(190)
        score += 25
        sound_play@(stomp_sound@)
      elseif hurt_for = 0 then
        lose_heart()
        climbing? = false
        leap(150)
      end if
    end if
  next
  if mode$ <> "play" then return

  n = tile_at(x, feet() - 3)
  if n = SPIKES or n = ACID or n = ACID + 1 or sprite_y(robot@) > rows * TILE then
    if n = ACID or n = ACID + 1 then burst(x, feet(), 5942831)
    lose_heart()
    sprite_move@(robot@, safex, safey)
    rise = 0
  end if

  if batteries = 0 and abs(x - (doorx - 0.5) * TILE) < 6 and abs(feet() - (doory + 1) * TILE) < 6 then
    mode$ = "open"
    pause_ = 1.5
    score += 100
    sound_play@(door_sound@)
  end if
end sub

sub open_door()
  tilemap_set@(map@, doorx, doory, DOOR + 2)
  tilemap_set@(map@, doorx, doory + 1, DOOR + 3)
  sound_play@(heart_sound@)
  said = 3
end sub

sub lose_heart()
  hearts -= 1
  hurt_for = 1.5
  sound_play@(hurt_sound@)
  if hearts = 0 then
    mode$ = "over"
    pause_ = 0.6
    burst(sprite_x(robot@), sprite_y(robot@), YELLOW)
  end if
end sub

sub burst(x, y, tint) local i
  for i = 1 to 12
    fly(x, y, rnd(160) - 80, rnd(140) - 120, tint)
  next
end sub

sub dust(x, y) local i
  for i = 1 to 5
    fly(x, y - 1, rnd(80) - 40, -rnd(30), 12107208)
  next
end sub

sub fly(x, y, vx, vy, tint) local s@
  s@ = spark@()
  s@.x = x
  s@.y = y
  s@.vx = vx
  s@.vy = vy
  s@.life = 0.3 + rnd(30) / 100
  s@.tint = tint
  arr_push@(sparks@, s@)
end sub

rem --- the camera, and what is written over the game ---
sub show(dt) local x, y, i, s@
  x = max(0, min(columns * TILE - WIDE, sprite_x(robot@) - WIDE / 2))
  y = max(0, min(rows * TILE - HIGH, sprite_y(robot@) - HIGH / 2))
  if camx < 0 then
    camx = x
    camy = y
  end if
  rem It comes a part of the way at each step, and so it is never sudden.
  camx += (x - camx) * min(1, 8 * dt)
  camy += (y - camy) * min(1, 6 * dt)
  game_camera@(g@, int(camx), int(camy))

  rem Drawings are of the window and not of the world.
  for each s@ in sparks@
    s@.life -= dt
    s@.vy += 300 * dt
    s@.x += s@.vx * dt
    s@.y += s@.vy * dt
    draw_fillrect@(g@, int(s@.x - camx), int(s@.y - camy), 2, 2, s@.tint)
    if s@.life <= 0 then
      arr_removeitem@(sparks@, s@)
      record_free(s@)
    end if
  next

  rem After a blow it blinks, and nothing hurts it. It is seen through and
  rem not hidden, for what is hidden touches nothing: not even the floor.
  if mode$ = "over" or int(hurt_for * 12) mod 2 = 1 then
    sprite_opacity@(robot@, 0)
  else
    sprite_opacity@(robot@, 255)
  end if
  draw_fillrect@(g@, 0, 0, WIDE, 16, NIGHT)
  for i = 1 to hearts
    draw_fillrect@(g@, i * 11 - 6, 5, 8, 6, RED)
  next
  draw_text@(g@, 88, 4, "BATTERIES " + str$(batteries), YELLOW)
  draw_text@(g@, 224, 4, "SCORE " + str$(score), WHITE)
  said = max(0, said - dt)
  if said > 0 then middle(40, "THE DOOR IS OPEN", YELLOW)
  if mode$ = "open" then middle(100, "LEVEL " + str$(level) + " DONE", YELLOW)
  if mode$ = "won" then middle(100, "THE FACTORY WORKS AGAIN!", YELLOW)
  if mode$ = "over" then middle(100, "OUT OF ENERGY", RED)
  if mode$ = "won" or mode$ = "over" then middle(124, "SPACE TO PLAY AGAIN", WHITE)
end sub

sub middle(y, text$, tint)
  draw_fillrect@(g@, WIDE / 2 - len(text$) * 4 - 6, y - 6, len(text$) * 8 + 12, 20, NIGHT)
  draw_text@(g@, WIDE / 2 - len(text$) * 4, y, text$, tint)
end sub
