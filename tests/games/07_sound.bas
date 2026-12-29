rem Sounds and music, heard in memory: tone.wav is a square wave of exactly half the full
rem height, so what comes out is known by arithmetic (tests/games/make_sounds.py). A step
rem is 1/60 s and the tone 0.2 s, twelve steps; nothing here asks for the exact step.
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

rem Rounded: a mixer works in single precision.
function r(x)
  return round(x * 1000) / 1000
end function

test_deaf(true)
g@ = game_open@("sound", 40, 30)
assert_int(game_error(), 0, "a game opens with no word about sound")
assert_false(music_playing?(g@), "nothing plays yet")
s@ = sound@(g@, "tests/games/tone.wav")
assert_true(ishandle?(s@), "a sound")
assert_int(game_clearerror(), 4, "this machine has no audio, told once")
t@ = sound@(g@, "tests/games/left.wav")
assert_int(game_error(), 0, "and not again")
h@ = listen@(g@, 3)
assert_eq(h@.left, 0, "silence before anything plays")

rem ----- volume and side ------------------------------------------------------------
assert_true(sound_play@(s@) = s@, "it answers the sound")
assert_true(sound_playing?(s@), "it plays")
assert_false(sound_playing?(t@), "the other does not")
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.5, "as loud as the file, left")
assert_eq(r(h@.right), 0.5, "and right")
h@ = listen@(g@, 30)
assert_false(sound_playing?(s@), "0.2 seconds later it is over")
h@ = listen@(g@, 2)
assert_eq(h@.left, 0, "and silent")

sound_play@(s@, 50, 0)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.25, "half the volume")
sound_stop@(s@)
assert_false(sound_playing?(s@), "stopped")
sound_play@(s@, 100, -100)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.5, "all on the left")
assert_eq(r(h@.right), 0, "nothing on the right")
sound_stop@(s@)
sound_play@(s@, 100, 50)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.25, "half way to the right leaves half on the left")
assert_eq(r(h@.right), 0.5, "and the right whole")
sound_stop@(s@)
sound_play@(t@)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.5, "a file with two sides keeps them")
assert_eq(r(h@.right), 0, "and its silence")
sound_stop@(t@)
rem A free place is taken again: what the last one there was given does not stay.
sound_play@(s@)
h@ = listen@(g@, 3)
assert_eq(r(h@.right), 0.5, "both sides again")

rem ----- several at once ------------------------------------------------------------
sound_stop@(s@)
sound_play@(s@, 40, 0)
sound_play@(t@, 40, 0)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.4, "two together: 0.2 and 0.2")
assert_eq(r(h@.right), 0.2, "and one alone")
sound_stop@(t@)
h@ = listen@(g@, 2)
assert_eq(r(h@.left), 0.2, "stopping one leaves the other")
sound_stop@(s@)
sound_play@(t@, 1, 0)
for i = 1 to 31
  sound_play@(s@, 1, 0)
next
assert_true(sound_playing?(t@), "32 at once, the first among them")
sound_play@(s@, 1, 0)
assert_false(sound_playing?(t@), "one more, and the first to begin gives its place")
sound_stop@(s@)
assert_false(sound_playing?(s@), "all the others are stopped")

rem ----- the whole game -------------------------------------------------------------
game_volume@(g@, 50)
sound_play@(s@)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.25, "the volume of everything")
game_volume@(g@, 100)
sound_stop@(s@)

rem ----- music ----------------------------------------------------------------------
assert_true(music_play@(g@, "tests/games/tone.wav", true) = g@, "it answers the game")
h@ = listen@(g@, 30)
assert_true(music_playing?(g@), "for ever: 0.5 seconds of a tune of 0.2")
assert_eq(r(h@.left), 0.5, "heard")
music_volume@(g@, 20)
listen@(g@, 1)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.1, "its own volume")
sound_play@(s@)
h@ = listen@(g@, 3)
assert_eq(r(h@.left), 0.6, "which the sounds do not have")
sound_stop@(s@)
music_pause@(g@, true)
assert_false(music_playing?(g@), "paused")
listen@(g@, 1)
h@ = listen@(g@, 2)
assert_eq(h@.left, 0, "is silence")
music_play@(g@, "tests/games/tone.wav", true)
assert_false(music_playing?(g@), "asked again for the same, it stays as it was")
music_pause@(g@, false)
assert_true(music_playing?(g@), "and goes on")
rem What it is doing already, but only once: the loop ends.
music_play@(g@, "tests/games/tone.wav", false)
listen@(g@, 30)
assert_false(music_playing?(g@), "to its end this time")
music_volume@(g@, 100)
music_play@(g@, "tests/games/tone.wav", true)
game_clearerror()
music_play@(g@, "tests/games/none.ogg", true)
assert_int(game_clearerror(), 2, "a tune that is not there")
assert_true(music_playing?(g@), "leaves the one that was")
music_stop@(g@)
assert_false(music_playing?(g@), "stopped")

rem ----- the other formats: a sine of half height ------------------------------------
for i = 1 to 3
  if i = 1 then n$ = "ogg"
  if i = 2 then n$ = "mp3"
  if i = 3 then n$ = "flac"
  o@ = sound@(g@, "tests/games/tone." + n$)
  sound_play@(o@)
  h@ = listen@(g@, 14)
  assert_true(h@.left > 0.45 and h@.left < 0.55, n$ + ": " + str$(h@.left))
next

rem ----- mistakes -------------------------------------------------------------------
assert_int(game_error(), 0, game_errmsg$())
b@ = sound@(g@, "tests/games/box.ttf")
assert_false(ishandle?(b@), "a font is no sound")
assert_int(game_clearerror(), 3, "and that is told")
b@ = sound@(g@, "tests/games/none.wav")
assert_int(game_clearerror(), 2, "no such file")
sound_play@(sound@(g@, "tests/games/none.wav"))
assert_eq(game_error(), 2, "still the missing file, through the call round it")
sound_stop@(t@)
sound_play@(b@)
assert_eq(game_error(), 1, "and later a mistake of its own")
b@ = sound@(pointer@(0), "tests/games/tone.wav")
assert_int(game_clearerror(), 1, "no such game")
on error goto fault
m$ = ""
sound_play@(s@, 101, 0)
on error goto 0
assert_eq(m$, "sound_play@: the volume must be between 0 and 100", "too loud")
on error goto fault
m$ = ""
sound_play@(s@, 100, -101)
on error goto 0
assert_eq(m$, "sound_play@: the side must be between -100 and 100", "too far")

rem ----- the end --------------------------------------------------------------------
sound_play@(s@)
assert_false(ishandle?(sound_free@(s@)), "gone")
assert_false(sound_playing?(s@), "with what it was playing")
assert_int(game_clearerror(), 1, "a sound no more")
music_play@(g@, "tests/games/tone.wav", true)
sound_play@(t@)
game_close@(g@)
assert_false(ishandle?(t@), "the sounds go with their game")
g@ = game_open@("again", 40, 30)
assert_false(music_playing?(g@), "and the music too")

rem With an audio device, here SDL's own that throws the sound away: the same calls, and
rem the time is the device's.
game_close@(g@)
test_deaf(false)
g@ = game_open@("device", 40, 30)
s@ = sound@(g@, "tests/games/tone.wav")
assert_int(game_error(), 0, game_errmsg$())
sound_play@(s@)
music_play@(g@, "tests/games/tone.ogg", true)
assert_true(sound_playing?(s@), "it plays")
for i = 1 to 60
  ok? = game_step?(g@)
next
assert_false(sound_playing?(s@), "and ends by itself")
assert_true(music_playing?(g@), "while the music goes on")
rem The run ends with everything alive.
end
fault:
m$ = errmsg$()
resume next
