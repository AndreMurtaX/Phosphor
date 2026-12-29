# Light and depth in 2D games — design

Status: **accepted by the owner on 2026-12-29**, with one remark, under Non-goals. **Built** on the branch `light-and-depth`. It continues
[charts, images and 2D games](2026-12-28-charts-and-games-design.md); what that one decided
holds here.

## Intent

Two larger examples, `swarm.bas` and `island.bas`, had to work around the library in five places.
Each is something most 2D games want. This design takes the five away, and the two examples are
its proof: they must become shorter, and look the same or better.

| what the examples do today | what is missing |
| --- | --- |
| Swarm moves two copies of each picture of the sky, and puts them back when they are gone | layers that go by at other speeds, and repeat |
| Island darkens the evening with a corner of another picture, enlarged 44 times | drawings one can see through |
| Island changes the sea tile by tile, twice a second | tiles that move by themselves |
| Island puts what is in the bag back in its place at every step | pictures that stay in the window |
| the beam of the lighthouse is a pale veil, and fire is flat | light, which adds to what is behind it |

The ideas were compared with what other BASICs for games offer, RCBasic, NaaLaa and SedaiBasic
among them. No name, code or picture is taken from any.

**Non-goals.** 3D, shaders, effects over the whole picture, physics with joints and forces, a level
editor (Tiled does it, and we read its CSV), video, the web. The owner's remark: these may be
considered when their time comes, but **phones are out of this project for good**; that would be
another product.

**Anti-goals.** A program that has to know what a blend equation is. An existing game that draws
one pixel differently.

## Approaches

| | For | Against |
| --- | --- | --- |
| **A share of the camera for each sprite and map (chosen)** | one idea gives both the far sky and the picture that stays in the window; no new kind of thing | the word "share" has to be explained once |
| A new thing, a "scene layer", which holds sprites and maps | how large engines do it | one more handle in every program, and two orders, of layers and in layers |
| Only `sprite_pin@` and a scrolling background | the shortest to explain | two special cases, and a map still cannot be far away |

## What is new

**1. How much the camera moves it.**

```
sprite_camera@(s@, across, down)     1, 1 as today; 0, 0 stays in the window; 0.3 is far away
tilemap_camera@(m@, across, down)
tilemap_repeat@(m@, on)              begins again where it ends, in every direction
tilemap_layer@(m@, n)                among the sprites of that layer, and behind them
```

- Shares go from -10 to 10. More than 1 is nearer than the game: leaves before the eye.
- A map that was given no layer stays behind every sprite, as today.
- Who touches whom is judged **as it is seen**. With the shares of today that is what it always
  was. A picture in the window therefore touches what is under it, which a pointer wants.
- Of a map that repeats, `tilemap_get` and `sprite_hitsmap?` repeat too.

**2. Seeing through a drawing.**

```
draw_opacity@(g@, n)                 0 to 255, for the drawings asked for after it in this step
```

Each step begins at 255, so that one forgotten call cannot dim a whole game.
Evening is then `draw_opacity@(g@, 90)` and one `draw_fillrect@`.

**3. Light and shadow.**

```
sprite_blend@(s@, how$)              "normal", "light" or "shade"
```

"light" adds its colours to what is behind: fire, a beam, a spark. "shade" multiplies: a shadow,
coloured glass. Any other word **raises**. It is of the sprite and not of the picture, so two copies may differ.

**4. Tiles that move.**

```
tilemap_animate@(m@, tile, last, fps)   wherever tile is, tile to last are shown in turn
```

The map still says `tile`: `tilemap_get`, what is solid and the CSV do not change with the
picture. All of one kind move together. `last` equal to `tile` stops it.

**5. Coming and going.**

```
music_play@(g@, file$, again, seconds)   grows from silence in that time
music_stop@(g@, seconds)                 fades and stops
pad_rumble?(n, strength, seconds)        strength 0 to 1; false when that pad cannot
```

`music_playing?` is true until the fade is over. Seconds go from 0 to 60, and for a pad to 10. A
rumble ends when the game closes.

Eight new names, and two that exist gain a way to be called; no call that is valid today changes.

## The hard places

- **The order of drawing.** Maps are drawn before all sprites today, from a list of their own. With
  `tilemap_layer@` they are merged into the one order. A game that uses none must take the same path
  as now, and its saved pictures must be the same bytes.
- **Pictures here are premultiplied.** The two new ways of blending must be those meant for that, and
  must agree between a graphics card and the drawing without one. A probe decides before the code.
- **A map that repeats** has no end: what a step costs is counted by the window and not by the map, and a
  share of 0 with a huge camera must not lose precision.
- **The time limit** asks before each large drawing. A see-through box over the whole window costs more
  without a card than a full one, and is measured, not guessed.

## Proof

- The pixels of each are asserted on flat colours, with the arithmetic written beside: light of 100
  over 50 is 150, and 255 at most; shade of 128 over 200 is 100.
- `swarm.bas` and `island.bas` lose their five workarounds, and a bot finishes both.
- The other examples, and every picture saved by the tests, are the same bytes before and after.
- 1,000 sprites with three shares cost no more than 5% over today; a sea of moving tiles over the
  whole window keeps 60 steps a second with no card.
- Three judges and a refuter, as for every production; Windows, Linux, the Mac and the CI.

As built: Swarm's sky and Island's sea, bag, evening and beam use what is new. Island is eleven
lines shorter for it; Swarm is five longer, with a glow and a shaking pad it did not have. The evening itself is still a sprite, now one that stays in the window: the bag and the light
are sprites too, and a drawing would be in front of them. A tune that begins in so many
seconds makes the one before fade in the same time, which was not in the list above. 200,000
sprites cost about 3% more than before.

## Documentation

`docs/libraries/game.md` and `game-audio.md`, the function reference, a chapter in the tutorial that puts a far
sky behind the example game, `docs/try-it.md`, the changelog and `THIRD-PARTY.md` if a new call needs it.

## Order

1. The camera's share, and maps that repeat and have a layer.
2. Drawings one sees through, light and shade.
3. Tiles that move.
4. Music and pads.
5. The two examples and the tutorial.

## Left to the builder

How the order is merged, how a repeated map is cut, the exact message of each error.
