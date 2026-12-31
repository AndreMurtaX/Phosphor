# Productions and their judges

The owner asked on 2026-12-28 that this work advance on its own, each production
validated by adversarial judges whose rules are written down. These are the rules.
The designs are [language comfort](../specs/2026-12-28-language-comfort-design.md) and
[charts, images and games](../specs/2026-12-28-charts-and-games-design.md).

## The graph

```
build -> own proof -> three judges -> refuter -> fix -> (judges again) -> machines -> main
            ^                                      |
            +--------- a blocker sends it back ----+
```

1. **Build** the production, its tests and its documentation, on a branch.
2. **Own proof**: a build with no warning, the suites green, a mutation of the change
   seen to fail a test.
3. **Judges**, in parallel, none told what the others or the builder think.
4. **Refuter**: tries to knock down every blocker and major finding by running it. What
   it cannot reproduce or derive from the design does not count.
5. **Verdict.** A surviving blocker or major: the production is redone in that part,
   with a test that fails without the fix, and judged again on the fix. Three rounds
   without a pass: the production is set aside with a report, and the owner decides.
6. **Machines**: Windows, Linux and the Mac, then `main`, then the CI.

## The judges

| judge | asks | must do |
| --- | --- | --- |
| **Adversary** | How does this give a wrong answer, hang, crash or leak? | write and run programs; a suspicion that was not run is not a finding |
| **Guardian** | What that worked before has changed? | compare old and new on programs and messages; cross the axes of `docs/proof-axes.md` |
| **Reader** | Is it what the design says, is it simple to write, and does the documentation tell the truth? | write a small program from the documentation alone; check every claim against a run |

## Severity

- **blocker**: a crash, a hang, a wrong answer without an error, a sandbox escape, or an
  existing program that changes meaning.
- **major**: differs from the approved design; a misleading message; a feature its own
  documentation describes and that does not work; a test that cannot fail.
- **minor**: everything else. Fixed when cheap, otherwise listed; never blocks.

## Rules for a judge

- Every finding has a program, what it printed, and what it should have printed and WHY,
  from the design, the language reference or arithmetic. Never "it looks wrong".
- Judge what the design decided, not whether another decision was better.
- No finding is an acceptable answer. Padding is not.
- Read only in the repository: programs go to the scratch directory given. No commit, no
  push, no build, no suite runner, no GUI window, nothing left running. Every run has a
  time limit and its standard input closed.

## The productions

Stage 0: (1) conditions, bracketed lines, `sub`; (2) growing arrays, `for each`;
(3) records. Then the stages of the second design, in its order. A production is not
begun while the one before it has a surviving blocker.

## Set aside: 2D games (stage 3), 2026-12-29

Three rounds, none a pass. Round 1 left eight serious findings, round 2 four, round 3 four:
a long thin turned sprite ran a step far past its limit; `game_save@` refused slanted lines
that take a quarter of a second; the reason of a missing file was lost when another argument
asked the game anything; `pack` took two different folder names for one. No blocker, no crash
and no wrong collision was found in round 3.

All four are corrected on the branch `games-1`, each with a test that fails without its
correction, except the names of `pack`, checked by hand. **No judge has seen these
corrections.**

**Round 4, asked for by the owner: not a pass.** Three faults, none of them a blocker. Full
circles larger than the game ran a save to 56 s of its 20; 100,000 small boxes that take 15 ms
were refused with 400 ms left; `for each` lost the reason a missing picture leaves in a list.
The first two had been answered three times by better prices, and each price was wrong at one
end or the other. There are no prices now: the clock is asked before each large drawing, and
a run ends late by one drawing at the most. Each correction was seen to fail its test when
taken away. No judge has seen them.

## Set aside: sound (stage 4), 2026-12-29

Three rounds, none a pass, each with less in it. Round 1: two blockers and four majors. Round
2: three blockers, all of them files that got past the checks of round 1. Round 3, two defects,
each found by two judges: a WAV of three channels or more that gives them to no loudspeaker lost
some of them in silence (blocker: a wrong answer with no error), and an MP3 of less than a tenth
of a second with a tag after its end was refused (major). In round 3, 7,460 damaged files
stopped nothing, and 682 real files of the owner's PC were all accepted.

Both are corrected on the branch `audio-1`, with tests that fail without the corrections.

**Round 4, asked for by the owner: not a pass.** Two faults, both older than round 3's
corrections. A stereo WAV that gives its channels to loudspeakers other than the front two
played as silence with no error (blocker; rare: none of the PC's own WAV files does it), and an
MP3 with zeros after its end lost its last 26 ms (major). Round 3 had corrected one value of
the first and one ending of the second. Now no WAV keeps its list of loudspeakers, and
whatever follows the last piece of an MP3 is cut. Of 465 files compared with the version
before, none is heard less. No judge has seen these corrections.

## Merged by the owner's decision, 2026-12-29

Charts, icons, games, sound, maps and SVG go to `main` together. What no judge has read yet: the
corrections of round 4 in games and sound, and maps and SVG as a whole. Those rounds come after.

## After the merge: round 5 of games and sound, round 1 of maps, SVG and the example games

**Games and sound, round 5: not a pass.** One blocker: an MP3 made of parts of different kinds
lost everything after the first. Two majors, one cause: the limit of a step counted pixels of the
game where the work is by pixels of the window. **Decided here:** where parts of different rates
meet, one shorter than thirteen pieces (about a third of a second) may be left out, and the page
says so; the reader of SDL_mixer needs that many to be sure of a rate.

**Maps, SVG and the example games, round 1: not a pass.** Two blockers: a drawing with no
`viewBox` came out at a wrong size on a machine that writes a comma for the point, and in
`garden.bas` a bee could leave the maze for ever. Eleven majors, ten of them of SVG: opacity,
clip and mask on the outermost element, `@` rules of a style sheet, borders of nested drawings,
clip paths of clip paths, boxes of groups, depth, cost, and things drawn wrong that no list
named. All are drawn now, except what `docs/libraries/game.md` lists. Clean: paths against a
drawer of the judge's own, 8,620 damaged files, hits on a map, packing, the sandbox.

All are corrected on the branch `judged-1`, each with a test that fails without its correction,
except those of the example games, which were played by a program before and after.

**Round 2, of those corrections: not a pass.** Fifteen serious findings, and all stood when a
second judge tried to refute them. Two blockers: whole MP3 files joined end to end stopped after
the first (its first piece says how many follow), and an element with many `href` took time by
their square, which round 1's own correction had brought in. The other of our making: without
sound, `factory.bas` stopped and blamed its map. The rest is of SVG: a clip path on a `use`
in the wrong place, the box of a used symbol, a colour nobody knows taken for black,
`!important`, `var()`, `@media` conditions, transforms as a style writes them, round joins that
stood out of flat ends, and prices too low or too high. Clean: 44,740 SVG files of the PC drawn
as before or better, 327 programs compiled to the same bytes, 1.78 million steps of the maze.

**Changed here:** no longer one fault at a time. The judges' 554 small drawings, one for each
feature, are compared with Microsoft Edge as a set; what still differs is in the list of what is
left out, or is a file Edge refuses, or is one of these: a clip path on an element that has a
`viewBox` is measured inside it, as SVG 1.1 says, and Edge measures it outside; and
`display="none"` on the outermost element hides the drawing here. More than forty new checks fail on the version the
judges read.

**Round 3, of those corrections: not a pass, and the last.** Four blockers, all of them drawings
that `main` draws right and round 2's corrections drew wrong with no error: a line with round
joins that turns straight back lost its round end (seen in Tabler icons on this PC), a transform
with `translateZ(0)` was dropped whole, a sheet with `type=""` was lost, and a quote left open
swallowed the sheet. Six majors: names of a style through a `use`, and worked out in the wrong
place; the first dot of a dotted line; words in capitals; `@media` conditions; files refused
that take two seconds; and checks that could not fail. Clean: 640 random drawings nesting
groups, clips and masks, 1,679 MP3 files, 327 programs to the same bytes, five games played for
3,000 steps.

All are corrected, on `judged-1`; no judge has read these corrections. **What was missing was a
question**, and it is asked now by a program: of every drawing, is `main` nearer to Edge than the
new version? Of the 44,710 different SVG files of
this PC, 80 are drawn visibly otherwise, 52 of those nearer to Edge and none further. Of 4,248
small drawings made by the judges, 1,520 are nearer and 12 further, all of them rare: a unit or a
word that is not read (`vw`, `calc`), a drawing whose outermost element is hidden, or a point
where the two programs read SVG differently.

## Swarm and Island, 2026-12-29

**Round 1: not a pass, with no blocker.** Three judges, and a fourth who tried to refute them.
Four majors stood: in `swarm.bas` BEST could be less than the SCORE of the same game, and a name
cut short in `waves.txt` was a queen; in `island.bas` a sentence of more than five lines went out
of the window; and "hundreds of things", which the refuter reached only with the bombs held back,
was made a minor one. Among the minor ones, a slip in either text was told late or never, the
number of stages was fixed in the program, and the island's chart could be opened over a page.
Clean: some 650,000 steps of Swarm, the whole of Island's story in more than one order, every file
missing, empty, cut and spoilt, both games packed, and 30, 60 and 144 steps a second.

All are corrected. Both texts are now read whole before the game begins, and a mistake is told with
its line. A program played both again, with the edits the judges had made. **The lesson**: a text
that people are invited to change is an input like any other, and is checked before it is used.

## Light and depth, 2026-12-29

**Round 1: not a pass.** Three judges and a refuter. One blocker: `music_stop@(g@, 1)` in the
middle of a cross-fade left the older tune playing for the rest of its own fade, while
`music_playing?` said that nothing was heard. Three majors: a fade that cut another began again
from full volume, and one asked for at every step never ended; `pad_rumble?` for 0 seconds shook
without end; and a box seen through lost a corner or a side when its size had a fraction. Minor
ones: numbers in `waves.txt` and names in `talk.txt` that no check read, though round 1 of the two
games says that both are read whole; the type names the new functions take away; three sentences
of the documentation; and a check that could not fail.

Clean: 2,800 pictures of 70 random games, 216,000 collisions and 3,000 steps of each of the five
older example games, the same as before to the byte; 1,600 random scenes of maps and sprites
against a model of the judge's own; light and shade against the arithmetic in 420 cases.

All are corrected, each with a check, and no judge has read these corrections. A card rounds a
place with a fraction otherwise than SDL's own drawing without one, so the box is compared with
the solid one on four kinds of card as well.

## Particles and the gallery, 2026-12-29

Four phases, each with what makes it done written before it, and judged until nothing serious stood:
judges, one who tries to refute them, a builder who corrects, and one more judge for the corrections.

**1. The design: a pass after two rounds**, on paper, before any code.

**2. The library: a pass after two rounds.** One blocker: a fast flow of particles that live a hundredth of
a second gave none at all, for those already dead took the room of the living. Three majors: the
same dead were worked on and not counted, so that a step took 10 seconds against a limit of one; a dot of
2 pixels was a square in a window four times as large; and spin and other rules could be broken with
the test green. Clean: 375 random scenes against sprites placed by the judge's own arithmetic, and 400
old programs, 2,400 pictures, the same bytes. The second round left four rules without a check; they have
one, seen to fail.

**3 and 4. The examples and the gallery: a pass after three rounds.** Five majors: the header of `sparks.bas`
said how to copy a scene and left out half of what it needs; the gallery was not in the archives of a
release, where its readers are; it said that a chart can be printed, and it cannot; and its gate died of
a letter it could not write. The second round copied the scenes into `swarm.bas` and `cave.bas` and found
two more: a variable called `rest` that both had, and logs left behind by a camera. The third found
one minor thing, a sentence. A program played Swarm to its end, and all 19 first changes of the
gallery were made and run where no window is needed.

**By the way**: GitHub's Mac, which seldom has a machine to give, had one, and a check of a short MP3
failed there. It added the length of the steps in which something was heard, and one step of 26 ms held it
all. What is heard is measured now.

## Default values, the header and CONST, 2026-12-30

One phase, for the parts lean on one another. Written before any judge has read it, and done when:

- Every rule of `docs/superpowers/specs/2026-12-29-defaults-and-const-design.md` holds, for `function` and
  `sub`, in every way a routine is called, on the `.bas` and on its `.pbc`; and every refusal has its
  words, its line and its negative test.
- A program that uses nothing new compiles to the same bytes and runs as fast.
- Nothing that is not in the design's list of changes was refused before and is accepted now, or the reverse.
- A person who has only `docs/language-reference.md` can write each form, and knows what each message wants.
  The grammar there says exactly what the compiler takes: a program made from it compiles, and one that
  compiles can be made from it. No page of the documentation says something that is no longer true.

Judges: one of the language, one of errors and the debugger and hosts, one of old programs and cost, one
who reads the documentation with nothing else, and one who writes the grammar's reader from the page alone.
A sentence of the documentation that is false is a **major** here, by the owner's word of 2026-12-29.

### What the judges said, 2026-12-30

Five judges, a refuter and a builder; three rounds. No judge found a blocker.

- **Round 1**: 24 majors stood, many of them one fault seen by several judges. In the code: the
  debugger's `evaluate` and conditions did not know a routine's own constants; the prompt refused a
  `const` whose name a file of an earlier entry had read; `n% = 1e300` was refused only at the call; a
  sign before a text was dropped; a missing `:` was reported as a name declared twice; a line of the
  main program was named, from an included file, as if it were of that file. In the pages: the grammar
  promised more, and less, than the compiler takes. All corrected.
- **Round 2**: one major. The first section of the language reference still said that a line may not
  end between a key and its `:`, which the corrections of round 1 had made possible. Corrected.
- **Round 3**: one major. `compile --check` said nothing of a wrong count when the library has a
  function of the same name, and two pages said that it did. The check was corrected, and the message
  at the call with it. **This last correction, and the sentences changed for the minors of rounds 2
  and 3, were not judged again.** The correction has tests, which were seen to fail without it.

Old programs: every `.bas` of the repository gives the same bytecode as before, except the tests of what
is now refused.

## What the judges said, 2026-12-30, arrays of every kind

Two judges on a093f03: the adversary, and one that was guardian and reader. Both found the same
blocker, by the letter of the list: `swap` of two elements read them again after the second index had
run, so an index function that changes the other element gave another answer than before. Two majors
of the same cause: a `swap` of a field with an element could leave the element written when the field's record
was gone, and `swap` no longer called an `arr_set@` of the program's own. One major in a page, on where the
rule of the kinds lives. The swap was put back as it was, with one question more to an integer
array, and each of the three programs is answered as before. The minors were corrected: a wrong
article, `docs/decisions.md`, the CHANGELOG, eleven signatures that no test called, and a comment that
promised more than its test.
