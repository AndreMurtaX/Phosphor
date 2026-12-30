# game — a window, sprites, maps, keys and pads

`host/packages/PhosphorGameLib.pas` · 103 functions · opt-in host package, linked into
the shipped host (not into `phosphor serve`)

## What it is for

A 2D game: a window drawn by the graphics card, pictures that move, turn, grow and
fade in it, and the keyboard, the mouse and game controllers. [SDL3](https://libsdl.org)
does the drawing; what a program sees is this:

```basic
g@ = game_open@("Hello", 320, 200)          ' the game is 320 by 200 whatever the window
ship@ = sprite@(g@, "art/ship.png")         ' art is beside the program
sprite_move@(ship@, 160, 100)

while game_step?(g@)                        ' shows a picture, waits for the next one
  if key_down?("left") then sprite_moveby@(ship@, -120 * game_delta(g@), 0)
  if key_down?("right") then sprite_moveby@(ship@, 120 * game_delta(g@), 0)
  if key_hit?("escape") then break
  draw_text@(g@, 4, 4, "arrows move it", 16777215)
end while
game_close@(g@)
```

[A tutorial](../game-tutorial.md) builds a game step by step. Sounds and music have
[a page of their own](game-audio.md). `examples/stars.bas` is a whole
game in about 150 lines, and `examples/cave.bas` another, with a map to run and jump in. Five are larger:
`examples/jewels.bas`, a puzzle for the mouse with sparks that fly and fade,
`examples/garden.bas`, a maze whose creatures chase, `examples/factory.bas`, with ladders,
lifts and levels, `examples/swarm.bas`, with shots and enemies by the dozen before a sky in two
parts, and `examples/island.bas`, an adventure with people who talk, a chart and a dark cave
([pictures of them](../try-it.md#five-games)).

**A sprite stays, a drawing does not.** What `sprite@` makes is on the screen at every
step until it is hidden or freed; the program only says where it is. What a `draw_`
function draws is there for one step and has to be asked for again. Scores and bars of
energy are drawings; everything that moves is a sprite.

**Mistakes come in two kinds.** What the machine refuses (no such file, a picture that is
damaged, a handle that is 0 or gone, no display) goes to `game_error()` and
`game_errmsg$()`, and the program goes on: a missing picture is a sprite that does not
show. A wrong argument **raises** a catchable error at its line.

## The libraries it needs

A game needs the files of SDL3, text in a font of yours needs SDL3_ttf
too, and sound SDL3_mixer. The
releases of Phosphor carry them. Next to a `phosphor` you compiled,
`scripts/get-sdl.ps1` or `scripts/get-sdl.sh` puts them there
([building](../building.md)). They are looked for beside the program, and then in the
system; 3.4.0 is the oldest SDL3 that serves. A program with no game never loads them.

## The game

| function | what it answers |
| --- | --- |
| `game_available?() → bool` | whether SDL3 can be loaded here |
| `game_open@(title$, width, height) → handle` | the game, its window open. `width` and `height`, 1 to 16384, are the size the program draws in: the window starts at the largest whole multiple of it that fits in nine tenths of the screen (320 by 240 is 1280 by 960 on a screen of 1080 lines); a game larger than that starts shrunk to it, and without a graphics card a small one starts at its own size, the player may resize it, and the picture grows with it, keeping its shape between bars. One game at a time: a second **raises**. `0` where it cannot be: `game_error()` `4` with no SDL, `5` with no display |
| `game_step?(g@) → bool` | shows what there is, waits until 1/60 s after the last step, and reads keys, mouse and pads. `false` once the player has closed the window |
| `game_close@(g@) → handle` | `0`. Its window, sprites, fonts and sounds are gone |
| `game_delta(g@) → num` | the seconds between the last two steps, about 0.0167 and never more than 0.1. A speed times this is the same movement on a fast machine and on a slow one |
| `game_fps(g@) → num` | steps a second, measured twice a second; 0 in the first half |
| `game_width(g@) → int`, `game_height(g@) → int` | the size it was opened with |
| `game_background@(g@, color) → handle` | `g@`, with that colour behind everything; black until then |
| `game_fullscreen@(g@, on) → handle` | `g@`, over the whole screen or back in its window. `on` is a boolean or a number, here and below |
| `game_smooth@(g@, on) → handle` | `g@`. On, as it begins, the pixels of a picture that grows or turns are blended; off, they stay square, which is what pixel art wants |
| `game_camera@(g@, x, y) → handle` | `g@`, seen from there: the place `x, y` of the world is the top left corner of the window. It moves the sprites, and not the drawings |
| `game_save@(g@, file$) → handle` | `g@`, with the last step written as a PNG of the game's own size. Any other ending **raises** |
| `game_folder$() → text` | where a file name with no folder of its own starts: beside the program, ending in a separator; inside a packed macOS application, its `Resources` |
| `game_error() → int` | the last mistake: `0` none, `1` a handle, `2` a file that is not there or not allowed, `3` a file that is no picture, font or sound, `4` SDL, `5` no display |
| `game_errmsg$() → text` | the same in words. A handle of 0 that a failed call answered remembers that a call failed, and giving it to another call leaves the last failure as it is: `sprite_move@(sprite@(g@, "missing.png"), 1, 1)` says that there is no file |
| `game_clearerror() → int` | the last mistake, and forgets it. Nothing else does |

A colour is a number, as in the [canvas](gui-canvas.md): red + green × 256 + blue × 65536.
`color("$BBGGRR")` reads one written in pairs, blue first, and `color("yellow")` a name
([sys](sys.md)).

## Sprites

`x` and `y` are the **centre** of a sprite, from the top left of the game, `y` going down.
They may have fractions, and go from -1,000,000 to 1,000,000. Every function whose name
ends in `@` answers the sprite, so calls can be written one inside another.

| function | what it answers |
| --- | --- |
| `sprite@(g@, file$) → handle` | a sprite with that picture, a PNG, JPEG, BMP or GIF (its first image), at 0, 0. The transparency of the file is kept. `0` when the file is missing or damaged. In a host with windows, `sprite@(g@, bm@)` takes the picture of a [bitmap](gui-bitmap.md) |
| `sprite_svg@(g@, file$, width, height) → handle` | a sprite with that [drawing](#drawings-from-an-svg-file), made at that size. A width or a height of 0 is what goes with the other; both 0, the size the file gives itself |
| `sprite_copy@(s@) → handle` | another one like it, in everything. Both share one picture: a hundred copies cost one picture |
| `sprite_free@(s@) → handle` | `0`. It is gone |
| `sprite_move@(s@, x, y) → handle` | to that place |
| `sprite_moveby@(s@, dx, dy) → handle` | by that much |
| `sprite_x(s@) → num`, `sprite_y(s@) → num` | where it is |
| `sprite_angle@(s@, degrees) → handle` | turned that much from the picture, clockwise |
| `sprite_turn@(s@, degrees) → handle` | that much more |
| `sprite_angle(s@) → num` | how much it is turned |
| `sprite_scale@(s@, times) → handle` | that many times the picture; 1 is its size, 0 hides it. No side grows past 16384 |
| `sprite_scale(s@) → num` | how many |
| `sprite_flip@(s@, across, down) → handle` | mirrored left to right, upside down, or neither |
| `sprite_opacity@(s@, n) → handle` | from 0, not seen, to 255, solid |
| `sprite_tint@(s@, color) → handle` | its colours multiplied by that one: white changes nothing, red leaves only the red |
| `sprite_layer@(s@, n) → handle` | in front of those of a lower layer. All start at 0, and in one layer the newest is in front |
| `sprite_camera@(s@, across, down) → handle` | moved by that [share of the camera's way](#far-and-near) |
| `sprite_blend@(s@, how$) → handle` | `"normal"`; `"light"`, its colours added to what is behind; or `"shade"`, what is behind multiplied by them ([below](#light-and-shade)). Another word **raises** |
| `sprite_visible@(s@, on) → handle` | shown or hidden. A hidden one hits nothing |
| `sprite_visible?(s@) → bool` | whether it is shown |
| `sprite_width(s@) → num`, `sprite_height(s@) → num` | its size as drawn, before it is turned |

### Far and near

When the camera goes 100 to the right, everything goes 100 to the left. `sprite_camera@` says
how much of that a sprite does: 1, 1 is all of it, as they all begin; 0.3, 0.3 is a hill far
away, that goes by slowly; 0, 0 is a picture that stays in the window, a heart or a pointer, whose
place is then a place of the window; more than 1 is nearer than the game, leaves before the
eye. From -10 to 10. [Maps](#maps-of-tiles) have the same.

Who touches whom is judged **as it is seen**: a pointer that stays in the window touches what
is under it, wherever the camera is.

### Light and shade

Fire, a lamp and a spark make what is behind them brighter, and `"light"` adds their colours to
it: 100 over 50 is 150, and nothing goes past 255. A picture for it fades to **black** or to
nothing at its edge; both add nothing. A shadow or coloured glass makes it darker: `"shade"`
multiplies, so that a grey of 128 leaves half and white leaves all.

```basic
g@ = game_open@("Night", 320, 200)
sprite_move@(sprite@(g@, "art/street.png"), 160, 100)
lamp@ = sprite_blend@(sprite_move@(sprite@(g@, "art/glow.png"), 90, 60), "light")
while game_step?(g@)
  sprite_opacity@(lamp@, 200 + rnd(55))        ' it flickers
end while
game_close@(g@)
```

`sprite_opacity@` weakens both. It is of the sprite and not of its picture: two copies may differ.

### Drawings from an SVG file

An SVG is lines and curves, so it is sharp at any size. `sprite_svg@` draws it **once**, at
the size asked for, and what comes is a sprite like the others: the graphics card turns and
scales it from there. Ask for the largest size it will have, and count the window: in one twice
as large as the game, a sprite of 40 covers 80 pixels. Ask for 80 and say `sprite_scale@(s@, 0.5)`.

| | |
| --- | --- |
| drawn | paths, rectangles, circles, ellipses, lines, polygons, groups; what `use` repeats; fill and stroke with colours and with linear and radial gradients; width, dashes, joins and ends of a stroke; opacity; transforms and their origin, seen from the front; `viewBox`, and a drawing inside another; clip paths and masks; a style sheet whose rules name a tag, classes, an id or `:root`, with `!important`, custom properties (`--name`, used by `var`) and `@media` |
| what `@media` is told | a screen, in light colours, as large as the file says it is, with a mouse and no preference for less motion or more contrast. A condition not named here is never true, nor is `not` of it |
| left out, and the rest drawn | text, pictures inside the file, filters (soft shadows), patterns, markers, blend modes, animation, scripts, `transform-box` and perspective; in a style, `calc`, lengths in `vw` and `vh`, `translate:`, `rotate:` and `scale:` outside `transform`, a clip path that is a shape (`circle`), and colours other than names, `#`, `rgb` and `hsl`; rules that name one thing inside another, or say `:not`, `[...]` or any other `@`; elements and attributes given inside a `DOCTYPE`; `inherit` of what is not inherited by itself; `color-interpolation`; a radial gradient's focus outside its circle, which is moved to its border. Of a `<switch>`, what is for English is shown. A file in UTF-16 is refused |

An editor's "convert text to paths" turns text into something that is drawn. Nothing outside the file is
read, and no address in it is followed.

Measured on 632 SVG files found on a Windows PC, icons, logos and drawings, against
Microsoft Edge at 128 by 128: 608 are the same to the eye (at most 50 of the 16,384 pixels
differ clearly), and of the 24 others the ones looked at use something of the second row, or are
stretched by Edge and not here (2026-12-28). A file that is no SVG, or is damaged, is `game_error()` 3. One that would
take more than some ten seconds to draw, or more than 768 MB of memory at the size asked for,
**raises**.

Of a colour that is not known here, the one said before it is used: programs write a plain
colour first and then the rare one.

### Several images in one picture

A walk is a row of images in one file. `sprite_frames@` says how large each is; they are
numbered from 1, left to right and then down.

| function | what it answers |
| --- | --- |
| `sprite_frames@(s@, width, height) → handle` | showing the first of the images of that size. One larger than the picture **raises** |
| `sprite_frame@(s@, n) → handle` | showing that one, and still |
| `sprite_frame(s@) → int` | which it shows |
| `sprite_play@(s@, first, last, fps, again) → handle` | going from `first` to `last` (which may be before it), `fps` a second, for ever or once. Asked again while it plays, it goes on, so a program may say it at every step of a walk. One that plays once begins again if it is asked after its end: ask when it is to begin |
| `sprite_stop@(s@) → handle` | still, where it is |
| `sprite_playing?(s@) → bool` | whether it moves; `false` once one that plays once is over |

### Who touches whom

| function | what it answers |
| --- | --- |
| `sprite_hits?(a@, b@) → bool` | whether they overlap, turned and scaled as they are. Edges that only touch do not |
| `sprite_hitbox@(s@, width, height) → handle` | judged as a box of that size at its centre, and no longer by the whole picture |
| `sprite_hitcircle@(s@, radius) → handle` | judged as a circle |
| `sprite_tag@(s@, text$) → handle` | with that word on it |
| `sprite_tag$(s@) → text` | the word |
| `sprite_firsthit@(s@, tag$) → handle` | the oldest sprite with that word that `s@` touches, or `0` |

The sizes given to `sprite_hitbox@` and `sprite_hitcircle@` are the picture's: they grow
with `sprite_scale@`. A picture with empty corners feels fairer with a circle.

## Maps of tiles

A map is a grid whose places each show one **tile** of a picture: ground, walls, water. The
tiles of a picture are numbered from 1, left to right and then down, and 0 is an empty place.
Columns and rows count from 1.

```basic
g@ = game_open@("Map", 320, 240)
map@ = tilemap@(g@, "cave/tiles.png", 16, 16, 60, 15)
tilemap_load@(map@, file_readalltext$(game_folder$() + "cave/map.csv"))
tilemap_solid@(map@, 3, true)                ' stone
hero@ = sprite_move@(sprite_svg@(g@, "cave/hero.svg", 14, 0), 40, 190)
while game_step?(g@)
  sprite_moveby@(hero@, 60 * game_delta(g@), 0)
  if sprite_hitsmap?(hero@, map@) then sprite_moveby@(hero@, -60 * game_delta(g@), 0)
  game_camera@(g@, sprite_x(hero@) - 160, 0)
end while
game_close@(g@)
```

| function | what it answers |
| --- | --- |
| `tilemap@(g@, file$, tilewidth, tileheight, columns, rows) → handle` | an empty map, its top left corner at 0, 0. `0` when the file is missing or damaged. What is left of the picture after the last whole tile is not used |
| `tilemap_set@(m@, column, row, tile) → handle` | with that tile there. A place or a tile that does not exist **raises** |
| `tilemap_get(m@, column, row) → int` | the tile there; 0 outside the map too. A column with a fraction is rounded, so the tile under a place is `tilemap_get(m@, int(x / 16) + 1, int(y / 16) + 1)` for tiles of 16 |
| `tilemap_load@(m@, text$) → handle` | with the places the text says, and empty in all others. The text is a CSV: a line for a row, commas or semicolons between numbers |
| `tilemap_solid@(m@, tile, on) → handle` | with that tile a wall, or no longer one. None is at first |
| `sprite_hitsmap?(s@, m@) → bool` | whether the sprite is in a solid tile, as `sprite_hits?` would say of two sprites: standing beside one is not being in it |
| `tilemap_animate@(m@, tile, last, fps) → handle` | wherever `tile` is, the tiles from it to `last` (which may be before it) are shown in turn, `fps` a second and for ever: water, fire. The map still has `tile` there, for `tilemap_get` and for what is solid. All of one kind move together, and asked again for the same it goes on. `last` equal to `tile` stops it |
| `tilemap_camera@(m@, across, down) → handle` | moved by that [share of the camera's way](#far-and-near) |
| `tilemap_repeat@(m@, on) → handle` | beginning again where it ends, in every direction, for ever. `tilemap_get` and `sprite_hitsmap?` then go round too; `tilemap_set@` still wants a place of the map |
| `tilemap_layer@(m@, n) → handle` | among the sprites: in front of those of lower layers, behind those of layer `n` and higher |
| `tilemap_free@(m@) → handle` | `0`. It is gone |

Maps are drawn behind every sprite, the first made at the back, until they are given a layer, and
move with the camera. A game may have several: a far one, the ground, what is in front of the
ground. A sky that never ends is a small map:

```basic
g@ = game_open@("Sky", 320, 240)
sky@ = tilemap@(g@, "cave/tiles.png", 16, 16, 2, 2)
tilemap_load@(sky@, "1,0" + chr$(10) + "0,2")
tilemap_camera@(tilemap_repeat@(sky@, true), 0.25, 0.25)
x = 0
while game_step?(g@)
  x = x + 120 * game_delta(g@)
  game_camera@(g@, x, 0)
end while
game_close@(g@)
```

The maps that repeat may show 20,000,000 tiles together in one step, and past that `game_step?`
**raises**.

**A CSV from a map editor.** Inside its own files [Tiled](https://www.mapeditor.org) counts as
here, with 0 for empty; the CSV it exports counts from 0, with -1 for empty. A `-1` anywhere
in the text says that it is of the second kind, so leave at least one place empty when
exporting. Tiles turned or mirrored in the editor are refused. A text with a mistake is
`game_error()` 3, says the row, and changes nothing.

A tile is 4 pixels a side at least, and a map has up to 4,000,000 places. With no graphics card a
map moves by whole pixels.

## Drawings

In front of the sprites, in the order they are asked for, for one step. `x` and `y` are of
the window: `game_camera@` does not move them. Each answers `g@`.

| function | what it draws |
| --- | --- |
| `draw_opacity@(g@, n) → handle` | nothing by itself: the drawings asked for after it, text too, are seen through, from 0, not seen, to 255, solid. **Each step begins at 255**. Evening is `draw_opacity@(g@, 90)` and a dark `draw_fillrect@` over the window |
| `draw_line@(g@, x1, y1, x2, y2, color) → handle` | a line, one pixel thick |
| `draw_rect@(g@, x, y, width, height, color) → handle` | the edge of a box, from its top left corner |
| `draw_fillrect@(g@, x, y, width, height, color) → handle` | a full one |
| `draw_circle@(g@, x, y, radius, color) → handle` | the edge of a circle, from its centre |
| `draw_fillcircle@(g@, x, y, radius, color) → handle` | a full one |
| `draw_text@(g@, x, y, text$, color) → handle` | text in letters of 8 by 8 that need no file: plain English letters only. A line break starts a line |
| `draw_text@(g@, f@, x, y, text$, color) → handle` | text in a font, in any language the font has |
| `font@(g@, file$, size) → handle` | a TTF or OTF font, `size` pixels high (1 to 1000). `0` when the file is missing or no font, or SDL3_ttf is not there. It goes with the game |

## Particles

Fire, smoke, sparks, rain and snow: many small things that are born, fly and fade. A **source** makes
them, all at once or in a flow, and one handle stands for all of them.

```basic
g@ = game_open@("Bang", 320, 200)
boom@ = particles@(g@)                          ' small white dots, in every direction
while game_step?(g@)
  if mouse_hit?(1) then particles_burst@(particles_move@(boom@, mouse_x(), mouse_y()), 60)
end while
game_close@(g@)
```

One source serves every explosion of its kind: make it before the loop, move it, burst again. What it
threw before goes its own way.

| function | what it answers |
| --- | --- |
| `particles@(g@) → handle` | a source of round dots, 8 pixels across and soft at the edge, as round at every size |
| `particles@(g@, file$) → handle` | a source of a picture, from the files `sprite@` reads |
| `particles_move@(p@, x, y) → handle` | where the next ones begin; at first 0, 0 |
| `particles_area@(p@, width, height) → handle` | anywhere in a box with that place at its centre; at first 0, 0, which is the place itself |
| `particles_burst@(p@, many) → handle` | so many now, 0 or more |
| `particles_flow@(p@, many) → handle` | so many a second from here on; 0 stops, 0.5 is one every two seconds. Asked again for the same it goes on |
| `particles_life@(p@, least, most) → handle` | how many seconds each lives, 0.01 to 60; at first 0.5, 1 |
| `particles_speed@(p@, least, most) → handle` | pixels a second, 0 to 10000; at first 40, 120 |
| `particles_angle@(p@, middle, width) → handle` | **the way they go**, in degrees: 0 to the right, 90 down, -90 or 270 up. `width`, 0 to 360, is how wide it opens; at first 0, 360, every way |
| `particles_pull@(p@, x, y) → handle` | pixels a second more, each second, -10000 to 10000: 0, 200 falls, 0, -50 rises; at first 0, 0 |
| `particles_scale@(p@, first, last) → handle` | times its picture or the dot, from its birth to its end; 0 hides, and no side grows past 16384; at first 1, 1 |
| `particles_opacity@(p@, first, last) → handle` | 0, not seen, to 255, solid; at first 255, 0 |
| `particles_tint@(p@, first, last) → handle` | its colours, as `sprite_tint@`; at first white, white |
| `particles_spin@(p@, least, most) → handle` | how fast its picture turns, in degrees a second, below 0 the other way. Unless both are 0 each begins at any angle; at first 0, 0, upright |
| `particles_blend@(p@, how$) → handle` | `"normal"`, `"light"` or `"shade"`, as [`sprite_blend@`](#light-and-shade) |
| `particles_layer@(p@, n) → handle` | among the sprites, as `sprite_layer@`; at first 0. In one layer, what was made later is in front, sprite or source |
| `particles_camera@(p@, across, down) → handle` | its share of the camera's way, as [`sprite_camera@`](#far-and-near) |
| `particles_pause@(p@, on) → handle` | they stand still, are still seen, and nothing flows; off, they go on |
| `particles_count(p@) → num` | how many there are now, seen or not |
| `particles_clear@(p@) → handle` | none any more. What flows goes on |
| `particles_free@(p@) → handle` | `0`. The source is gone, and its particles with it, at once |

**What a particle is, is decided when it is born**: a change of life, speed, angle, pull, scale, opacity,
tint, spin, area or place counts for those born after it. Blend, layer, camera and pause are of the
whole source.

**Least and most, first and last.** Between least and most each particle draws its own, so they differ;
either may be written first. From first to last all of them go, evenly over their life:
`particles_tint@(p@, 255, 16711680)` begins red and ends blue, every one. For confetti of many colours,
change the tint between bursts.

**They live in the world, not on their source.** A torch that is carried leaves its smoke behind. Those of
one step are born where the source is at that step, so a source that jumps draws no line, and one that
goes faster than 480 pixels a second leaves its dots apart.

**A step draws first and moves after**, by `game_delta`: a burst is seen first exactly where it was born.
From there a particle is at its place + speed × age + pull × age² / 2.

**Too many is not an error.** A game has 100,000 particles at most; those that would be more are not born.
Of a flow the youngest have the room there is.
Their random numbers are their own: `rnd` gives a game what it gave without them.

Those of rain are long and thin, so they need a picture. This one is 2 by 10, white:

```basic
g@ = game_open@("Rain", 320, 200)
rain@ = particles_area@(particles_move@(particles@(g@, "art/drop.png"), 160, -10), 320, 0)
particles_speed@(particles_angle@(rain@, 90, 0), 300, 400)      ' straight down
particles_life@(particles_opacity@(rain@, 120, 120), 0.8, 0.8)  ' long enough for 200 pixels
particles_camera@(rain@, 0, 0)                                  ' it rains in the window
particles_flow@(rain@, 150)
while game_step?(g@)
end while
game_close@(g@)
```

More to copy is in `examples/sparks.bas`: fireworks, a fire with its smoke, snow and a fountain,
each a part of the file that needs nothing from the rest. In a game with a camera, fireworks and
snow stay in the window; a fire and a fountain stay at their place in the world, and their parts say
where to draw what does not burn or flow.

## Keys, mouse and pads

They are what they were at the last `game_step?`. `down` is held; `hit` went down since the
step before, and is true for one step however long it is held.

| function | what it answers |
| --- | --- |
| `key_down?(name$) → bool`, `key_hit?(name$) → bool` | the key with that name, in any case: `"a"`, `"5"`, `"left"`, `"right"`, `"up"`, `"down"`, `"space"`, `"enter"`, `"esc"`, `"tab"`, `"backspace"`, `"f1"`, `"shift"`, `"ctrl"`, `"alt"` (either of the two), `"left shift"`, `"delete"`, `"pageup"`, or any [name SDL has](https://wiki.libsdl.org/SDL3/SDL_Keycode). A name that is no key **raises** |
| `mouse_x() → num`, `mouse_y() → num` | where the mouse is, in the game's own measure |
| `mouse_down?(n) → bool`, `mouse_hit?(n) → bool` | a button: 1 left, 2 right, 3 middle, 4 and 5 the others |
| `mouse_wheel() → num` | how far the wheel turned since the step before; up is more than 0 |
| `pad_count() → int` | how many game controllers are plugged in, up to 8. The first is 1; they may come and go |
| `pad_down?(n, button$) → bool`, `pad_hit?(n, button$) → bool` | a button by its place: `"south"` (A on an Xbox pad, the cross on a PlayStation one), `"east"`, `"west"`, `"north"`, `"up"`, `"down"`, `"left"`, `"right"`, `"start"`, `"back"`, `"guide"`, `"leftshoulder"`, `"rightshoulder"`, `"leftstick"`, `"rightstick"`. A pad that is not there presses nothing |
| `pad_axis(n, axis$) → num` | `"leftx"`, `"lefty"`, `"rightx"`, `"righty"` from -1 to 1, down and right being more, and 0 near the middle; `"lefttrigger"` and `"righttrigger"` from 0 to 1 |
| `pad_rumble?(n, strength, seconds) → bool` | the pad shakes, with a strength of 0 to 1 for up to 10 seconds, or until it is asked again; a strength or a time of 0 stops it, and so does closing the game. `false` when that pad is not there or cannot |

## Giving a game to somebody

```text
phosphor compile game.bas game.pbc
mkdir out
phosphor pack --no-console --assets art game.pbc out/Game.exe      # on Windows
phosphor pack --assets art game.pbc out/game                       # on Linux
phosphor pack --assets art game.pbc out/Game.app                   # on macOS
```

Run the line for your system: `pack` makes a program for the system it runs on, and for no other.

`--assets` copies a folder beside the program, under its own name, so `"art/ship.png"` is
found as it is written; it may be given more than once. The program cannot have the very name
of that folder: packing `art` with `out/art` fails, and the folder is not copied.
On macOS `Art` and `art` are one name too, unless the program is an `.app`, which keeps the
folder inside. The files of SDL go too, when the program calls anything of this page. On Windows and Linux the folder `out` is then what to
hand over, whole. On macOS everything goes inside `Game.app`, which `pack` signs for that machine;
[On a Mac](../getting-started.md#on-a-mac) says what another one needs.

Files are read from where they are: nobody has to be in the right folder for them to be
found. A game can have [charts, windows and boxes](../gui-components.md) before and after,
but not during:

- **A game is not a form.** A game does not open while a form is shown, and while it is open
  showing one **raises**, `app_run` too, and a `timer@` does not tick. `game_step?` **raises**
  inside an event of a form, and `game_open@` too: a button may note that the game is to be played, and the program
  plays it when the form is closed. Message boxes and file
  dialogs are fine.
- **`game_step?` is where time passes.** A program that works for a second between two steps
  has a window that is frozen for a second.
- **A time limit counts what is drawn.** With no graphics card a step takes time by the pixel,
  about eight times as much for one that is turned, and so does `game_save@`. The pixels of a
  step are the window's, which may be larger than the game, and those of a save the game's.
  When the time of the program is over in the middle of one it **raises** there, after the
  drawing it was at: a single large one may end that much later. A turned sprite or a full
  circle that is sure to take longer than what is left is not begun.
- **Under a sandbox** (`--sandbox`) pictures, fonts and sounds are read, and `game_save@` writes, only
  inside its root.

## How much it carries

At 60 steps a second there are 16.7 ms for each. With 1,000 sprites, each held by a record,
moved, read back and bounced off the walls by the program, a step took 2.2 ms on a Windows
PC, 1.8 ms on a Mac mini M1 and 4.2 ms on a Linux with no graphics card; with 4,000, 6.9,
6.3 and 15.4 ms (2026-12-28). The program's own loop is most of it on the first two, so what
counts is how many sprites the program touches, not how many there are.

10,000 particles keep 60 steps a second on that PC with its card and without it, and 30,000 with it. All
100,000 took 25 ms a step with it, and 65 without (320 by 240, dots of 8, 2026-12-29).

A map costs what is in sight and not what it holds: one of 2,000 by 2,000, with 14,400 tiles
on the screen, keeps 60 steps a second on that PC with its card and without it.

A game's pictures, sprites, sources, maps and sounds may hold 1024 MB, each picture up to 16384 on a side; past
that `sprite@` **raises**. A picture weighs its width × height × 4 bytes, whatever its file does.
