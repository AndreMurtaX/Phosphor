# Particles, and a gallery of the examples — design

Status: **built on the branch `particles`**, every phase judged
([the rounds](../plans/2026-12-28-productions-and-judges.md)), by the owner's word of 2026-12-29: go on alone to
the end, each phase judged by rules written before it. It continues
[light and depth](2026-12-29-light-and-depth-design.md); what the earlier designs decided holds
here.

## Intent

Fire, smoke, sparks, rain and snow are what makes a small game look finished. `swarm.bas` has its
sparks today with a type, a list, two routines and a sprite for each. A person who begins should have
an explosion in three lines and no picture.

And who opens the repository sees names of programs, not programs. The examples deserve a page where
each is seen, says how it is run, and says what to change in it first.

The ideas were compared with what other BASICs for games offer: RCBasic has particles in 3D only,
and shows its examples with pictures. No name, code, text or picture is taken from any.

**Non-goals.** Particles that touch something (a spark that hits is a sprite), an editor for them,
files that describe them, curves of more than two ends, a picture turned to the way it goes, running
examples in the browser.

**Anti-goals.** An effect that stops a game with an error because there is too much of it. A game
that uses none of this and draws one pixel differently, or gets other numbers from `rnd`.

## Approaches

| | For | Against |
| --- | --- | --- |
| **A source, with a handle of its own (chosen)** | thousands of particles cost one handle; one thing to move, start and stop | about twenty names |
| Any sprite can throw copies of itself | no new kind of thing | the pattern is a sprite that must be hidden, and every sprite would carry settings that only a few use |
| A record of settings given to one function | few names | a misspelt field would be silent, and the library knows no records |
| Ready-made effects, `fire@()`, `snow@()` | the shortest | each is somebody's taste, and the next one is always missing. The examples show recipes instead |

## Particles

A source is made with a picture or without one, and either throws many at once or lets them flow.

```basic
boom@ = particles@(g@)                         : rem small white dots, in every direction
particles_burst@(particles_move@(boom@, 160, 120), 60)
```

A source is made once, before the loop, and serves every explosion of its kind: it is moved and bursts
again, and what it threw before goes its own way.

```
particles@(g@)                       a source of round dots, 8 pixels across, soft at the edge
particles@(g@, file$)                or of a picture, from the files sprite@ reads
particles_move@(p@, x, y)            where the next ones begin          at first 0, 0
particles_area@(p@, width, height)   anywhere in a box with that place at its centre;
                                     0, 0 is the place itself           at first 0, 0
particles_burst@(p@, many)           so many now, 0 or more
particles_flow@(p@, many)            so many a second, 0 or more; 0 stops, 0.5 is
                                     one every two seconds              at first 0
particles_life@(p@, least, most)     seconds, 0.01 to 60                at first 0.5, 1
particles_speed@(p@, least, most)    pixels a second, 0 to 10,000       at first 40, 120
particles_angle@(p@, middle, width)  the way they go, not how the picture is turned. Degrees: 0 to
                                     the right, 90 down, 270 or -90 up; width, 0 to 360, is
                                     how wide it opens                  at first 0, 360
particles_pull@(p@, x, y)            pixels a second, each second, -10,000 to 10,000:
                                     0, 200 falls, 0, -50 rises         at first 0, 0
particles_scale@(p@, first, last)    times the picture or the dot, from its birth to its end;
                                     0 hides                            at first 1, 1
particles_opacity@(p@, first, last)  0 to 255                           at first 255, 0
particles_tint@(p@, first, last)     colours                            at first white, white
particles_spin@(p@, least, most)     degrees a second, clockwise, below 0 the other way;
                                     unless both are 0, each begins at any angle   at first 0, 0: upright
particles_blend@(p@, how$)           as sprite_blend@                   at first "normal"
particles_layer@(p@, n)              as sprite_layer@                   at first 0
particles_camera@(p@, across, down)  as sprite_camera@                  at first 1, 1
particles_pause@(p@, on)             its time stands still, or goes on  at first off
particles_count(p@)                  how many there are now, seen or not
particles_clear@(p@)                 none any more; what flows goes on
particles_free@(p@)                  0. It is gone, and its particles with it, at once
```

Those ending in `@` answer the source, but for `particles_free@`.

**Limits not written there.** A place, the middle of an angle and a spin go from -1,000,000 to 1,000,000, as
those of sprites; a side of the area from 0 to 1,000,000. A scale goes from 0 to what makes the longer side
16384, as `sprite_scale@`: 2048 for the dot. An angle in degrees may be any turn, so -90 and 270 are one.

**The dot** is solid white to half of its radius, and from there fades evenly to nothing at its edge. At
scale 1 it is 8 pixels of the game across, at 0.25 it is 2, at 6 it is 48, and it is as round and soft at
every size, counted in the pixels of the window and not of the game: a game of 320 by 240 is often shown four
times as large. `game_smooth@` is for pictures, and not for it.

The rules, each said once:

- **What a particle is, is decided when it is born.** A change to life, speed, angle, pull, scale, opacity,
  tint, spin, area or place counts for those born after it. Blend, layer, camera and pause are of the whole
  source.
- **Between least and most each draws its own; from first to last all of them go**, evenly over their life.
  So `particles_tint@(p@, red, blue)` begins red and ends blue, every one. For confetti of many colours the
  tint is changed between bursts. Place in the area and way in the angle are drawn as the first kind is,
  every value as likely as another. An opacity, and each of the three parts of a colour, is the nearest
  whole number.
- Least and most are taken in either order. First and last are not: 1, 3 grows and 3, 1 shrinks.
- **A particle lives in the world, not on its source.** The source moves on and the smoke stays. Only
  freeing or clearing the source, or closing the game, takes it before its time.
- So `particles_free@` right after a burst shows nothing, as `sprite_free@` right after `sprite@`. Who does
  make a source for one explosion frees it when `particles_count` is 0.
- **A source has its place among the sprites as one sprite would**: by its layer, and in one layer by when
  it was made. Within a source the newest is in front, whoever dies.
- **Its picture has its centre at the particle's place**, whatever its size. The half pixel a still sprite
  with an odd side is given is not: at a scale that changes it would be a jump.
- **`game_step?` draws first and moves after**, as it does with sprites that play: it shows what there is,
  waits, and then everything grows older by what `game_delta` now says, which is 0.1 at most, however long
  the step was, and 1/60 at the first step of a game. So a program that moves by `game_delta` and its smoke
  agree. A burst is born at the call, of age 0, and the next step shows it exactly where it began, even with
  a life of 0.01. A particle is gone when its age reaches its life.
- **Where a particle is depends on its age only**, not on how many steps there were: at the place it was
  born + speed × age + pull × age² / 2.
- **What flows is born while the step waits**, each at its own moment of that time, so after it they have
  ages from 0 to `game_delta`. The first of all comes 1 / `many` seconds after the flow began. The same flow asked
  for again goes on, so a program may say it at every step; with another number, or after a time at 0, the
  part of the wait for the next one that had gone by is kept: half of it stays half.
- **Only the moment is spread, and not the place**: those of one step begin where the source is, and with
  the settings it has, when `game_step?` is called. A source that jumps to the other side of the window
  draws no line across it, and nothing has to be said for that. The price is a trail in groups one step
  apart: 5 pixels at 300 a second, and dots of 8 touch until 480. What is faster and wants a finer trail
  bursts a few along its way.
- **A paused source** neither moves its particles nor ages them, and nothing flows from it. They are still
  drawn. A burst is born, and stands where it began until the pause ends.
- **Too many is not an error**, in a call or in the game. A game has 100,000 at most, of all its sources;
  those that would be more are not born, and are not owed later. In a step first the dead go, of every
  source, and then the flows give theirs, the source made first before the others. Of a flow, those whose life
  ended within the step they were born in are gone, and take no room; when there is no room for all the
  others, the youngest have it. A burst takes the whole part of its number.
- **Each source has numbers of its own**, begun from which source of the game it is, the first, the second.
  So `rnd` gives a game what it gave without them; two sources alike do not throw the same explosion; and
  what the n-th particle of a source draws (its share between least and most, its way, its place in the
  area) is the same in every run, whatever the others do. Counted are all that were asked for, also those
  that found no room or are gone before they are seen. Every particle takes as many numbers as any other,
  spinning or not. *When* what flows is born, and how far each has gone, follow the clock, which is never
  the same twice: a test asks `game_delta` and allows for it.
- A picture stands upright unless it spins, whatever way it goes: a slanted raindrop is drawn slanted in its
  file.
- A mistake is told as everywhere in the library: a wrong number raises, a missing file or a handle that is
  gone is `game_error()`.

## The gallery

A new page of `docs/`, `gallery.md`, linked from the README and from getting started. For each program in
`examples/`:

- what it is, in a sentence or two, and what one learns from reading it;
- its picture, or for one that writes to the console the first lines of what it writes;
- the command that runs it, and its keys;
- **Change it**: two or three changes, from a number to a new idea, the first of which works as written.

A new example, `sparks.bas`, has four small scenes with no picture from a file: fireworks, a fire with its
smoke and its light, snow, a fountain. Each is a part of the file, between two lines
of dashes, that can be copied whole into another game: it uses nothing of the rest but `g@`, takes its measures
from the game it is in, and says above it what to write in the loop. **What it remembers from one step to the
next is in a record it answers, never in a variable**, which would be one of the game it is copied into; so
two shows of fireworks do not share a rocket. Fireworks and snow are of the window, and a camera does not move
them; a fire and a fountain are of the world, and as drawings are of the window, their parts say what to take
off when a camera moved. Rain is not
among them, for it needs a picture of a drop: the reference shows it. `swarm.bas` gives up its own sparks.

A gate keeps it whole: a program in `examples/` the page does not name fails, and so does a picture it
shows that is not there, a first change that does nothing, and a scene of `sparks.bas` that needs something
from outside its part, keeps something in a variable that is not local, or says nothing of the camera. It is shown pages that are false every time it runs, and must refuse each. The page
and its pictures go in the archive of a release, with every page it leads to.

## The hard places

- **Speed.** It was measured before the code: 2,000 particles drawn one by one, as sprites are, take 1 to 2 ms
  without a card and 0.4 ms with one, and as one shape with many corners no less. So they are drawn as
  sprites are, by the same routine, and what is true of a sprite's pixels, order and blend is true of theirs.
- **The run's time limit** counts them, moved and drawn, as it counts sprites.
- **`game_save@`** draws the last step again, whatever became of the sources since.
- **The flow is even in time**: of 90 a second at 60 steps, one step gives 1 and the next 2, but each has the age
  of its own moment. None is lost or gained over a minute: after T seconds, T the sum of `game_delta`, there were born
  the whole part of 90 × T, or one more or less where that falls on an edge.
- **An old game takes the same path**, and its pictures are the same bytes.

## Phases, and when each is done

A phase is judged by those who did not build it. It is done when no blocker or major finding stands; otherwise
that part is built again and judged again, three times at most. Severity is as in
[the judges' rules](../plans/2026-12-28-productions-and-judges.md).

| phase | done when |
| --- | --- |
| 1. This design | a judge who wants to build from it finds no question whose answer changes what is built, no contradiction with the library as it is, and nothing a beginner would trip on |
| 2. Particles in the library | place, colour, count and order agree with arithmetic written by the judge; old pictures the same bytes; 10,000 particles at 60 steps a second with a card, and 2,000 small ones at 320 by 240 without; no warning; every function in the reference and tested |
| 3. `sparks.bas`, and `swarm.bas` with them | a bot finishes Swarm; each scene looks like what it is called to a judge who sees the picture; the routines can be copied and work |
| 4. The gallery and its gate | every sentence and command of the page is true when tried; every first change works as written; the gate is seen to fail |
| 5. Machines | Windows, Linux, the Mac and the CI green; documentation, changelog and playbook written |

The branch goes to `main` when the owner says so.
