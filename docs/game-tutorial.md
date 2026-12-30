# A game, step by step

From an empty window to a small game with a score and sound, in five steps, and
two more: a world wider than the window, and fire and sparks. Each step is a whole program: save it over the one
before, run it, and see what changed.

You need `phosphor` with the SDL3 files beside it. A release has them; next to one you
built, `scripts/get-sdl.ps1` or `scripts/get-sdl.sh` puts them there. Save the program as
`mygame.bas` in the `examples` folder, so that it finds the pictures in `examples/stars`, and
run `phosphor mygame.bas` there.

## 1. A window

```basic
g@ = game_open@("My game", 320, 240)
while game_step?(g@)
  draw_text@(g@, 100, 110, "HELLO, PLAYER", 16777215)
end while
game_close@(g@)
```

A game is a loop. `game_step?` shows one picture, waits for the right moment, reads the keys
and answers `false` once the window is closed: 60 times a second, on any machine.

320 by 240 is the size the program draws in. Make the window larger and the picture grows
with it; the program goes on counting in 320 by 240.

A colour is a number: red + green × 256 + blue × 65536, so 16777215 is white.

## 2. A ship that moves

```basic
g@ = game_open@("My game", 320, 240)
ship@ = sprite_move@(sprite@(g@, "stars/ship.png"), 160, 220)
if game_error() <> 0 then println game_errmsg$()

while game_step?(g@)
  way = 0
  if key_down?("left") then way = -1
  if key_down?("right") then way = 1
  sprite_moveby@(ship@, way * 160 * game_delta(g@), 0)
end while
game_close@(g@)
```

A **sprite** is a picture that stays: it is on the screen at every step until it is freed, and
the program only says where. A **drawing**, like the text of step 1, is there for one step.

`game_delta` is the time since the last step, in seconds. A speed times that time is the same
movement on every machine: here, 160 pixels a second.

A picture that is missing does not stop the program. It is a sprite that does not show, and
`game_errmsg$()` says which file it was.

## 3. Stars that fall

```basic
type thing
  pic@, speed
end type

g@ = game_open@("My game", 320, 240)
ship@ = sprite_move@(sprite@(g@, "stars/ship.png"), 160, 220)
model@ = sprite_visible@(sprite@(g@, "stars/star.png"), false)
sprite_frames@(model@, 12, 12)
sprite_play@(model@, 1, 2, 4, true)
falling@ = pdim@()
wait_ = 0

while game_step?(g@)
  dt = game_delta(g@)
  way = 0
  if key_down?("left") then way = -1
  if key_down?("right") then way = 1
  sprite_moveby@(ship@, way * 160 * dt, 0)

  wait_ -= dt
  if wait_ <= 0 then
    drop_one()
    wait_ = 0.5
  end if
  for each t@ in falling@
    sprite_moveby@(t@.pic@, 0, t@.speed * dt)
    if sprite_y(t@.pic@) > 250 then forget(t@)
  next
end while
game_close@(g@)
end

sub drop_one() local t@
  t@ = thing@(sprite_copy@(model@), 50 + rnd(60))
  sprite_move@(t@.pic@, 10 + rnd(300), -10)
  sprite_visible@(t@.pic@, true)
  arr_push@(falling@, t@)
end sub

sub forget(t@)
  arr_removeitem@(falling@, t@)
  sprite_free@(t@.pic@)
  record_free(t@)
end sub
```

Three things at once:

- A **record** (`type thing`) keeps what belongs together: a picture and its speed.
- An array that starts empty, `pdim@()`, holds as many as there are. `for each` walks it, and
  the body may take the one it is on out of the array.
- `sprite_copy@` makes a star like the hidden model. A hundred copies share one picture.

The star's picture holds two images side by side. `sprite_frames@` says how large each is, and
`sprite_play@` goes from the first to the second and back, 4 a second, for ever.

What falls out of the window is freed. Without that the game would slow down in the end.

## 4. Catch them

Two lines more before the loop, and the end of the loop is new:

```basic
type thing
  pic@, speed
end type

g@ = game_open@("My game", 320, 240)
ship@ = sprite_move@(sprite@(g@, "stars/ship.png"), 160, 220)
model@ = sprite_visible@(sprite@(g@, "stars/star.png"), false)
sprite_frames@(model@, 12, 12)
sprite_play@(model@, 1, 2, 4, true)
falling@ = pdim@()
wait_ = 0
catch@ = sound@(g@, "stars/catch.wav")
sprite_tag@(model@, "star") : score = 0

while game_step?(g@)
  dt = game_delta(g@)
  way = 0
  if key_down?("left") then way = -1
  if key_down?("right") then way = 1
  sprite_moveby@(ship@, way * 160 * dt, 0)

  wait_ -= dt
  if wait_ <= 0 then
    drop_one()
    wait_ = 0.5
  end if
  for each t@ in falling@
    sprite_moveby@(t@.pic@, 0, t@.speed * dt)
    if sprite_y(t@.pic@) > 250 then forget(t@)
  next

  hit@ = sprite_firsthit@(ship@, "star")
  if ishandle?(hit@) then
    score += 1
    sound_play@(catch@)
    for each t@ in falling@
      if t@.pic@ = hit@ then forget(t@)
    next
  end if
  draw_text@(g@, 6, 6, "SCORE " + str$(score), 16777215)
end while
game_close@(g@)
end

sub drop_one() local t@
  t@ = thing@(sprite_copy@(model@), 50 + rnd(60))
  sprite_move@(t@.pic@, 10 + rnd(300), -10)
  sprite_visible@(t@.pic@, true)
  arr_push@(falling@, t@)
end sub

sub forget(t@)
  arr_removeitem@(falling@, t@)
  sprite_free@(t@.pic@)
  record_free(t@)
end sub
```

A copy of a sprite is like it in everything, its **tag** included, so every star is a
`"star"`. `sprite_firsthit@` answers one that the ship touches, or the handle 0, which
`ishandle?` tells apart.

With no loudspeaker `sound@` answers 0, playing it does nothing, and the game is still a game.

## 5. Something to be afraid of

`examples/stars.bas` is this program with one more kind of thing that falls. Read it next: the
rocks have a tag of their own and turn as they fall, touching one ends the game until SPACE
is pressed, a game controller works beside the keys, and the stars come faster as the score
grows. Then change it. Some ideas, from easy to less so:

- a ship that goes up and down as well;
- three lives, drawn as small ships in a corner;
- music: `music_play@(g@, "tune.ogg", true)` before the loop;
- the best score kept in a file, with `file_writealltext`.

`examples/cave.bas` is another kind of game, with a map larger than the window. `jewels.bas`,
`garden.bas`, `factory.bas`, `swarm.bas` and `island.bas`, beside it, are larger ones
([what each shows](try-it.md#five-games)).

## 6. A world wider than the window

When the ship can go further than the window, the camera goes after it. What is far away goes by
more slowly, and a score does not move at all; each sprite and each map says how much of the
camera's way is its own.

```basic
g@ = game_open@("A wide sky", 320, 240)
stars(0.2, 60)                                ' far away
stars(0.5, 25)                                ' nearer
ship@ = sprite_move@(sprite@(g@, "stars/ship.png"), 160, 120)
life@ = sprite_camera@(sprite_move@(sprite_copy@(ship@), 300, 14), 0, 0)   ' stays in the corner
lamp@ = sprite_blend@(sprite_scale@(sprite_copy@(ship@), 2), "light")      ' a glow about the ship

while game_step?(g@)
  dt = game_delta(g@)
  if key_down?("left") then sprite_moveby@(ship@, -200 * dt, 0)
  if key_down?("right") then sprite_moveby@(ship@, 200 * dt, 0)
  sprite_opacity@(sprite_move@(lamp@, sprite_x(ship@), sprite_y(ship@)), 40 + rnd(30))
  game_camera@(g@, sprite_x(ship@) - 160, 0)
  draw_opacity@(g@, 120)
  draw_fillrect@(g@, 0, 0, 320, 26, 4194304)             ' one sees the stars through it
  draw_opacity@(g@, 255)
  draw_text@(g@, 6, 9, "ARROWS FLY", 16777215)
end while
game_close@(g@)
end

' A map of 40 by 20 places that never ends, with so many stars in it.
sub stars(share, many) local m@, i
  m@ = tilemap@(g@, "stars/star.png", 12, 12, 40, 20)
  for i = 1 to many
    tilemap_set@(m@, 1 + rnd(40), 1 + rnd(20), 1)
  next
  tilemap_animate@(m@, 1, 2, 3)
  tilemap_camera@(tilemap_repeat@(m@, true), share, share)
end sub
```

The two maps have no layer, so they are behind every sprite, and the one made first is behind the
other. `examples/swarm.bas` makes its sky this way, and `examples/island.bas` its evening,
its sea and the light of its lighthouse.

## 7. Fire and sparks

A flame behind the ship and a burst when something is hit are many small dots, and one source makes
them all. Here the arrows fly, a flame comes out of the tail, and SPACE throws sparks:

```basic
g@ = game_open@("Fire", 320, 240)
flame@ = particles_blend@(particles@(g@), "light")
particles_angle@(flame@, 90, 30)                          ' down, and 30 degrees wide
particles_speed@(particles_life@(flame@, 0.2, 0.5), 40, 90)
particles_scale@(particles_tint@(flame@, 65535, 255), 1, 0.2)   ' yellow and large, then red and small
particles_flow@(flame@, 80)                               ' so many a second
sparks@ = particles_scale@(particles_pull@(particles@(g@), 0, 150), 0.4, 0.1)   ' they fall
ship@ = sprite_move@(sprite@(g@, "stars/ship.png"), 160, 120)

while game_step?(g@)
  dt = game_delta(g@)
  if key_down?("left") then sprite_moveby@(ship@, -200 * dt, 0)
  if key_down?("right") then sprite_moveby@(ship@, 200 * dt, 0)
  particles_move@(flame@, sprite_x(ship@), sprite_y(ship@) + 12)
  if key_hit?("space") then
    particles_move@(sparks@, sprite_x(ship@), sprite_y(ship@) - 30)
    particles_burst@(sparks@, 50)
  end if
end while
game_close@(g@)
```

Fly, and the flame bends: what has left the ship goes its own way. The ship was made last, so it is
in front of both. `examples/sparks.bas` has fireworks, a fire with its smoke, snow and a fountain, each
a part to copy whole, and `examples/swarm.bas` throws the sparks of every blow from one source. Every
number is explained in [particles](libraries/game.md#particles).

## Give it to somebody

```
phosphor compile examples/stars.bas stars.pbc
phosphor pack --no-console --assets examples/stars stars.pbc out/Stars.exe      # on Windows
phosphor pack --assets examples/stars stars.pbc out/Stars                       # on Linux
phosphor pack --assets examples/stars stars.pbc out/Stars.app                   # on macOS
```

Run the line for your system: `pack` makes a program for the system it runs on, and for no other.
To give the game to people on all three, take `stars.pbc` and the pictures to each one and pack it there.

The folder `out`, made beforehand, then has all it needs: the program, its pictures and sounds,
and the SDL3 files. On macOS everything goes inside `Stars.app`.

Every function is in [game](libraries/game.md) and [game-audio](libraries/game-audio.md).
