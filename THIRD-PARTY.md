# Code by other people

Phosphor is MIT licensed ([LICENSE](LICENSE)). What is in this repository and was
written by somebody else is listed here.

## TRegExpr 0.987

- **Where:** `engine/libs/vendor/regexpr.inc`, compiled only for macOS on Apple
  silicon. Everywhere else the unit that comes with Free Pascal is used.
- **Whose:** Partial Copyright (c) 2004 Andrey V. Sorokin,
  <https://sorokin.engineer/>.
- **Altered:** yes, marked at its first line. The limits of a counted repeat
  (`{n,m}`) are read at the alignment they were written at; the original reads
  them wrongly on that processor. `engine/libs/PhosphorRegExpr.pas` has the detail.
- **License:** the author's own, or the modified LGPL with the static linking
  exception that Free Pascal's run-time library uses. Both are at the head of the
  file.

## SDL3, SDL3_ttf and SDL3_mixer

- **Where:** not in this repository. The releases carry their compiled libraries beside
  `phosphor`, and `phosphor pack` copies them beside a game.
- **Whose:** Copyright (C) 1997-2026 Sam Lantinga and contributors,
  <https://libsdl.org>.
- **Altered:** no.
- **License:** zlib. It asks for no notice in a program that is given away; it asks that
  nobody claim to have written them. SDL3_ttf holds FreeType (the FreeType License) and
  HarfBuzz (the Old MIT license) in the Windows and macOS builds: *portions of this software
  are copyright The FreeType Project (<https://freetype.org>). All rights reserved.*
  SDL3_mixer reads its formats with stb_vorbis, dr_mp3 and dr_flac, which are in the public
  domain. The Windows archive of SDL3_mixer also holds optional libraries for other formats:
  they are not taken.

A built `phosphor` also links the run-time library of Free Pascal, and the LCL and
TAChart of Lazarus, under that same modified LGPL.
