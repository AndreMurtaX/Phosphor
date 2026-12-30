# Seeing a program with a window: `phosphor look`

`phosphor look` runs a program that opens a window, or a game, takes pictures of it, and
ends it. **Nothing shows on the screen, nothing takes the keyboard, and a game makes no sound.**
It is for a test, for a tool, and for an AI that writes a program and wants to see what
came out.

```
phosphor look clock.bas --to pictures
```

```
look: 1.png, "Clock", 320 by 240
```

The picture is `pictures/1.png`. Those lines are on stderr, each beginning with `look: `;
what the program prints is on stdout, as always.

## Steps

`--do` says what to do, in order, with `;` between the steps. Without it: `wait 1; picture`.

```
phosphor look form.bas --to pictures --do "click 60 57; type Ana; key enter; picture"
```

| step | what it does |
| --- | --- |
| `wait 1.5` | lets the program go on for so many seconds |
| `picture` | saves what is shown now, as `1.png`, `2.png` and so on, at most 20 |
| `key left` | presses a key and lets it go; `key left 0.5` holds it for half a second |
| `click 120 80` | clicks there: across and down, in pixels of the picture |
| `type some words` | writes them in what has the focus, up to the next `;`. A control character is refused |

A key is a letter, a digit, `left`, `right`, `up`, `down`, `space`, `enter`, `esc`, `tab`,
`backspace`, `delete`, `insert`, `home`, `end`, `pageup`, `pagedown`, `shift`, `ctrl`, `alt`, or
`f1` to `f12`. At most 200 steps.

**The place of a click is taken from a picture of the same system.** On Windows and macOS the
title of the window is in the picture, and on Linux it is not. So take a picture first, and
then click. After a click, a key or a `type`, the program has a tenth of a second to answer.

The seconds of a game are counted in its steps, 60 for each, and not by the clock, and
`game_delta` is always a sixtieth: on a slow machine the same step shows the same moment,
later. What the program itself reads from the clock is the real time.

With more than one window, the picture, the keys and the clicks are of the one in front.

## Options

| option | |
| --- | --- |
| `--to <folder>` | where the pictures go; made if it is not there. A picture with the same name is replaced |
| `--do "<steps>"` | the steps |
| `--for <seconds>` | the most it may take, from 1 to 300; 30 when not given. Steps that take more than that less one second, which is for the program to begin, are refused |
| `--sandbox <folder>` | keeps the paths the program names inside that folder |
| `--no-network` | every request to the network fails |

What comes after the file is the program's, as in any run.

## How it ends

| | exit code |
| --- | --- |
| every step was done | 0 |
| the program ended before that | its own, and a line that says before which step |
| the seconds of `--for` went by | 1, and a line that says at which step |
| a wrong option or step, steps that take too long, or no such program | 2, and nothing ran |
| a picture could not be written | 2 |

The program is ended where it is: what comes after its last step does not run.

A game that cannot open because SDL is not there is said too, in a line that begins with
`look: a game did not open:`. The program goes on, with what `game_open@` gave it.

## What waits for a person

A message box gets OK, or Yes when it asks; an input box gets the text it came with; a dialog
of files, colors or fonts gets Cancel. A line says what was asked and what it got.

`copytext$` and `pastetext$` have a clipboard of their own here, empty at the beginning: the
one of the person is not read and not changed.

## On each system

- **Windows**: the window is on a desktop of its own. A program that a tool already started on
  a desktop whose name begins with `phosphor-look` stays on that one.
- **Linux**: a window needs a display, and on a machine without one, `xvfb-run -a phosphor look`
  gives it one; without it `form@` is no function, and a line says that there is no display.
  A game needs none.
- **macOS**: a window needs you logged in at the screen. A game does not.

A game needs SDL beside `phosphor`, as in any run ([libraries/game.md](libraries/game.md)).

## What it does not do

Menus, dragging, the wheel, the other buttons of the mouse, game pads, sound, and a video.
An icon in the notification area is not shown. The open list of a combo box is not in the
picture; on Linux and macOS it does not open at all, and after a click there `key down` and
`key up` choose in it. A menu is not in the picture either: on Linux `key down` and `key enter`
choose in it after a click, and on Windows and macOS it does not open.
A program made with `phosphor pack` has no `look`: look at its source.
