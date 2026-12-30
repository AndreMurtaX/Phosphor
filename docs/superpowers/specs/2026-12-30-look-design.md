# `phosphor look`: a program with a window, seen by who is not in front of it

Written 2026-12-30. For the assistant of Phosphor IDE, whose AI writes a program with a
window or a game and has no way to see what came out. Of use to a test, too.

## What it does

    phosphor look <file.bas> --to <folder> [--do "<steps>"] [--for <seconds>]
                  [--sandbox <folder>] [--no-network] [-- args...]

Runs the program, takes the pictures that the steps ask for as `1.png`, `2.png`... in
`--to`, and ends it. **Nothing shows on the screen, nothing takes the keyboard, and no
sound is heard.**

Steps, separated by `;`, in order. Without `--do`: `wait 1; picture`.

| Step | |
|---|---|
| `wait 1.5` | seconds of the program |
| `picture` | what its front window, or its game, shows now |
| `key left` / `key left 0.5` | press and let go / hold so many seconds; the names are those of `key_down?` |
| `click 120 80` | in pixels of the last picture |
| `type some words` | in what has the focus; up to the next `;` |

Each step says on stderr what came of it, one line that begins with `look: `:
`look: 1.png, "Clock", 320 by 240`. The program's own output goes where it always goes.

## How it ends

| | exit |
|---|---|
| every step was done | 0 |
| the program ended before: `look: the program ended before step 3` | its own |
| `--for` seconds went by (30, at most 300) | 1, `look: stopped after 30 s, at step 2` |
| an option or a step that is wrong, or no way to draw on this machine | 2, and nothing ran |

## Decisions

- **A game's time is counted in steps, 60 a second,** not by the clock: a machine with no
  graphics card reaches the same moment of the game, later. A window's time is the clock's.
- **A game draws in memory** with SDL's `dummy` driver, which the tests of the package have
  used from the first day: the same pixels on every machine. Its keys go through SDL's own
  queue, so `key_hit?` and `key_down?` see what they would see of a person.
- **A window is a real one, where nobody sees it:**
  - Windows: on a desktop of its own. Proven before this was written: it draws, answers a
    click and takes text there, and `PrintWindow` with `PW_RENDERFULLCONTENT` pictures it.
    When the process is already on a desktop called `phosphor-look...`, it uses that one: who
    confines a program may not let it make desktops.
  - Linux: on the display it is given, with an empty shape, so there is nothing to see or
    to point at, and out of the window manager's hands. No display: only a game can be
    seen, and it says so, naming `xvfb-run`.
  - macOS: transparent, with no icon in the Dock and never active.
- **A dialog that waits for a person is answered:** a message box with its first button, an
  input with its default, a file dialog with Cancel. `look: ` says what it said. The seams
  are the three of `PhosphorDialogLib`.
- **It ends the process,** and does not ask the program to: a loop that never looks at
  `game_step?` would go on.

## Not in it

Video, sound, pads, more than one window in a picture, dragging, a program that was packed.

## Proof

A test per step on each system: the picture of a game and of a window is read back and a
pixel asked; a click changes a caption; a key moves a sprite; an endless loop ends at
`--for`; a program with an error ends with its code. Nothing visible is asserted by asking
the system which window has the keyboard, before and after.
