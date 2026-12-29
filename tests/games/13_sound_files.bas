rem Sounds and tunes from files of every kind, whole and damaged (tests/games/make_sounds.py),
rem heard in memory. What a sound does once it is one is in 07_sound.bas.
type ear : left, right : endtype

rem What was loudest over n steps.
function listen@(g@, n) local h@, i, ok?
  h@ = ear@(0, 0)
  for i = 1 to n
    ok? = game_step?(g@)
    if test_heard(1) > h@.left then h@.left = test_heard(1)
    if test_heard(2) > h@.right then h@.right = test_heard(2)
  next
  return h@
end function

test_deaf(true)
g@ = game_open@("files", 40, 30)
s@ = sound@(g@, "tests/games/tone.wav")
assert_int(game_clearerror(), 4, "this machine has no audio, told once")

rem ----- the other formats: a sine of half height ------------------------------------
for i = 1 to 3
  if i = 1 then n$ = "ogg"
  if i = 2 then n$ = "mp3"
  if i = 3 then n$ = "flac"
  o@ = sound@(g@, "tests/games/tone." + n$)
  sound_play@(o@)
  h@ = listen@(g@, 14)
  assert_true(h@.left > 0.45 and h@.left < 0.6, n$ + ": " + str$(h@.left))
next

rem ----- damaged files --------------------------------------------------------------
music_play@(g@, "tests/games/tone.wav", true)
for i = 1 to 7
  if i = 7 then n$ = "noise.bin"
  if i = 5 then n$ = "tag_hurt.ogg"
  if i = 6 then n$ = "tag_nobody.wav"
  if i = 1 then n$ = "nobody.wav"
  if i = 2 then n$ = "hurt.ogg"
  if i = 3 then n$ = "short.ogg"
  if i = 4 then n$ = "short.mp3"
  b@ = sound@(g@, "tests/games/" + n$)
  assert_false(ishandle?(b@), n$ + " is no sound")
  assert_int(game_clearerror(), 3, n$ + ", and that is told")
  music_play@(g@, "tests/games/" + n$, true)
  assert_int(game_error(), 3, n$ + " is no tune")
  assert_true(instr(game_errmsg$(), n$) > 0, game_errmsg$())
  assert_true(music_playing?(g@), "and the one before plays on")
  game_clearerror()
next
rem A WAV may say where to loop. That is not looked at, and what is wrong there does no harm.
sound_play@(sound@(g@, "tests/games/list.wav"))
assert_int(game_error(), 0, "a damaged list of loops: " + game_errmsg$())
listen@(g@, 20)
rem Nor in an OGG: this one says for ever, by nothing.
for i = 1 to 13
  if i = 7 then n$ = "ape.ogg"
  if i = 10 then n$ = "behind.wav"
  if i = 11 then n$ = "blocks.wav"
  if i = 12 then n$ = "zeros.mp3"
  if i = 13 then n$ = "trailer.mp3"
  if i = 8 then n$ = "inside.wav"
  if i = 9 then n$ = "open.ogg"
  if i = 1 then n$ = "loops.ogg"
  if i = 2 then n$ = "tag_tone.ogg"
  if i = 3 then n$ = "after.ogg"
  if i = 4 then n$ = "middle.mp3"
  if i = 5 then n$ = "double.wav"
  if i = 6 then n$ = "click.mp3"
  music_play@(g@, "tests/games/" + n$, false)
  assert_int(game_error(), 0, game_errmsg$())
  h@ = listen@(g@, 20)
  assert_true(h@.left > 0.45 and h@.left < 0.6, n$ + " is heard: " + str$(h@.left))
  assert_false(music_playing?(g@), n$ + " ends")
next
rem What follows the last piece of an MP3 does not take that piece away: pieces of 24 ms.
rem What is added is the time of what was heard and not that of the steps: a machine that is busy
rem takes longer steps, and all of two pieces may fit in one of 26 ms (GitHub's Mac, 2026-12-29).
sub lasts(name$, least) local n, t
  music_play@(g@, "tests/games/" + name$, false)
  n = 0
  while music_playing?(g@) and n < 60
    ok? = game_step?(g@)
    n += 1
    t += test_heard(3)
  wend
  assert_true(t >= least, name$ + " is heard for " + str$(t) + " seconds")
endsub
rem The first of three is only the beginning of the next, so two are heard: a tone of 25 ms,
rem and one piece would be 24.
lasts("click.mp3", 0.0245)
lasts("zeros.mp3", 0.0245)
lasts("tone.mp3", 0.19)
lasts("trailer.mp3", 0.19)
rem And what only interrupts it does not end it.
lasts("gap.mp3", 0.48)
lasts("short_gap.mp3", 0.11)
rem Nor do pieces of another rate, or of another kind: files are joined, and all is heard.
lasts("other_rate.mp3", 0.19)
lasts("other_kind.mp3", 0.19)
lasts("two_rates.mp3", 0.38)
lasts("cut.mp3", 0.38)
rem A whole file begins with how many pieces it has. Joined to another it says too few.
lasts("twice.mp3", 0.38)
rem Four channels, and what sounds is in the last two.
music_play@(g@, "tests/games/four.wav", false)
h@ = listen@(g@, 20)
music_play@(g@, "tests/games/nowhere.wav", false)
k@ = listen@(g@, 20)
assert_true(h@.left > 0.2, "heard, with nothing said of loudspeakers")
assert_eq(k@.left, h@.left, "and as loud when they are said to be none")
rem The end of one with 64 bits was once no number at all.
music_play@(g@, "tests/games/double.wav", false)
n$ = ""
on error goto fault
for i = 1 to 16
  ok? = game_step?(g@)
  m$ = ""
  h = test_heard(1)
  if h < 0 or h > 0.6 then n$ = n$ + str$(h) + " "
  n$ = n$ + m$
next
on error goto 0
assert_eq(n$, "", "half height to its end")
rem Too short to begin again: the mixer would never have enough of it.
music_play@(g@, "tests/games/one.wav", true)
listen@(g@, 3)
assert_int(game_error(), 0, "a single sample is a tune")
assert_false(music_playing?(g@), "played once")
end
fault:
m$ = errmsg$()
resume next
