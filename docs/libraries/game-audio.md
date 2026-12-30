# game-audio — the sounds and the music of a game

`host/packages/PhosphorGameAudio.pas` · 11 functions · opt-in host package, linked into
the shipped host with [game](game.md)

## What it is for

Short sounds that answer what happens in a game, up to 32 of them at once, and one tune
behind it all.

```basic
g@ = game_open@("Noise", 320, 200)
jump@ = sound@(g@, "art/jump.wav")
music_play@(g@, "art/tune.ogg", true)
music_volume@(g@, 40)

while game_step?(g@)
  if key_hit?("space") then sound_play@(jump@)
end while
game_close@(g@)
```

It uses SDL3_mixer, whose file the releases of Phosphor carry, `scripts/get-sdl` puts
beside a `phosphor` you compiled, and `phosphor pack` sends along with a program that calls
`sound@` or `music_play@`. It is loaded at the first of those.

Files are looked for, and mistakes are told, as in [the rest of a game](game.md):
`game_error()` is `2` for a file that is not there, `3` for one that is no sound or cannot
be read, and `4` when SDL3_mixer itself is missing, where `sound@` answers `0`. Sounds and
music count in the 1024 MB of the game, and past that these calls **raise**.

## Sounds

| function | what it answers |
| --- | --- |
| `sound@(g@, file$) → handle` | a sound: a WAV, OGG Vorbis, MP3 or FLAC file. Loops marked inside the file are not followed. `0` when it is missing or cannot be read. It goes with the game |
| `sound_play@(s@) → handle` | `s@`, which begins to play. If it is playing already, it is heard twice |
| `sound_play@(s@, volume, side) → handle` | the same, `volume` from 0 to 100, `side` from -100, all on the left, to 100, all on the right |
| `sound_stop@(s@) → handle` | `s@`, silent, however many times it was playing |
| `sound_playing?(s@) → bool` | whether it is still heard |
| `sound_free@(s@) → handle` | `0`. It is gone, and stops |

32 sounds are heard at once. One more takes the place of the one that began first.

## Music

One tune at a time. It is read from memory as it plays, so a long one costs its file's size.

| function | what it answers |
| --- | --- |
| `music_play@(g@, file$, again) → handle` | `g@`. The file plays, for ever if `again` is true, or once. Another tune gives way to it; the same one goes on where it is, and one that is paused stays paused until `music_pause@(g@, false)`. A tune shorter than a thousandth of a second plays once. When the file cannot be read, what was playing stays |
| `music_play@(g@, file$, again, seconds) → handle` | the same, growing from silence in that time, 0 to 60. The tune that was playing fades in the same time, so one goes as the other comes |
| `music_stop@(g@) → handle` | `g@`, with no music |
| `music_stop@(g@, seconds) → handle` | the music fades from what is heard of it and is over in that time, 0 to 60, or sooner when it was ending already. Until then it is playing. A tune asked for while it goes begins again |
| `music_pause@(g@, on) → handle` | `g@`. The music waits where it is, or goes on |
| `music_playing?(g@) → bool` | whether it is heard: `false` once it is over, stopped or paused |
| `music_volume@(g@, n) → handle` | `g@`. How loud the music is, 0 to 100, for this tune and the next ones |
| `game_volume@(g@, n) → handle` | `g@`. How loud everything is, 0 to 100, music and sounds |

## Notes

- **A machine with no audio still plays the game**, in silence. The first `sound@` or
  `music_play@` says so in `game_error()`, `4`, and works: sounds last what they would have
  lasted, counting 0.1 seconds at most for each step.
- **Check `game_error()` after the pictures and before the sounds**, or forget the `4` with
  `game_clearerror()`: a game should not stop because nobody can hear it.
- **Sounds play by themselves.** They go on while the program is busy, even between two
  steps, except on a machine with no audio, where they move with `game_step?`.
- **A damaged file is not always told.** An OGG carries sums, and one wrong byte in it is `3`;
  so is a WAV that was cut. An MP3 or a FLAC is `3` only when nothing can be read at its
  beginning: damaged further on, it is heard in part, as silence or as noise, with no error.
- **One channel or two.** A file with more is played, but SDL3_mixer does not know every order
  they come in, and the voice in the middle may come from one side or be lost. The names of
  loudspeakers in a WAV are not followed: its channels are taken in their usual order.
- **An MP3 joined from files of different rates** plays on, but what is not at the rate of its
  beginning is heard too fast or too slow, and a part of fewer than 13 pieces may be left
  out: a third of a second at 44,100 Hz, nine tenths at 8,000. Give the files one rate before
  joining them.
- **An MP3 of "free format"**, which hardly any program writes, is not read.
- **Play files you trust.** The readers of SDL3_mixer were written for a game's own files, and
  one made to do harm might.
