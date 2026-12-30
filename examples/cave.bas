rem ===============================================================
rem  CAVE -- a small game: run, jump, and take every gem
rem
rem    phosphor examples/cave.bas
rem
rem  The arrows, or A and D, run; SPACE or the up arrow jumps, and so
rem  do the left stick and the lower button of a pad. ESC leaves.
rem
rem  What it shows: a map of tiles read from a CSV, a camera that
rem  follows, sprites drawn from SVG files, and standing on things.
rem  The pictures are in the folder cave, beside this program;
rem  docs/libraries/game.md describes every function.
rem ===============================================================

const WIDE = 320
const HIGH = 240
const TILE = 16
const WHITE = 16777215
const DUSK = 5254704
const RUN_ = 110                             : rem pixels a second
const JUMP = 260
const GRAVITY = 620

g@ = game_open@("Cave", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, DUSK)
game_smooth@(g@, false)                      : rem square pixels, however large the window

rem The map: 60 columns and 15 rows of the four tiles in the picture. 1 is
rem earth, 2 is grass, 3 is stone and 4 is spikes, which can be walked into.
map@ = tilemap@(g@, "cave/tiles.png", TILE, TILE, 60, 15)
tilemap_load@(map@, file_readalltext$(game_folder$() + "cave/map.csv"))
for t = 1 to 3
  tilemap_solid@(map@, t, true)
next

rem An SVG is drawn once, at the size asked for. A height of 0 is what
rem goes with the width.
hero@ = sprite_layer@(sprite_svg@(g@, "cave/hero.svg", 14, 0), 1)
sprite_hitbox@(hero@, 10, 20)
gem_model@ = sprite_visible@(sprite_svg@(g@, "cave/gem.svg", 10, 10), false)
if game_error() <> 0 then
  println game_errmsg$()
  end
end if

begin_game()
while game_step?(g@)
  if key_hit?("esc") then break
  if gems > 0 then play(game_delta(g@))
  rem The camera keeps the hero in the middle, and stays on the map.
  game_camera@(g@, max(0, min(60 * TILE - WIDE, sprite_x(hero@) - WIDE / 2)), 0)
  draw_text@(g@, 6, 6, "GEMS LEFT " + str$(gems), WHITE)
  if gems = 0 then
    draw_text@(g@, 84, 110, "ALL OF THEM! SPACE", WHITE)
    if jumping?() then begin_game()
  end if
end while
game_close@(g@)
end

sub begin_game() local i
  sprite_move@(hero@, 40, 190)
  rise = 0
  gems = 0
  for i = 1 to 8
    put_gem(6 + i * 6, val(word$("8 6 5 8 6 5 8 6", i, " ")))
  next
end sub

sub put_gem(column, row) local s@
  s@ = sprite_tag@(sprite_copy@(gem_model@), "gem")
  sprite_visible@(sprite_move@(s@, (column - 0.5) * TILE, (row - 0.5) * TILE), true)
  gems += 1
end sub

rem Across, and then up or down: a step into something solid is taken back,
rem each on its own, so a wall does not stop a fall.
sub play(dt) local way, gem@, below
  way = steering()
  sprite_moveby@(hero@, way * RUN_ * dt, 0)
  if sprite_hitsmap?(hero@, map@) then sprite_moveby@(hero@, -way * RUN_ * dt, 0)
  if way <> 0 then sprite_flip@(hero@, way < 0, false)

  rise += GRAVITY * dt
  sprite_moveby@(hero@, 0, rise * dt)
  if sprite_hitsmap?(hero@, map@) then
    sprite_moveby@(hero@, 0, -rise * dt)
    rem On the ground, and not with the head at the ceiling.
    if rise > 0 and jumping?() then rise = -JUMP else rise = 0
  end if

  below = tilemap_get(map@, int(sprite_x(hero@) / TILE) + 1, int(sprite_y(hero@) / TILE) + 1)
  if below = 4 or sprite_y(hero@) > HIGH + 40 then
    sprite_move@(hero@, 40, 190)
    rise = 0
  end if

  gem@ = sprite_firsthit@(hero@, "gem")
  if ishandle?(gem@) then
    sprite_free@(gem@)
    gems -= 1
  end if
end sub

function steering() local way
  way = pad_axis(1, "leftx")
  if key_down?("left") or key_down?("a") then way = -1
  if key_down?("right") or key_down?("d") then way = 1
  return way
end function

function jumping?()
  return key_down?("space") or key_down?("up") or pad_down?(1, "south")
end function
