# Particles, and a gallery of the examples — design

Status: **to be built on the branch `particles`**, by the owner's word of 2026-12-29: go on alone to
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
files that describe them, curves of more than two ends, running examples in the browser.

**Anti-goals.** An effect that stops a game with an error because there is too much of it. A game
that uses none of this and draws one pixel differently, or gets other numbers from `rnd`.

## Approaches

| | For | Against |
| --- | --- | --- |
| **A source, with a handle of its own (chosen)** | thousands of particles cost one handle; one thing to move, start and stop | about twenty names |
| Any sprite can throw copies of itself | no new kind of thing | the pattern is a sprite that must be hidden, and freeing it frees the smoke |
| A record of settings given to one function | few names | a misspelt field would be silent, and the library knows no records |
| Ready-made effects, `fire@()`, `rain@()` | the shortest | each is somebody's taste, and the next one is always missing. The examples show recipes instead |

## Particles

A source is made with a picture or without one, and either throws many at once or lets them flow.

```basic
boom@ = particles@(g@)                         : rem small white dots, in every direction
particles_burst@(particles_move@(boom@, 160, 120), 60)
```

```
particles@(g@)                       a source of small round dots, soft at the edge
particles@(g@, file$)                or of a picture
particles_move@(p@, x, y)            where the next ones begin
particles_area@(p@, width, height)   anywhere in a box round that place; 0, 0 is the place itself
particles_burst@(p@, many)           so many now, 0 to 10,000
particles_flow@(p@, many)            so many a second, 0 to 10,000; 0 stops
particles_life@(p@, least, most)     seconds, 0.01 to 60               at first 0.5, 1
particles_speed@(p@, least, most)    pixels a second, 0 to 10,000      at first 40, 120
particles_angle@(p@, middle, width)  degrees; 0 to the right, 90 down, as sprites turn;
                                     width 0 to 360 is how wide it opens  at first 0, 360
particles_pull@(p@, x, y)            pixels a second, each second: 0, 200 falls, 0, -50 rises
particles_scale@(p@, first, last)    from its birth to its end         at first 1, 1
particles_opacity@(p@, first, last)  0 to 255                          at first 255, 0
particles_tint@(p@, first, last)     colours                           at first white, white
particles_spin@(p@, least, most)     degrees a second; what spins begins at any angle
particles_blend@(p@, how$)           "normal", "light", "shade", as sprite_blend@
particles_layer@(p@, n)              as sprite_layer@
particles_camera@(p@, across, down)  as sprite_camera@
particles_pause@(p@, on)             they stand still, and none is born
particles_count(p@)                  how many there are now
particles_clear@(p@)                 none any more; what flows goes on
particles_free@(p@)
```

The rules, each said once:

- **What a particle is, is decided when it is born.** A change to life, speed, angle, pull, scale,
  opacity, tint, spin, area or place counts for those born after it. Blend, layer and camera are of the
  whole source.
- **A particle lives in the world, not on its source.** The source moves on and the smoke stays.
- **A source has its place among the sprites as one sprite would**: by its layer, and in one layer by
  when it was made.
- `game_step?` moves them, by the time the step before it took. Where a particle is depends on its age only, not on
  how many steps there were.
- **Too many is not an error.** A game has 100,000 at most; those that would be more are not born.
- They have numbers of their own: `rnd` gives a game what it gave without them, and a program that does the
  same things gets the same particles.
- Two bounds are taken in either order.
- A mistake is told as everywhere in the library: a wrong number raises, a missing file or a handle that is
  gone is `game_error()`.

## The gallery

`docs/gallery.md`, linked from the README and from getting started. For each program in
`examples/`:

- what it is, in a sentence or two, and what one learns from reading it;
- its picture, or for one that writes to the console the first lines of what it writes;
- the command that runs it, and its keys;
- **Change it**: two or three changes, from a number to a new idea, the first of which works as written.

A new example, `sparks.bas`, has four small scenes with no picture from a file: fireworks, a fire with its
smoke and its light, snow, a fountain. Each is a routine that can be copied into another game.
`swarm.bas` gives up its own sparks.

A gate keeps it whole: a program in `examples/` the page does not name fails, and so does a picture it
shows that is not there.

## The hard places

- **Speed.** Particles are drawn as one shape with many corners, not as sprites. Without a card the same
  call may be slow or round otherwise; it is measured, and the pixels compared, before the code is settled.
- **The run's time limit** counts them, moved and drawn, as it counts sprites.
- **`game_save@`** draws the last step again, whatever became of the sources since.
- **The flow is even**: 90 a second at 60 steps is not 1, 2, 1, 2 in heaps; each is born at its moment
  between two steps, and none is lost or gained over a minute.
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
