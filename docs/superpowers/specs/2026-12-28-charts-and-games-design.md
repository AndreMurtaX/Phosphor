# Charts, images and 2D games — design

Status: **approved by the owner on 2026-12-28**, with a stage 0 before it:
[a more comfortable language](2026-12-28-language-comfort-design.md). **Built: stages 0 to 5**, and
merged on 2026-12-29 by the owner's decision, games and sound after four rounds of judges and
maps and SVG before any ([the record](../plans/2026-12-28-productions-and-judges.md)). Open:
stage 6, video.

## Intent

Let a BASIC program draw real charts, work with images, and be a 2D game that runs
unchanged on Windows, Linux and macOS (Apple silicon). A game should read like BASIC:
short, top to bottom, no callbacks needed.

This reverses one non-goal of the evolution design of the same day ("sprites and
sound"), by the owner's decision.

**Goals.** Charts from TAChart; images, transparency and PNG on the canvas; GPU
sprites, animation, collision, keyboard, mouse, gamepad, sound, music, tile maps, SVG.

**Non-goals.** 3D, shaders, a physics engine, networking for games, an editor,
Android/iOS/web, Intel Macs. Video is stage 6 and gets its own design, or none.

**Anti-goals.** An engine that knows SDL exists. A `phosphor` that needs SDL to run a
program that draws nothing. Per-pixel work left to BASIC.

## Approaches

| | For | Against |
|---|---|---|
| **SDL3 (chosen by the owner)** | GPU 2D on Direct3D, Vulkan, Metal and OpenGL; gamepads; audio; zlib licence; loaded at run time | a second window system beside the LCL |
| raylib | smaller API | OpenGL only, which Apple deprecated |
| Castle Game Engine | written in Pascal | an engine and an editor, far more than an embedded library |
| The LCL canvas | nothing new to ship | CPU drawing; no gamepad, no audio |

## Constraints

- `engine/` does not change. Charts and canvas images are GUI libraries under
  `host/gui/libs/`; the game library is a package beside the SQLite one, `PhosphorGameLib`.
- Free Pascal. We write our own small header unit with only the calls we use, from
  SDL's public headers, with its zlib notice in `THIRD-PARTY.md`.
- Three libraries, each loaded on first need: SDL3, SDL3_ttf and, with stage 4,
  SDL3_mixer. All are zlib-licensed. Minimum versions: 3.4.0, 3.2.0, 3.2.0. SDL3_image was
  a fourth until stage 1 left a picture reader of our own (`PhosphorPicture`), which the
  sandbox and the budget already watch: a game reads its pictures with that.
- Ubuntu 24.04 has no SDL3 package. So the release archives **carry these
  libraries** beside the program on all three systems: SDL's own binaries on Windows
  and macOS, built from its source in the release job on Linux. They are looked for
  beside the program first, then on the system.
- **SDL never opens a file.** Phosphor reads it, through the sandbox gate, and hands
  SDL the bytes. Picture sizes are read from the header and charged before decoding.
- **The game package does not use the LCL**, so an embedder can have games without a
  GUI. It keeps its own 1 GB ledger, the same limit as the GUI's and not shared with
  it. The one door between them, a sprite from a canvas bitmap, is a small unit on the
  GUI side, registered only when both are present.
- Floating-point traps are masked around calls into SDL and restored after: graphics
  drivers raise them freely.
- The time ceiling keeps working: waiting for the next frame goes through the budget.
- `phosphor serve` does not register the game names, as it does not the GUI's.

## Rules every new function follows

- A name's suffix is its return type. A setter answers its handle, so calls chain.
- Colours are the numbers the canvas already uses (`$00BBGGRR`). Opacity is always a
  separate number, 0 (invisible) to 255 (solid).
- Angles are degrees, clockwise. Sizes and positions are pixels, fractions allowed.
- Indexes start at 1.
- Something the environment refuses (no library, a missing or damaged file, no audio
  device) is recorded in `game_error()` / `game_errmsg$()`, sticky until
  `game_clearerror()`, as `gui_error()` is. A constructor that fails answers handle 0.
- A handle that is 0, freed or of another kind is `game_error()` 1 and the call does
  nothing, as in the GUI: a missing picture is a sprite that does not show, not a crash.
- `game_close@` frees every sprite, font, sound and map made from that game.
- A wrong argument (negative size, unknown key name) is a catchable BASIC error.

## Stage 1 — charts and images

No SDL here. Charts use TAChart, which ships with Lazarus under the same licence as the
LCL.

```
chart@(parent@)                      chart_title@(c@, text$)
chart_legend@(c@, on)                chart_axistitles@(c@, x$, y$)
chart_series@(c@, kind$, title$)     kind$: "line" "bar" "area" "scatter" "pie"
series_add@(s@, x, y)                series_addlabel@(s@, x, y, label$)
series_color@(s@, color)             series_clear@(s@)
series_count(s@)                     chart_draw@(c@, bm@)
```

`chart_draw@` paints the chart on a bitmap at the bitmap's size, so a report can save
a chart without showing a window. On Linux creating the chart still needs a display,
as every control does.

```
bitmap_load@(path$)                  PNG, JPEG, BMP, GIF (first frame)
bitmap_save@(bm@, path$)             .png .jpg .bmp, by extension
canvas_draw@(bm@, src@, x, y)
canvas_draw@(bm@, src@, x, y, w, h, opacity)
```

```
bitmap_transparent@(bm@, color)      every pixel of that colour becomes transparent
bitmap_flatten@(bm@, color)          makes it opaque over that colour
```

A bitmap from `bitmap@(w, h)` is opaque, as today. One loaded with transparency, or
given it by `bitmap_transparent@`, is a **source**: `canvas_draw@` from it, saving it
as PNG and making a sprite of it all keep the transparency, and drawing ON it is
refused (`gui_error`) until it is flattened, because the three widgetsets do not agree
on what the ordinary drawing calls do to it. So a sprite can be drawn in code: paint on
an opaque bitmap, then name its background colour.

Example shipped: a sales report (`sales_chart`), which also saves its chart as a PNG.

## Stage 2 — the SDL3 prototype

Throwaway code, on the three systems. It answers these, and the answers are written
into this document before stage 3:

1. Can an SDL window live in the `phosphor` binary, whose LCL is already up? The risk
   is macOS, where both want to own the application object.
2. Do `msgbox` and the file dialogs still work while a game window is open?
3. Do the masked traps hold with a real driver on each system?
4. How many sprites, moved from BASIC, hold 60 frames a second? The target is 1,000 on
   the Mac mini and on the owner's PC.
5. Does a packed game find its libraries, signed `.app` included?

What each failure means:

- **1.** A program that names a game function starts without the LCL, on all three
  systems so that it behaves alike; the compiled program tells the host before it runs.
  In it GUI names answer an error, a sprite cannot come from a canvas bitmap, and
  `game_message@` (SDL's own message box) is added. The REPL keeps the GUI and refuses
  `game_open@`. If even that fails, stop and come back to the owner.
- **2.** `game_message@` is added and the others are refused while a game is open.
- **3.** Stop and come back to the owner: a driver that kills the program is no base.
- **4.** `sprite_velocity@(s@, dx, dy)` is added, so the package moves sprites and
  BASIC only decides. Under 300 moved from BASIC, come back to the owner.
- **5.** Packaging is solved before stage 3 starts.

### What the prototype answered (2026-12-28, SDL 3.4.22)

1. **Yes.** SDL and the LCL share the process on the three systems. On macOS SDL keeps
   the application object it finds and reads the events itself. One thing is ours to do:
   `game_open@` calls `MacActivate`, or the window never gets the keyboard and SDL drops
   every key.
2. **Yes.** A modal LCL dialog opened over a running game showed, answered and closed on
   Linux and macOS, and the game went on. On Windows it was not opened (it was the
   owner's desktop); the GUI tests of stage 3 do it in the CI. `game_message@` is not
   needed.
3. **Yes**, with Direct3D 11, Metal and OpenGL: masked around each call, and `1 / 0` is
   still an error afterwards.
4. **1,000 sprites fit many times over.** Each held by a record, moved, read back and
   bounced from BASIC, at 60 frames a second a frame has 16.7 ms:

   | | BASIC | whole frame |
   |---|---|---|
   | the owner's PC, Direct3D 11 | 1.7 ms | 2.2 ms |
   | Mac mini M1, Metal | 1.6 ms | 1.8 ms |
   | Ubuntu 24.04, no GPU | 1.5 ms | 4.2 ms |

   4,000 take 6.9, 6.3 and 15.4 ms. `sprite_velocity@` is not needed.
5. **Yes.** Beside the program on Windows and Linux; in `Contents/Frameworks` of a `.app`,
   signed after the copy (`codesign --verify --deep --strict` passes).

And two things nobody had asked:

- **SDL has a driver with no window** (`dummy`, with the `software` renderer), on every
  system and with no display. The game tests run on it: exact pixels, no window on
  anybody's desktop. A machine without a display gets its sibling, `offscreen`, without
  asking, so `game_open@` refuses either unless `SDL_VIDEO_DRIVER` asked for it.
- **The library built on Linux needs only libc**; X11, Wayland and the audio servers are
  loaded when present. The release job needs their headers, ALSA's, PulseAudio's and
  udev's included, or that driver is silently left out.

## Stage 3 — window, sprites, input

**The loop belongs to the program.** `game_step?` shows what was drawn, waits for the
next frame, reads the input, and answers `false` once the window has been closed.

```
rem  Catch the stars.
g@ = game_open@("Stars", 640, 480)
ship@ = sprite@(g@, "ship.png")
star@ = sprite@(g@, "star.png")
sprite_move@(ship@, 320, 440)
sprite_move@(star@, 100, 0)
score = 0

while game_step?(g@)
  dt = game_delta(g@)
  if key_down?("left") then sprite_moveby@(ship@, -300 * dt, 0)
  if key_down?("right") then sprite_moveby@(ship@, 300 * dt, 0)
  sprite_moveby@(star@, 0, 200 * dt)
  sprite_turn@(star@, 90 * dt)

  if sprite_hits?(ship@, star@) then
    score = score + 1
    sprite_move@(star@, 20 + rnd() * 600, 0)
  endif
  if sprite_y(star@) > 480 then sprite_move@(star@, 20 + rnd() * 600, 0)

  draw_text@(g@, 10, 10, "Score: " + str$(score), 16777215)
endwhile
game_close@(g@)
```

**Window**

```
game_available?()                     whether SDL3 loads
game_open@(title$, w, h)             one at a time; a second is an error
game_step?(g@)                        game_close@(g@)
game_delta(g@)                       seconds since the last step, at most 0.1
game_fps(g@)                         game_width(g@)   game_height(g@)
game_background@(g@, color)          game_fullscreen@(g@, on)
game_smooth@(g@, on)                 off keeps pixel art sharp; on by default
game_camera@(g@, x, y)               the world point at the window's top left
game_save@(g@, path$)                the last frame, as a PNG
```

**60 frames a second, on every machine**, whatever the monitor's rate: a program that
moves 2 pixels a step runs at the same speed everywhere. A slower machine gives a
larger `game_delta`.

**A game is not a form.** `game_open@` is an error while a form is shown, and so are
showing a form, `app_run()` or `game_step?` from a GUI event handler while a game is
open. GUI timers do not tick during a game. Message and file dialogs are the exception.

**Where a game's files are.** A relative name given to a game function starts at the
program's own folder, not the current one: the folder of the `.bas`, or of the packed
program (`Contents/Resources` inside a `.app`). `game_folder$()` answers it. The sandbox
judges the resulting path as any other. `pack --assets <folder>` copies the pictures
and sounds there, and signs the `.app` after. A program that names a game function also
gets the SDL libraries copied beside it; if `pack` finds none it refuses and says so.

`w` and `h` are the game's own size. The window can be resized and the picture scales
with it, bars at the sides; coordinates, mouse included, never change.

**Sprites**

```
sprite@(g@, path$)                   sprite@(g@, bm@)  from a canvas bitmap
sprite_move@(s@, x, y)               x, y is the sprite's CENTRE
sprite_moveby@(s@, dx, dy)           sprite_x(s@)   sprite_y(s@)
sprite_angle@(s@, deg)               sprite_turn@(s@, deg)   sprite_angle(s@)
sprite_scale@(s@, factor)            sprite_scale(s@)
sprite_flip@(s@, horizontal, vertical)
sprite_opacity@(s@, 0..255)          sprite_tint@(s@, color)
sprite_layer@(s@, n)                 higher is in front; ties by creation order
sprite_visible@(s@, on)              sprite_visible?(s@)
sprite_width(s@)  sprite_height(s@)  as drawn: scale counts, rotation does not
sprite_copy@(s@)                     shares the picture
sprite_free@(s@)
```

Every visible sprite is drawn by `game_step?`. The order is: background, tile maps,
sprites by layer, then what the `draw_*` calls asked for since the last step, on top
and not moved by the camera.

**Animation**: one picture holding equal frames, left to right and top to bottom.

```
sprite_frames@(s@, width, height)    sprite_frame@(s@, n)   sprite_frame(s@)
sprite_play@(s@, first, last, fps, loop)
sprite_stop@(s@)                     sprite_playing?(s@)
```

**Collision**

```
sprite_hits?(a@, b@)                  rotation and scale counted
sprite_hitbox@(s@, w, h)             smaller than the picture, same centre
sprite_hitcircle@(s@, radius)
sprite_tag@(s@, tag$)                sprite_tag$(s@)
sprite_firsthit@(s@, tag$)           the first sprite with that tag it hits, or 0
```

Boxes and circles only. A hidden sprite hits nothing.

**Drawing**: `draw_line@`, `draw_rect@`, `draw_fillrect@`, `draw_circle@`,
`draw_fillcircle@`, each `(g@, …, color)`; `draw_text@(g@, x, y, text$, color)` with the
8 × 8 font SDL has built in, ASCII only. With a font, any UTF-8 text:
`font@(g@, path$, size)` and `draw_text@(g@, font@, x, y, text$, color)`.

**Input**, read by `game_step?`. "Hit" means pressed since the previous step.

```
key_down?(name$)      key_hit?(name$)        "left" "space" "enter" "escape" "a" "f1" …
mouse_x()  mouse_y()  mouse_down?(n)  mouse_hit?(n)  mouse_wheel()
pad_count()  pad_down?(p, button$)  pad_hit?(p, button$)  pad_axis(p, axis$)  -1 .. 1
```

Key names are the key's label in the user's layout. Buttons are named by position
("south", "east", "west", "north", "start", …), since each maker prints other letters.

Example shipped: a small complete game (`stars`), its art drawn for it.

## Stage 4 — audio

```
sound@(g@, path$)        sound_play@(s@)   sound_play@(s@, volume, pan)
sound_stop@(s@)          music_play@(g@, path$, loop)   music_stop@(g@)
music_pause@(g@, on)     music_volume@(g@, 0..100)      game_volume@(g@, 0..100)
sound_free@(s@)          sound_playing?(s@)             music_playing?(g@)
```

WAV, OGG, MP3 and FLAC, by the readers inside SDL3_mixer, so that no other library goes
with a game. `volume` is 0 to 100 and `pan` -100 to 100. A sound may overlap itself. A machine with no audio device plays
silently and records it in `game_error()`; the game goes on.

## Stage 5 — SVG and tile maps

`sprite_svg@(g@, path$, w, h)` draws the SVG once at that size and makes a sprite of
it; from there the GPU scales and turns it. With SDL3_image gone (above), the reader is stage 5's to choose;
it covers shapes and paths, and the document will list what it leaves out, measured on real files.

```
tilemap@(g@, path$, tilew, tileh, columns, rows)    path$ is the picture of tiles
tilemap_set@(m@, col, row, tile)   tilemap_get(m@, col, row)     0 is empty
tilemap_load@(m@, csv$)            the text of a CSV, as map editors export
tilemap_solid@(m@, tile, on)       sprite_hitsmap?(s@, m@)
tilemap_free@(m@)
```

As built: the reader is our own (`host/packages/PhosphorSvg.pas`), with no library.
`tilemap_free@` was not in the first list; without it a program could not go from one level
to another of a different size. Columns and rows count from 1. A CSV with a -1 in it counts
tiles from 0, which is how Tiled exports.

## Proof

- **Two ways to test without a person.** `SDL_VIDEO_DRIVER=dummy` with
  `SDL_RENDER_DRIVER=software` makes `game_open@` draw in memory: no window. (Planned as a
  switch of our own; SDL had one.) Test-only functions in the test host press keys
  and read pixels back.
- Pixels are asserted on flat colours away from edges; expected values come from the
  arithmetic, not from a run.
- Collision is checked against a second, brute-force answer over a grid of angles,
  scales and distances.
- Missing library, missing file, damaged file, huge declared size, freed handle and
  sandboxed path each have a test, in both the PowerShell and the bash runner.
- Every gate applies: coverage, sandbox, budget, suffix, reference, crossrefs.
- What a machine cannot judge (does it look and sound right) the owner sees in the
  example of each stage, on Windows and the Mac.

## Documentation

Written in English, the project's primary language, and part of each stage rather
than a task for the end:

- a page per library under `docs/libraries/` (charts, canvas images, game, audio), every
  function with its errors and a working example, and the function reference;
- a tutorial that builds the example game step by step;
- README (what Phosphor can do), getting started and building (where the SDL3 libraries
  come from on each system), architecture, `THIRD-PARTY.md`, and the changelog;
- the GUI component page, which today lists images on the canvas and animation as absent.

## Delivery

Each stage ends merged, documented, green on the three systems, with its example.
Stages 1 and 2 are independent. Work starts after `macos-1` is in `main`.

## Left to the builder

Internal structure, batching, texture atlases, the exact key-name list, the numbers of
`game_error()`, and what the example game looks like.
