rem ===============================================================
rem  GARDEN -- a maze: a bee takes every flower, and three wasps
rem  are after it
rem
rem    phosphor examples/garden.bas
rem
rem  The arrows, or W A S D, or the stick of a pad, say where to turn at the
rem  next opening. After a jar of honey the wasps flee, and the bee
rem  sends them back to their nest. P waits, ESC leaves.
rem
rem  What it shows: a map made from a text you can edit, whose hedges
rem  join by themselves; creatures that go from place to place of a
rem  grid; and three ways of chasing, each a few lines. The pictures,
rem  the sounds and the maze are in the folder garden, beside this
rem  program; docs/libraries/game.md describes every function.
rem ===============================================================

const COLUMNS = 19
const ROWS = 19
const TILE = 24
const TOP_ = 24                              : rem the strip above the maze
const PATH_ = 17                             : rem the tile of the path; 1 to 16 are hedges
const WHITE = 16777215
const DARK = 2634770
const GOLD = 3985151
const FLEEING = 16755560

rem A creature is at a place, and "part" of the way to the next one.
type walker
  pic@, column, row, dx, dy, part, speed, manner, tint, rest
end type

g@ = game_open@("Garden", COLUMNS * TILE, ROWS * TILE + TOP_)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, DARK)
map@ = tilemap@(g@, "garden/tiles.png", TILE, TILE, COLUMNS, ROWS)
for t = 1 to 16
  tilemap_solid@(map@, t, true)
next
nest@ = sprite_svg@(g@, "garden/nest.svg", 22, 22)
flower@ = sprite_visible@(sprite_svg@(g@, "garden/flower.svg", 11, 11), false)
honey@ = sprite_visible@(sprite_svg@(g@, "garden/honey.svg", 20, 20), false)
rem Two pictures side by side in each file: wings open, wings closed.
bee@ = creature@("garden/bee.svg", 0, WHITE)
wasps@ = pdim@()
arr_push@(wasps@, creature@("garden/wasp.svg", 1, color("$4646FF")))
arr_push@(wasps@, creature@("garden/wasp.svg", 2, color("$32A0FF")))
arr_push@(wasps@, creature@("garden/wasp.svg", 3, color("$F078D2")))
maze$ = file_readalltext$(game_folder$() + "garden/maze.txt")
if game_error() <> 0 then
  println game_errmsg$()
  end
end if
rem After the check above: with no loudspeaker the game is still a game.
pick@ = sound@(g@, "garden/pick.wav")
jar@ = sound@(g@, "garden/honey.wav")
catch@ = sound@(g@, "garden/catch.wav")
sting@ = sound@(g@, "garden/sting.wav")
win@ = sound@(g@, "garden/win.wav")
music_volume@(g@, 35)
music_play@(g@, "garden/tune.ogg", true)

flowers@ = pdim@(COLUMNS * ROWS)             : rem what there is to take in each place
wantx = 0
wanty = 0
best = 0
randomize()                                  : rem or every game would be the same one
begin_game()

while game_step?(g@)
  if key_hit?("esc") then break
  if key_hit?("p") then
    waiting? = not waiting?
    music_pause@(g@, waiting?)
  end if
  if not waiting? then play(game_delta(g@))
  show()
end while
game_close@(g@)
end

function creature@(file$, manner, tint) local w@
  w@ = walker@()
  w@.pic@ = sprite_layer@(sprite_svg@(g@, file$, 52, 26), 2)
  sprite_play@(sprite_frames@(w@.pic@, 26, 26), 1, 2, 18, true)
  w@.manner = manner
  w@.tint = tint
  return w@
end function

sub begin_game()
  score = 0
  level = 1
  lives = 3
  over? = false
  plant()
  begin_round()
end sub

rem Reads the maze: # is a hedge, . a flower, o honey, n the nest and h
rem where the bee begins. A hedge shows the tile that joins it to those
rem around it: 1 more for one above, 2 at its right, 4 below, 8 at its left.
sub plant() local column, row, c$, look, i
  camera()
  left = 0
  for row = 1 to ROWS
    for column = 1 to COLUMNS
      c$ = in_maze$(column, row)
      i = (row - 1) * COLUMNS + column
      if ishandle?(flowers@[i]) then sprite_free@(flowers@[i])
      flowers@[i] = pointer@(0)
      look = PATH_ + (column + row) mod 2
      if c$ = "#" then
        look = 1
        if in_maze$(column, row - 1) = "#" then look += 1
        if in_maze$(column + 1, row) = "#" then look += 2
        if in_maze$(column, row + 1) = "#" then look += 4
        if in_maze$(column - 1, row) = "#" then look += 8
      elseif c$ = "." then
        flowers@[i] = put@(flower@, column, row, "flower")
      elseif c$ = "o" then
        flowers@[i] = put@(honey@, column, row, "honey")
      elseif c$ = "n" then
        nestx = column
        nesty = row
        sprite_move@(nest@, (column - 0.5) * TILE, (row - 0.5) * TILE)
      elseif c$ = "h" then
        homex = column
        homey = row
      end if
      tilemap_set@(map@, column, row, look)
    next
  next
end sub

function in_maze$(column, row)
  if column < 1 or column > COLUMNS or row < 1 or row > ROWS then return ""
  return mid$(word$(maze$, row, chr$(10)), column, 1)
end function

function put@(model@, column, row, what$) local s@
  s@ = sprite_visible@(sprite_copy@(model@), true)
  sprite_tag@(sprite_move@(s@, (column - 0.5) * TILE, (row - 0.5) * TILE), what$)
  left += 1
  return s@
end function

sub begin_round() local w@, i
  stand(bee@, homex, homey)
  bee@.speed = 105 + level * 4
  wantx = 0
  wanty = 0
  for each w@ in wasps@
    i += 1
    stand(w@, nestx, nesty)
    w@.rest = i * 2.5 - 1.5                  : rem they come out one after another
  next
  fear = 0
  ready = 1.6
end sub

sub stand(w@, column, row)
  w@.column = column
  w@.row = row
  w@.dx = 0
  w@.dy = 0
  w@.part = 0
  sprite_angle@(w@.pic@, 0)
end sub

rem --- one step ---
sub play(dt) local w@
  if over? then
    if key_hit?("space") or pad_hit?(1, "south") then begin_game()
    return
  end if
  steering()
  if ready > 0 then
    ready -= dt
    return
  end if
  fear = max(0, fear - dt)

  rem Turning back needs no opening.
  if wantx = -bee@.dx and wanty = -bee@.dy and bee@.dx <> bee@.dy then
    bee@.column += bee@.dx
    bee@.row += bee@.dy
    bee@.part = 1 - bee@.part
    bee@.dx = wantx
    bee@.dy = wanty
  end if
  go(bee@, dt)

  for each w@ in wasps@
    if w@.rest > 0 then
      w@.rest -= dt
    else
      w@.speed = 82 + level * 7
      if fear > 0 then w@.speed = 55
      go(w@, dt)
      if near?(w@, bee@) then meet(w@)
    end if
    if ready > 0 then return
  next

  if left = 0 then
    sound_play@(win@)
    level += 1
    plant()
    begin_round()
  end if
end sub

sub steering() local x, y
  x = pad_axis(1, "leftx")
  y = pad_axis(1, "lefty")
  if key_down?("left") or key_down?("a") or pad_down?(1, "left") or x < -0.5 then want(-1, 0)
  if key_down?("right") or key_down?("d") or pad_down?(1, "right") or x > 0.5 then want(1, 0)
  if key_down?("up") or key_down?("w") or pad_down?(1, "up") or y < -0.5 then want(0, -1)
  if key_down?("down") or key_down?("s") or pad_down?(1, "down") or y > 0.5 then want(0, 1)
end sub

sub want(dx, dy)
  wantx = dx
  wanty = dy
end sub

rem From place to place: only on arriving does a creature choose its way.
sub go(w@, dt)
  if w@.dx = 0 and w@.dy = 0 then choose(w@)
  if w@.dx = 0 and w@.dy = 0 then return
  w@.part += w@.speed * dt / TILE
  if w@.part >= 1 then
    w@.part -= 1
    w@.column += w@.dx
    w@.row += w@.dy
    rem Out at one side, in at the other.
    if w@.column < 1 and w@.dx < 0 then w@.column = COLUMNS + 1
    if w@.column > COLUMNS and w@.dx > 0 then w@.column = 0
    if w@.manner = 0 then take()
    choose(w@)
    if w@.dx = 0 and w@.dy = 0 then w@.part = 0
  end if
  rem The pictures fly to the right; 90 degrees more is down.
  if w@.dx <> 0 then sprite_angle@(w@.pic@, 90 - 90 * w@.dx)
  if w@.dy <> 0 then sprite_angle@(w@.pic@, 90 * w@.dy)
end sub

function open?(column, row)
  rem One step outside, and only where the maze itself is open at the side.
  if column < 1 or column > COLUMNS then
    if column < 0 or column > COLUMNS + 1 then return false
    return tilemap_get(map@, max(1, min(COLUMNS, column)), row) >= PATH_
  end if
  return tilemap_get(map@, column, row) >= PATH_
end function

sub choose(w@) local i, dx, dy, bestx, besty, far, nearest
  if w@.manner = 0 then
    if open?(bee@.column + wantx, bee@.row + wanty) then
      bee@.dx = wantx
      bee@.dy = wanty
    elseif not open?(bee@.column + bee@.dx, bee@.row + bee@.dy) then
      bee@.dx = 0
      bee@.dy = 0
    end if
    return
  end if
  rem A wasp never turns back. Of the other ways it takes the one that
  rem leaves it nearest to where it wants to be.
  aim(w@)
  nearest = 1000000
  for i = 1 to 4
    dx = val(word$("0 -1 0 1", i, " "))
    dy = val(word$("-1 0 1 0", i, " "))
    if (dx <> -w@.dx or dy <> -w@.dy) and open?(w@.column + dx, w@.row + dy) then
      far = (w@.column + dx - aimx) ^ 2 + (w@.row + dy - aimy) ^ 2
      if fear > 0 then far = rnd(1000)       : rem afraid, it goes anywhere
      if far < nearest then
        nearest = far
        bestx = dx
        besty = dy
      end if
    end if
  next
  w@.dx = bestx
  w@.dy = besty
end sub

rem Where each wasp wants to be. The first follows the bee; the second goes to
rem where the bee will be; the third comes until it is close, and then turns away
rem to its corner.
sub aim(w@)
  aimx = bee@.column
  aimy = bee@.row
  if w@.manner = 2 then
    aimx += bee@.dx * 4
    aimy += bee@.dy * 4
  elseif w@.manner = 3 and abs(w@.column - aimx) + abs(w@.row - aimy) < 6 then
    aimx = 2
    aimy = ROWS - 1
  end if
end sub

sub take() local i, s@
  if bee@.column < 1 or bee@.column > COLUMNS then return
  i = (bee@.row - 1) * COLUMNS + bee@.column
  s@ = flowers@[i]
  if not ishandle?(s@) then return
  if sprite_tag$(s@) = "honey" then
    fear = max(3, 8 - level)
    prize = 100
    score += 50
    sound_play@(jar@)
  else
    score += 10
    sound_play@(pick@, 60, 0)
  end if
  best = max(best, score)
  sprite_free@(s@)
  flowers@[i] = pointer@(0)
  left -= 1
end sub

function across(w@)
  return (w@.column + w@.dx * w@.part - 0.5) * TILE
end function
function down_(w@)
  return (w@.row + w@.dy * w@.part - 0.5) * TILE
end function
function near?(a@, b@)
  return abs(across(a@) - across(b@)) + abs(down_(a@) - down_(b@)) < 15
end function

sub meet(w@)
  if fear > 0 then
    score += prize
    best = max(best, score)
    prize *= 2
    stand(w@, nestx, nesty)
    w@.rest = 3
    sound_play@(catch@)
    return
  end if
  sound_play@(sting@)
  lives -= 1
  if lives = 0 then over? = true
  if not over? then begin_round()
  ready = 1.6
end sub

sub camera()
  game_camera@(g@, 0, -TOP_)
end sub

sub show() local w@, tint, i
  sprite_move@(bee@.pic@, across(bee@), down_(bee@))
  sprite_visible@(bee@.pic@, not over?)
  for each w@ in wasps@
    sprite_move@(w@.pic@, across(w@), down_(w@))
    tint = w@.tint
    rem Blue while they are afraid, and blinking when it is about to end.
    if fear > 2 or fear > 0 and int(fear * 6) mod 2 = 0 then tint = FLEEING
    sprite_tint@(w@.pic@, tint)
  next
  draw_text@(g@, 8, 8, "SCORE " + str$(score), WHITE)
  draw_text@(g@, 150, 8, "BEST " + str$(best), WHITE)
  draw_text@(g@, 280, 8, "LEVEL " + str$(level), WHITE)
  for i = 1 to lives
    draw_fillcircle@(g@, COLUMNS * TILE - i * 16, 12, 5, GOLD)
  next
  if over? then
    notice("THE WASPS WIN", "SPACE TO PLAY AGAIN")
  elseif waiting? then
    notice("WAITING", "P TO GO ON")
  elseif ready > 0 then
    notice("LEVEL " + str$(level), "TAKE EVERY FLOWER")
  end if
end sub

sub notice(a$, b$) local x, y
  x = COLUMNS * TILE / 2
  y = TOP_ + 11.5 * TILE
  draw_fillrect@(g@, x - 96, y - 26, 192, 52, DARK)
  draw_rect@(g@, x - 96, y - 26, 192, 52, GOLD)
  draw_text@(g@, x - len(a$) * 4, y - 14, a$, GOLD)
  draw_text@(g@, x - len(b$) * 4, y + 6, b$, WHITE)
end sub
