# Phosphor's icons

![Phosphor](logo-on-light.svg)

**The mark** is a P whose bowl is a picture tube seen from the front, sides bulging,
with the terminal's cursor at its foot. The colours are those of the phosphors real
tubes were coated with, by their registered names, and each has one meaning:

| phosphor | colour | what it says here |
| --- | --- | --- |
| P1, green | `#2BE57B` | the language: Phosphor and its source |
| P3, amber | `#FFA62B` | the cursor, and what the compiler made |
| P4, white | `#B9D3E6` | the editor |
| unlit glass | `#050D0A` | the ground they are seen on |

| file | use it for |
| --- | --- |
| `phosphor` | the interpreter: `phosphor.exe` and the windows of a program run by it |
| `phosphor-program` | a program made with `pack`: its windows wear it |
| `phosphor-ide` | the editor |
| `phosphor-bas` | a `.bas` file |
| `phosphor-pbc` | a `.pbc` file |
| `mark`, `mark-mono` | the mark alone; `mark-mono` takes the colour of the text around it |
| `logo-on-light`, `logo-on-dark` | the mark and the name, for a page |

Each icon is an `.svg`, the same drawing for 24 pixels and less (`-small.svg`, thicker,
on the grid of a 16-pixel icon), a 256-pixel `.png`, an `.ico` (Windows, 16 to 256) and
an `.icns` (macOS). `phosphor.res` holds the two that go inside the executable.

All of them come from [make_icons.py](make_icons.py): change the drawing there and run it,
never a file beside it. The licence is the project's, MIT.
