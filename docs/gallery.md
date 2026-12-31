# Gallery

Every program in [examples/](../examples/): what it looks like, what it teaches, how to run it, and
something to change in it. Open the file in any editor, change it, save, and run it again.

The commands are typed in the folder that holds `examples`. If `phosphor` is not on your path, write
where it is: `bin\phosphor` or `bin/phosphor` in a checkout, `.\phosphor` or `./phosphor` in the
downloaded archive.

In **Change it**, the first of each list says exactly what to write in place of what: it is there once,
and works as it stands. The others are for you to find out.

- [Games](#games): [stars](#stars), [cave](#cave), [jewels](#jewels), [garden](#garden),
  [factory](#factory), [swarm](#swarm), [island](#island), [stellartide](#stellartide), and
  [sparks](#sparks), which is only to look at
- [Windows](#windows): [gui_demo](#gui_demo), [taskbar](#taskbar), [sales_chart](#sales_chart),
  [contact_manager](#contact_manager)
- [The console](#the-console): [hello](#hello), [inventory](#inventory), [interactive](#interactive),
  [file_report](#file_report), [binary_file](#binary_file), [crt_demo](#crt_demo),
  [crt_dashboard](#crt_dashboard), [crt_keys](#crt_keys)

## Games

They need SDL3, which the archive brings; from a checkout, [building](building.md) says how to get it. All
take the keys or a game controller, and ESC leaves.
[The tutorial](game-tutorial.md) makes one from nothing.

### stars

![Stars](images/game-stars.png)

```
phosphor examples/stars.bas
```

Catch the stars, keep clear of the rocks. **Keys**: the arrows, or A and D; SPACE after the end.

**Read it for** the shape of every game: open, a loop that moves things by the time that went by, close. It
is the simplest one here, and [the tutorial](game-tutorial.md) comes to it in five steps.

**Change it**

1. `rnd(50) + score * 2` → `rnd(50) + score * 10`: they come faster and faster with each star caught.
2. Give the ship three lives.
3. Let it go up and down as well.

### cave

![Cave](images/game-cave.png)

```
phosphor examples/cave.bas
```

Run, jump, take every gem. **Keys**: the arrows, or A and D; SPACE or the up arrow jumps.

**Read it for** a map of tiles larger than the window, a camera that follows, and standing on things: a step
into a wall is taken back, across and down each on its own.

**Change it**

1. `const GRAVITY = 620` → `const GRAVITY = 300`: a cave on the moon.
2. `examples/cave/map.csv` is the cave, a number for each tile. Build a bridge over the spikes.
3. Put a clock on the screen, and keep the best time in a file.

### jewels

![Jewels](images/game-jewels.png)

```
phosphor examples/jewels.bas
```

Swap two neighbours to line up three alike. **Keys**: the mouse, click or drag; or the arrows and SPACE.

**Read it for** things that glide and fall to where they belong by themselves, and for how a chain of
matches is found.

**Change it**

1. `const ROUND_ = 60` → `const ROUND_ = 180`: three minutes to begin with, and not one.
2. The jewels are SVG files in `examples/jewels`: text, that any editor opens. Change a colour in one.
3. Let four in a line be worth more than three and one.

### garden

![Garden](images/game-garden.png)

```
phosphor examples/garden.bas
```

A bee takes every flower, and three wasps are after it. After a jar of honey they flee. **Keys**: the
arrows, or W A S D; P waits.

**Read it for** creatures that go from place to place of a grid, and three ways to chase, each a few lines.

**Change it**

1. `lives = 3` → `lives = 5`: a bee with more patience.
2. `examples/garden/maze.txt` is the maze, in letters. Open a hedge: the others join by themselves.
3. Make all three wasps follow as the red one does. Is it harder, or easier?

### factory

![Factory](images/game-factory.png)

```
phosphor examples/factory.bas
```

A robot takes every battery, and the door opens. **Keys**: the arrows, or W A S D, walk and climb; SPACE
jumps, held longer jumps higher.

**Read it for** ladders, lifts, beetles that turn at an edge, and levels that say themselves where
everything is.

**Change it**

1. `const GRAVITY = 640` → `const GRAVITY = 400`: it jumps higher, and falls like a feather.
2. In `examples/factory/level1.csv` the numbers from 13 on are things: 13 is a battery, 14 a beetle. Add some.
3. Make a `level3.csv`, and tell the program there are three.

### swarm

![Swarm](images/game-swarm.png)

```
phosphor examples/swarm.bas
```

A ship against everything that comes, in three stages with a queen at the end of each. **Keys**: the
arrows, or W A S D; SPACE held shoots, B is a bomb, P waits, F1 counts what moves.

**Read it for** many things at once, each kind with a manner of its own; a sky in two parts, far and
near; and sparks, all thrown by one source of [particles](libraries/game.md#particles).

**Change it**

1. `lives = 3` → `lives = 9`: a longer war.
2. `examples/swarm/waves.txt` says who comes, when and how many. Write a stage of your own.
3. Give one kind of enemy another manner: let the moths go in circles.

### island

![Island](images/game-island.png)

```
phosphor examples/island.bas
```

The lighthouse is dark, and the people of the island have what it needs, each for something in return.
**Keys**: the arrows, or W A S D; SPACE talks and turns the page, TAB shows the island.

**Read it for** a world of two maps, people who want one thing and give another, and an evening that comes
bit by bit.

**Change it**

1. `const PACE = 85` → `const PACE = 170`: somebody in a hurry.
2. `examples/island/talk.txt` is the whole story: what each one says, wants and gives. Make the fisher
   grumpy.
3. Let somebody else have the lens, by the maps and the text alone.

### stellartide

![Stellar Tide](images/game-stellartide.png)

```
phosphor examples/stellartide.bas
```

Shoals of deep space come down in currents, and the ship has a force field that spends energy. What it says
on the screen is in Portuguese. **Keys**: the arrows, or W A S D; SPACE shoots, SHIFT held is the field, P waits.

**Read it for** three kinds of creature that each move by a formula of their age, pictures that are copies of
a hidden one, and sounds that come from the side where the thing is.

**Change it**

1. `const KILLS_FOR_CAPSULE = 12` → `const KILLS_FOR_CAPSULE = 4`: a capsule comes much sooner.
2. `examples/stellartide` has the ship as an SVG, which is text. Paint it another colour.
3. Make a fourth creature, with a way of its own to come down.

### sparks

![Sparks: fireworks, a fire, snow and a fountain](images/game-sparks.png)

```
phosphor examples/sparks.bas
```

Fireworks, a fire with its smoke, snow and a fountain. **Keys**: 1 to 4, or SPACE for the next; the mouse
button held sends up rockets, and carries the fire.

**Read it for** [particles](libraries/game.md#particles): each scene is a part of the file to
copy into a game, and says what to write there.

**Change it**

1. `particles_burst@(bang@, 110)` → `particles_burst@(bang@, 600)`: a night to remember.
2. Give the snow a wind that comes and goes.
3. Make a fifth scene: a waterfall, or bubbles that rise.

## Windows

They wait for you to close them. On Linux they need a desktop.

### gui_demo

![A window with a menu, a field, a box to tick, a button and a drawing](images/gui-demo.png)

```
phosphor examples/gui_demo.bas
```

Type a name and press Greet. File > Quit ends it.

**Read it for** a first window: controls, a menu, a drawing, and functions of BASIC that answer a click.

**Change it**

1. `"Hello, "` → `"Good morning, "`: another greeting.
2. Add a button that empties the name.
3. Draw a house in place of the ellipse.

### taskbar

![A small window with a box to tick](images/taskbar.png)

```
phosphor examples/taskbar.bas
```

Untick the box and the window's button leaves the taskbar; tick it and it is back.
On Linux the window manager decides, and on macOS nothing changes, here and in the first change: the Dock
shows programs, not windows.

**Read it for** two windows in one program, and what [the taskbar](libraries/gui-form.md) knows of them.

**Change it**

1. `260, 100), false)` → `260, 100), true)`: the second window has a button too.
2. Give the second window a box of its own.

### sales_chart

![A chart of bars for two regions, with a line for the goal](images/sales-chart.png)

```
phosphor examples/sales_chart.bas
```

A chart in a window. It is also written as `sales_chart.png`, in the folder you are in.

**Read it for** a few numbers made into [a chart](libraries/gui-chart.md) that can be shown or saved.

**Change it**

1. `"bar", r@.name$` → `"line", r@.name$`: lines in place of the bars.
2. Add a third region.
3. Read the numbers from a file, as `file_report.bas` does.

### contact_manager

![The contact manager with its list of suppliers](images/contact-manager-suppliers.png)

```
phosphor examples/contact_manager.bas
```

A whole application: suppliers, customers, their contacts and what was said to them, behind a login. The
first run asks for an administrator and offers sample data. It needs SQLite, as
[getting started](getting-started.md) says. [Its own tour](contact-manager.md) has more pictures.

**Read it for** a program of 5000 lines that keeps its order: a database, passwords kept safely, many windows,
and a test of itself.

**Change it**

1. `WhatsApp,Visit,Other"` → `WhatsApp,Visit,Fair,Other"`: a new kind of conversation to note down.
2. Give the main window another title.
3. Add a field to the company, all the way from the table to the screen.

## The console

### hello

```
phosphor examples/hello.bas
```

```text
Name: andré murta
Proper name: André Murta
```

**Read it for** a name written in five ways, and what an accent asks for: `ucase$` leaves the é as it is, and
`aucase$` does not.

**Change it**

1. `"andré murta"` → `"josé conceição"`: more accents to try.
2. Ask for the name with `input`.
3. Write it backwards.

### inventory

```
phosphor examples/inventory.bas
```

```text
The corner shop: 3 items
  Pencil, 120
  Notebook, 40
  Coffee, 6  <- buy more
worth 262
```

**Read it for** records, lists that grow, and a list walked while things are taken out of it. This is the
place to begin after [the language](language-reference.md).

**Change it**

1. `it@.quantity < 10` → `it@.quantity < 50`: the notebooks are running low too.
2. Add something else to the shop.
3. Keep the shop in a file, and read it at the start.

### interactive

```
phosphor examples/interactive.bas
```

It asks your name, your age, two numbers and a line, and answers:

```text
Hello, Ana!
Next year you will be  42.
Your numbers add to     7.
```

**Read it for** `INPUT` and `LINE INPUT`, the old way to ask.

**Change it**

1. `"Your name"` → `"Who goes there"`: another question.
2. Ask for the year of birth, and work out the age.
3. Make it a game: think of a number, and say higher or lower.

### file_report

```
phosphor examples/file_report.bas
```

```text
  Product      Units      Total
  ------------------------------
  Widget          120    $420.00
  Gadget           75    $749.25
  Gizmo           240    $300.00
```

**Read it for** files written and read line by line, and columns that line up with `PRINT USING`.

**Change it**

1. `"Gadget,75,9.99"` → `"Gadget,750,9.99"`: a better month for gadgets.
2. Add a column for the price.
3. Read a file of your own.

### binary_file

```
phosphor examples/binary_file.bas
```

```text
wrote 7 bytes, checksum 18
bytes: 80 66 1 0 128 255 18
size on disk = 7
byte 6 was 255, now 64
```

**Read it for** bytes: a string that holds them, a buffer that changes them in place, and why `len` and
`bytelen` differ.

**Change it**

1. `pos% = 6` → `pos% = 5`: another byte is changed.
2. Write the first two letters of your name in place of `PB`.
3. Print the bytes of a picture's first line, and look up what they mean.

### crt_demo

```
phosphor examples/crt_demo.bas
```

The sixteen colours of a terminal, and bold, faint, italic, underlined, blinking and inverse text, each
in its place on the screen.

```text
  Phosphor BASIC  -  CRT demo

  foreground             attributes
  ### color(0)
  ### color(1)           bold
  ### color(2)           faint
```

**Read it for** `at$`, `color$` and the others of [crt](libraries/crt.md), which answer text to print.

**Change it**

1. `"###"` → `"Colour"`: the word itself in every colour.
2. Print each colour on each background.

### crt_dashboard

```
phosphor examples/crt_dashboard.bas
```

```text
   +--------------------------------------+
   | PHOSPHOR STATUS                      |
   |                                      |
   | engine   running                     |
   | requests 1284                        |
   | errors   0                           |
   | uptime   3h 12m                      |
   +--------------------------------------+
```

**Read it for** a screen laid out in a box, each thing where it belongs.

**Change it**

1. `left% = 4` → `left% = 20`: all of it moves, for all of it is counted from there.
2. Show the time, and let it run.

### crt_keys

```
phosphor examples/crt_keys.bas
```

Press keys, and it says what each one sends. **Keys**: all of them; q quits.

```text
Keyboard demo
Press keys -- 'q' quits.
```

**Read it for** keys one at a time, without waiting for ENTER, and what an arrow key really is.

**Change it**

1. `if k$ = "q" then` → `if k$ = "x" then`: now x quits, and q is a key like another.
2. Move a letter about the screen with the arrows, with what `crt_dashboard.bas` does.
