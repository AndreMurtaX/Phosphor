rem Music that comes and goes while other music comes and goes. It is mixed into memory.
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

rem What was loudest in the last step, after so many seconds of them.
function loudest(g@, seconds) local gone, ok?
  gone = 0
  while gone < seconds
    ok? = game_step?(g@)
    gone = gone + game_delta(g@)
  endwhile
  if test_heard(1) > test_heard(2) then return test_heard(1)
  return test_heard(2)
end function

rem Rounded: a mixer works in single precision.
function r(x)
  return round(x * 1000) / 1000
end function

test_deaf(true)
g@ = game_open@("fades", 40, 30)

rem A fade in the middle of another goes on from what is heard, and never up.
music_play@(g@, "tests/games/tone.wav", true, 10)
x = loudest(g@, 1)
music_stop@(g@, 2)
y = loudest(g@, 0.02)
assert_true(x > 0.02 and x < 0.09, "a tenth of the way: " + str$(x))
assert_true(y > 0.02 and y <= x + 0.01, "it goes down from there: " + str$(y))
music_volume@(g@, 50)
z = loudest(g@, 0.02)
assert_true(z < y * 0.6, "the volume is of what is left: " + str$(z))
music_volume@(g@, 100)
music_stop@(g@)
rem Told at every step, it is over in the time of the first.
music_play@(g@, "tests/games/tone.wav", true)
for i = 1 to 80
  music_stop@(g@, 1)
  ok? = game_step?(g@)
next
assert_false(music_playing?(g@), "80 steps of 60 later")
rem A shorter time counts, a longer one does not.
music_play@(g@, "tests/games/tone.wav", true)
music_stop@(g@, 30)
x = loudest(g@, 0.2)
music_stop@(g@, 0.3)
x = loudest(g@, 0.5)
assert_false(music_playing?(g@), "sooner than was said first")
rem A stop is for both, the one that comes and the one that goes.
music_play@(g@, "tests/games/tone.wav", true)
x = loudest(g@, 0.1)
music_play@(g@, "tests/games/left.wav", true, 20)
x = loudest(g@, 0.5)
music_stop@(g@, 0.5)
x = loudest(g@, 0.7)
h@ = listen@(g@, 3)
assert_eq(h@.right, 0, "the one before is over as well")
assert_eq(h@.left, 0, "and this one")
assert_false(music_playing?(g@), "and it says so")
rem The one that goes is still music when the new one was short.
music_play@(g@, "tests/games/tone.wav", true)
x = loudest(g@, 0.1)
music_play@(g@, "tests/games/left.wav", false, 5)
x = loudest(g@, 1)
h@ = listen@(g@, 3)
assert_true(h@.right > 0.1, "the one before is heard: " + str$(h@.right))
assert_true(music_playing?(g@), "so music plays")
rem Paused while it ends, it is gone when another comes, and no pause wakes it.
music_stop@(g@)
music_play@(g@, "tests/games/tone.wav", true)
x = loudest(g@, 0.1)
music_stop@(g@, 3)
music_pause@(g@, true)
music_play@(g@, "tests/games/left.wav", true, 0.2)
music_pause@(g@, true)
music_pause@(g@, false)
x = loudest(g@, 0.3)
h@ = listen@(g@, 3)
assert_eq(h@.right, 0, "only the new one")
assert_true(h@.left > 0.4, "is heard: " + str$(h@.left))
music_stop@(g@)
game_close@(g@)
end
