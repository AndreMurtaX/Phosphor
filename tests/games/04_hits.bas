rem Who hits whom, and frames in a picture. Pictures here are 10 by 10 unless said.
a$ = "gametest-04.png"
r$ = "rrrrrrrrrr"
t$ = r$
for i = 2 to 10
  t$ = t$ + chr$(10) + r$
next
test_picture(a$, t$)
g@ = game_open@("h", 60, 60)
a@ = sprite_move@(sprite@(g@, a$), 20, 20)
b@ = sprite_move@(sprite@(g@, a$), 29, 20)
assert_true(sprite_hits?(a@, b@), "one pixel in")
sprite_move@(b@, 30, 20)
assert_false(sprite_hits?(a@, b@), "side by side is not a hit")
sprite_move@(b@, 29, 31)
assert_false(sprite_hits?(a@, b@), "apart downwards")
assert_false(sprite_hits?(a@, a@), "never itself")

rem Turned by 45 degrees its corner reaches 5 * sqr(2) = 7.07.
sprite_move@(b@, 32, 20)
sprite_angle@(b@, 45)
assert_true(sprite_hits?(a@, b@), "the corner reaches: 12 < 5 + 7.07")
sprite_move@(b@, 32.1, 20)
assert_false(sprite_hits?(a@, b@), "12.1 is past it")
sprite_move@(b@, 31, 31)
assert_false(sprite_hits?(a@, b@), "but a turned box has no corner on the diagonal")
sprite_angle@(b@, 0)

rem Scale counts.
sprite_move@(b@, 34, 20)
assert_false(sprite_hits?(a@, b@), "14 apart")
sprite_scale@(b@, 2)
assert_true(sprite_hits?(a@, b@), "until one is twice as big")
sprite_scale@(b@, 1)

rem Smaller shapes about the same centre.
sprite_move@(b@, 27, 20)
sprite_hitbox@(a@, 4, 10)
sprite_hitbox@(b@, 4, 10)
assert_false(sprite_hits?(a@, b@), "narrow boxes: 7 apart, 2 + 2")
sprite_move@(b@, 23, 20)
assert_true(sprite_hits?(a@, b@), "3 apart")
sprite_hitcircle@(a@, 5)
sprite_hitcircle@(b@, 5)
sprite_move@(b@, 27, 27)
assert_true(sprite_hits?(a@, b@), "circles 9.9 apart")
sprite_move@(b@, 27.2, 27.2)
assert_false(sprite_hits?(a@, b@), "10.2 apart, though their boxes meet")
sprite_hitbox@(b@, 10, 10)
assert_true(sprite_hits?(a@, b@), "a circle and a box: its corner is 3.1 away")
assert_true(sprite_hits?(b@, a@), "and the other way round")
sprite_move@(b@, 29, 29)
assert_false(sprite_hits?(a@, b@), "the corner is 5.66 away")

rem By tag, the first in order of creation; a hidden one is not there.
sprite_hitbox@(a@, 10, 10)
sprite_move@(b@, 22, 20)
c@ = sprite_move@(sprite_tag@(sprite_copy@(b@), "coin"), 21, 20)
assert_eq(sprite_tag$(c@), "coin", "its tag")
assert_false(ishandle?(sprite_firsthit@(a@, "wall")), "no wall")
assert_true(sprite_firsthit@(a@, "coin") = c@, "the coin")
sprite_tag@(b@, "coin")
assert_true(sprite_firsthit@(a@, "coin") = b@, "the older one first")
sprite_visible@(b@, false)
assert_true(sprite_firsthit@(a@, "coin") = c@, "a hidden one hits nothing")
assert_false(sprite_hits?(a@, b@), "either way")
sprite_free@(c@)
assert_false(ishandle?(sprite_firsthit@(a@, "coin")), "none left")

rem Frames: 5 by 2, so four, and rows after columns.
s@ = sprite_frames@(sprite@(g@, a$), 5, 2)
assert_int(sprite_frame(s@), 1, "the first")
assert_eq(sprite_width(s@), 5, "a frame's width")
assert_eq(sprite_height(s@), 2, "a frame's height")
sprite_frame@(s@, 10)
assert_int(sprite_frame(s@), 10, "two columns, five rows: ten of them")
on error goto fault
m$ = ""
sprite_frame@(s@, 11)
on error goto 0
assert_eq(m$, "sprite_frame@: there is no frame 11: this sprite has 10", "and no more")

rem Playing: to its end and stops there; round and round; and asked twice it goes on.
sprite_play@(s@, 2, 4, 1000, false)
assert_true(sprite_playing?(s@), "it plays")
assert_int(sprite_frame(s@), 2, "from its first frame")
ok? = game_step?(g@)
assert_int(sprite_frame(s@), 4, "17 frames later it is at the last")
assert_false(sprite_playing?(s@), "and has stopped")
sprite_play@(s@, 1, 2, 10, true)
n = 0
for i = 1 to 15
  ok? = game_step?(g@)
  sprite_play@(s@, 1, 2, 10, true)
  if sprite_frame(s@) = 2 then n = n + 1
next
assert_true(n >= 4 and n <= 11, "said at every step, it still moves on")
assert_true(sprite_playing?(s@), "a loop does not end")
sprite_stop@(s@)
assert_false(sprite_playing?(s@), "until it is stopped")

rem Many come and go; the ones that stay keep their order.
k@ = pdim@(200)
for i = 1 to 200
  k@[i] = sprite_tag@(sprite_move@(sprite_copy@(a@), 20, 20), "k" + str$(i))
next
for i = 1 to 200
  if i mod 7 <> 0 then sprite_free@(k@[i])
next
ok? = game_step?(g@)
assert_true(sprite_firsthit@(a@, "k7") = k@[7], "k7 stayed")
assert_true(sprite_firsthit@(a@, "k196") = k@[196], "k196 stayed")
assert_false(ishandle?(sprite_firsthit@(a@, "k8")), "k8 went")
game_close@(g@)
assert_false(ishandle?(k@[7]), "all gone with the game")
kill(a$)
end
fault:
m$ = errmsg$()
resume next
