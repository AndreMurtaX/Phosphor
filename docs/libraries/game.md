# game — a window, sprites, keys and pads

`host/packages/PhosphorGameLib.pas` · 67 functions · opt-in host package, linked into
the shipped host (not into `phosphor serve`)

## What it is for

A 2D game: a window drawn by the graphics card, pictures that move, turn, grow and
fade in it, and the keyboard, the mouse and game controllers. [SDL3](https://libsdl.org)
does the drawing; what a program sees is this:

```basic
g@ = game_open@("Hello", 320, 200)          : rem the game is 320 by 200 whatever the window
ship@ = sprite@(g@, "art/ship.png")         : rem art is beside the program
sprite_move@(ship@, 160, 100)

while game_step?(g@)                        : rem shows a picture, waits for the next one
  if key_down?("left") then sprite_moveby@(ship@, -120 * game_delta(g@), 0)
  if key_down?("right") then sprite_moveby@(ship@, 120 * game_delta(g@), 0)
  if key_hit?("escape") then break
  draw_text@(g@, 4, 4, "arrows move it", 16777215)
endwhile
game_close@(g@)
```

Sounds and music have [a page of their own](game-audio.md). `examples/stars.bas` is a whole
game in about 150 lines.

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
| `game_open@(title$, width, height) → handle` | the game, its window open. `width` and `height`, 1 to 16384, are the size the program draws in: the window starts at that size or at what fits the screen, the player may resize it, and the picture grows with it, keeping its shape between bars. One game at a time: a second **raises**. `0` where it cannot be: `game_error()` `4` with no SDL, `5` with no display |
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
| `sprite_visible@(s@, on) → handle` | shown or hidden. A hidden one hits nothing |
| `sprite_visible?(s@) → bool` | whether it is shown |
| `sprite_width(s@) → num`, `sprite_height(s@) → num` | its size as drawn, before it is turned |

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

## Drawings

In front of the sprites, in the order they are asked for, for one step. `x` and `y` are of
the window: `game_camera@` does not move them. Each answers `g@`.

| function | what it draws |
| --- | --- |
| `draw_line@(g@, x1, y1, x2, y2, color) → handle` | a line, one pixel thick |
| `draw_rect@(g@, x, y, width, height, color) → handle` | the edge of a box, from its top left corner |
| `draw_fillrect@(g@, x, y, width, height, color) → handle` | a full one |
| `draw_circle@(g@, x, y, radius, color) → handle` | the edge of a circle, from its centre |
| `draw_fillcircle@(g@, x, y, radius, color) → handle` | a full one |
| `draw_text@(g@, x, y, text$, color) → handle` | text in letters of 8 by 8 that need no file: plain English letters only. A line break starts a line |
| `draw_text@(g@, f@, x, y, text$, color) → handle` | text in a font, in any language the font has |
| `font@(g@, file$, size) → handle` | a TTF or OTF font, `size` pixels high (1 to 1000). `0` when the file is missing or no font, or SDL3_ttf is not there. It goes with the game |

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

## Giving a game to somebody

```text
phosphor compile game.bas game.pbc
mkdir out
phosphor pack --no-console --assets art game.pbc out/Game.exe
```

`--assets` copies a folder beside the program, under its own name, so `"art/ship.png"` is
found as it is written; it may be given more than once. The files of SDL go too, when the
program calls anything of this page. On Windows and Linux the folder `out` is then what to
hand over, whole. On macOS, `pack … Game.app` puts everything inside the application and signs it.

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
  about eight times as much for one that is turned, and so does `game_save@`. When the time
  of the program is over in the middle of one it **raises** there, after the drawing it was
  at; a single drawing that would take longer than what is left is not begun.
- **Under a sandbox** (`--sandbox`) pictures, fonts and sounds are read, and `game_save@` writes, only
  inside its root.

## How much it carries

At 60 steps a second there are 16.7 ms for each. With 1,000 sprites, each held by a record,
moved, read back and bounced off the walls by the program, a step took 2.2 ms on a Windows
PC, 1.8 ms on a Mac mini M1 and 4.2 ms on a Linux with no graphics card; with 4,000, 6.9,
6.3 and 15.4 ms (2026-12-28). The program's own loop is most of it on the first two, so what
counts is how many sprites the program touches, not how many there are.

A game's pictures, sprites and sounds may hold 1024 MB, each picture up to 16384 on a side; past
that `sprite@` **raises**. A picture weighs its width × height × 4 bytes, whatever its file does.
