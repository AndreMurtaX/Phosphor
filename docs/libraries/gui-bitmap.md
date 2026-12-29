# gui-bitmap — picture files, transparency, and drawing one picture on another

`host/gui/libs/PhosphorBitmapLib.pas` · 6 functions · GUI package: registered
whenever the host can bring a widgetset up

## What it is for

`bitmap@(w, h)` and the `canvas_*` calls that draw on it are in
[gui-canvas](gui-canvas.md). This adds what makes a bitmap a picture: loading and saving
files, a transparent background, and drawing one bitmap on another surface at any size
and opacity.

**A bitmap with transparency is a source: you draw from it, not on it.** `bitmap@`
gives an opaque one. `bitmap_transparent@`, or loading a file that has transparency,
makes it a source, and the `canvas_*` calls then refuse to draw on it (`gui_error()`
`1`) until `bitmap_flatten@` makes it opaque again. To draw a figure in code, paint it
on a colour it does not use, then name that colour:

```basic
s@ = bitmap@(32, 32)
canvas_brushcolor@(s@, 16711935)      : rem magenta, the background
canvas_clear@(s@)
canvas_brushcolor@(s@, 255)
canvas_ellipse@(s@, 2, 2, 30, 30)
bitmap_transparent@(s@, 16711935)
bitmap_save@(s@, "ball.png")

scene@ = bitmap@(200, 100)
canvas_brushcolor@(scene@, 65280)
canvas_clear@(scene@)
canvas_draw@(scene@, s@, 10, 10)                    : rem as it is
canvas_draw@(scene@, s@, 60, 10, 64, 64, 128)       : rem twice the size, half faded
```

On macOS the edge of a curve is a blend of the two colours, so a rim of the background
stays round a figure made this way; draw it with straight edges, or in a colour near the
one it will be seen on.

## Functions

| function | what it answers |
| --- | --- |
| `bitmap_load@(path$) → handle` | the picture in a PNG, JPEG, BMP or GIF file, the first frame of an animation. What the file holds decides, not its name. When it cannot, handle `0` and `gui_error()`: `6` no such file (or one outside the sandbox), `7` not a picture, or a damaged one. A picture too large for the host's memory limit for pictures **raises** a catchable error before it is decoded |
| `bitmap_save@(bm@, path$) → handle` | `bm@`, written as `.png`, `.jpg`/`.jpeg` or `.bmp`, by the extension. Any other extension **raises**, and so does a bitmap with transparency saved as anything but PNG. `gui_error()` `7` when the file cannot be written. A picture that fails to encode leaves the old file as it was |
| `bitmap_transparent@(bm@, color) → handle` | `bm@`, with every pixel of exactly that colour transparent. Called again, it adds a colour |
| `bitmap_flatten@(bm@, color) → handle` | `bm@`, opaque, over that colour. An opaque one is left alone |
| `bitmap_istransparent?(bm@) → bool` | whether any of it is transparent |
| `canvas_draw@(surf@, bm@, x, y) → handle` | `surf@`, with `bm@` drawn on it, its top left at `(x, y)`. `surf@` is anything `canvas_*` draws on: a bitmap, a `paintbox@`, a grid |
| `canvas_draw@(surf@, bm@, x, y, w, h, opacity) → handle` | the same, stretched to `w` by `h`. `opacity` goes from 0, nothing, to 255, solid. A negative size or another opacity **raises** |

## Notes

- **The same file gives the same pixels on every system**: Phosphor decodes PNG, GIF and
  BMP itself, and Free Pascal decodes JPEG. The desktop is not asked.
- **A damaged file is no picture**, not half of one: a PNG whose checksum is wrong, a GIF
  or a JPEG cut short. A BMP of 32 bits is opaque unless its header says that the fourth
  byte is opacity.
- **Cost.** A bitmap with transparency counts for a little over two against the budget
  `bitmap@` describes, because a copy is kept to draw from. While a file is read its
  pixels are in memory a second time, for a moment; that is not counted.
- **`image_setbitmap@` and `imagelist_addbitmap`** take a bitmap with transparency too.
