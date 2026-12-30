# Trying the new features

A few minutes with each thing that is new, by hand: what to run, and what you should see.
The automatic tests are another matter ([building.md](building.md)); this page is for
eyes and a mouse.

Everything runs from the top folder of the repository. On Windows the program is
`bin\phosphor.exe` and on Linux and macOS `bin/phosphor`; it is written `phosphor` below.
To build it: `powershell -NoProfile -File scripts\build.ps1`, or `bash scripts/build.sh`.

## The language: records, arrays of every kind, `for each`, `sub`, default values

```
phosphor examples/inventory.bas
```

It prints three items, marks the coffee "buy more", and ends with "and the coffee is now
the second". Then break it, to see what is caught before anything runs: change one
`it@.quantity` to `it@.quantty`, and the compiler names the line and the field.

Then a header with default values, a local and a constant of its own. Save it as `header.bas`:

```basic
function price(amount, count = 1)
local gross = amount * count
const TAX = 0.2
  return gross * (1 + TAX)
end function

println price(50); " "; price(50, 2)
```

It prints `60 120`. Add the line `println TAX` at the end and run it again: the compiler says that
`TAX` is a constant of `price`, and is not known outside it.

And a board of texts beside one of booleans. Save it as `board.bas`:

```basic
board@ = arr_fill@(sdim@(3, 3), "-")
taken@ = bdim@(3, 3)
board@[2, 2] = "X"
taken@[2, 2] = true
for row = 1 to 3
  println board@[row, 1]; board@[row, 2]; board@[row, 3]
next
if taken@[2, 2] then println "the middle is taken"
```

```
---
-X-
---
the middle is taken
```

Change `= true` to `= 1` and run it again: *cannot store int into boolean array*, with the line.

Reference: [the header of a routine](language-reference.md#the-header-of-a-routine),
[CONST](language-reference.md#const-in-detail), [records](language-reference.md#records-type), [arrays](language-reference.md#arrays),
[loops](language-reference.md#loops).

## Charts

```
phosphor examples/sales_chart.bas
```

A window opens with bars for two regions, a legend and titles. Resize it: the chart follows.
`sales_chart.png`, the same chart, is in the folder you started from. In the program, change
`"bar"` to `"line"`, `"area"` or `"scatter"` and run it again.

Reference: [gui-chart](libraries/gui-chart.md).

## Pictures and transparency

With the picture the last example saved, this one is a window with the chart at half
strength over a colour. Save it as `faded.bas` in the same folder and run it:

```basic
f@ = form@("Faded", 720, 480)
canvas@ = bitmap@(720, 480)
canvas_brushcolor@(canvas@, 65535)              ' yellow
canvas_fillrect@(canvas@, 0, 0, 720, 480)
canvas_draw@(canvas@, bitmap_load@("sales_chart.png"), 60, 40, 600, 400, 128)
view@ = image@(f@)
control_align@(view@, 5)
image_setbitmap@(view@, canvas@)
form_show@(f@)
app_run()
```

Reference: [gui-bitmap](libraries/gui-bitmap.md).

## The taskbar and the icon

```
phosphor examples/taskbar.bas
```

Two windows open and only one has a button on the taskbar, with Phosphor's icon. Untick the
box: the button goes, and the window stays. Tick it again and it is back. On Linux the
window manager decides, and on macOS nothing changes: the Dock shows programs, not windows.

Then pack a program of your own and look at its icon, which is another:

```
phosphor compile examples/taskbar.bas taskbar.pbc
phosphor pack taskbar.pbc Taskbar.exe      # on Windows
phosphor pack taskbar.pbc taskbar          # on Linux
phosphor pack taskbar.pbc Taskbar.app      # on macOS
```

Run the line for your system: `pack` makes a program for the system it runs on, and for no other.

Reference: [gui-form](libraries/gui-form.md#on-the-taskbar), [the icons](../assets/icons/README.md).

## Games

A `phosphor` you built yourself needs the SDL libraries beside it, once:
`powershell -NoProfile -File scripts\get-sdl.ps1`, or `bash scripts/get-sdl.sh`.

```
phosphor examples/stars.bas
```

A ship at the foot of the window moves with the arrows, or A and D. Catch the stars and keep
clear of the rocks. Then try:

- **Resize the window**: the picture grows with it and keeps its shape, with sharp pixels.
- **A game controller**, plugged in while it runs: the left stick moves the ship.
- **The sound**: a star caught and a rock hit each have theirs, and a star is heard on the side
  where it was caught.
- **A missing file**: rename `examples/stars/rock.png` and run it again. The program says which
  file is not there and ends.

Give it to somebody as a folder that needs nothing else, with the program, its pictures
and sounds and the SDL libraries in it (make the folder `out` first):

```
phosphor compile examples/stars.bas stars.pbc
phosphor pack --no-console --assets examples/stars stars.pbc out/Stars.exe      # on Windows
phosphor pack --assets examples/stars stars.pbc out/Stars                       # on Linux
phosphor pack --assets examples/stars stars.pbc out/Stars.app                   # on macOS
```

On macOS all of it goes inside `Stars.app`.

To write one of your own, follow [the tutorial](game-tutorial.md).

Reference: [game](libraries/game.md), [game-audio](libraries/game-audio.md).

## Maps and SVG

```
phosphor examples/cave.bas
```

Run with the arrows, jump with SPACE, take every gem. The view follows the hero, who
stands on the ground and stops at the walls. The map is `examples/cave/map.csv`: change a number
in it, save, run again, and the cave is another. The hero and the gems are SVG files, drawn at
the size the game asks for.

Reference: [maps of tiles](libraries/game.md#maps-of-tiles).

## Far, near, light and shade

Run [chapter 6 of the tutorial](game-tutorial.md#6-a-world-wider-than-the-window): with the arrows
held, the far stars go by more slowly than the near ones, both without end, and the small ship in
the corner stays where it is. Change `light` to `shade` and the glow about the ship is a shadow;
change the 120 of `draw_opacity@` to 255 and no star is seen through the bar.

With a pad plugged in, `examples/swarm.bas` shakes it when the ship is hit. Its music comes in two
seconds, and that of `examples/island.bas` in three.

## Fire, snow and water

```
phosphor examples/sparks.bas
```

![Sparks](images/game-sparks.png)

Four scenes made of particles, with no picture from a file: 1 is fireworks, 2 a fire, 3 snow and 4 a
fountain, and SPACE goes to the next. Hold the mouse button on the fireworks and the rockets go up where
the pointer is; hold it on the fire and it is carried, leaving its smoke behind. In
`make_fire@`, change the 6 of `particles_pull@(..., 6, -8)` to 60 and there is a wind.

Reference: [particles](libraries/game.md#particles).

## Five games

Each is one file of BASIC, with its pictures, sounds and levels in the folder of its name. All
take the keys or a game controller, and ESC leaves.

```
phosphor examples/jewels.bas
```

![Jewels](images/game-jewels.png)

Swap two neighbours to line up three alike, with the mouse (click one and then the other, or
drag) or with the arrows and SPACE. A swap that lines nothing up goes back. What falls may line
up again: a chain is worth more. Time runs, and every jewel that goes gives some back. The jewels
are SVG files, drawn at twice the size they are shown at, so they are sharp in a window twice as
large.

```
phosphor examples/garden.bas
```

![Garden](images/game-garden.png)

A bee takes every flower and three wasps are after it: the red one follows, the orange one goes
to where the bee will be, and the pink one turns away when it is near. After a jar of honey they
turn blue and flee. The path at the left side comes out at the right. The maze is
`examples/garden/maze.txt`, in plain letters: open a hedge in it and run again, and the hedges
join by themselves.

```
phosphor examples/factory.bas
```

![Factory](images/game-factory.png)

A robot takes every battery and the door opens. Climb the ladders, ride the lifts, jump on the
beetles; SPACE held longer jumps higher. The levels are `examples/factory/level1.csv` and
`level2.csv`, where a number is a tile and those from 13 on are things: a battery, a beetle, a
heart, a lift, the robot.

```
phosphor examples/swarm.bas
```

![Swarm](images/game-swarm.png)

A ship against everything that comes, in three stages, each with a queen at its end. SPACE held
shoots and B is a bomb. A wave destroyed whole leaves a prize: a better gun, a shield or a bomb.
F1 says how many steps a second the game makes, and how many things it is moving. The waves are
`examples/swarm/waves.txt`, a line for each: when, who, how many, how close together and at what
height.

```
phosphor examples/island.bas
```

![Island](images/game-island.png)

The lighthouse is dark, and the people of the island have what it needs, each for something in
return. SPACE talks, TAB shows the island, and evening comes with everything that is done. It
takes ten minutes or so. The story is `examples/island/talk.txt`: change what somebody says, wants or
gives and run again, and it is another. The maps are four CSV files beside it, whose numbers from
84 on are people and things.
