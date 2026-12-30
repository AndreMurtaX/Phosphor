' ===============================================================
'  STARS -- a small game: catch the stars, keep clear of the rocks
'
'    phosphor examples/stars.bas
'
'  The arrows, or A and D, move the ship, and so does the left stick
'  of a pad. ESC leaves. The pictures and sounds are in the folder
'  stars, beside this program; docs/libraries/game.md and
'  game-audio.md describe every function.
'
'  To give it to somebody as an application of its own:
'
'    phosphor compile examples/stars.bas stars.pbc
'    phosphor pack --assets examples/stars stars.pbc Stars.exe
'
'  That is on Windows: name it Stars on Linux and Stars.app on macOS.
' ===============================================================

const WIDE = 320
const HIGH = 240
const WHITE = 16777215
const NIGHT = 2101776

type thing
  pic@, speed, turn
end type

g@ = game_open@("Stars", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, NIGHT)
game_smooth@(g@, false)                      ' square pixels, however large the window

' One picture is loaded once. What falls are copies of these two, which
' share it and are never shown themselves.
ship@ = sprite_layer@(sprite@(g@, "stars/ship.png"), 2)
star_model@ = sprite@(g@, "stars/star.png")
rock_model@ = sprite@(g@, "stars/rock.png")
if game_error() <> 0 then
  println game_errmsg$()
  end
end if
' After the check above: with no loudspeaker the game is still a game.
catch@ = sound@(g@, "stars/catch.wav")
crash@ = sound@(g@, "stars/crash.wav")

sprite_hitcircle@(ship@, 6)
sprite_frames@(star_model@, 12, 12)          ' two frames, side by side
sprite_play@(star_model@, 1, 2, 4, true)     ' 4 a second, for ever
sprite_tag@(star_model@, "star")
sprite_tag@(rock_model@, "rock")
sprite_hitcircle@(rock_model@, 7)
sprite_visible@(star_model@, false)
sprite_visible@(rock_model@, false)

falling@ = pdim@()
best = 0
randomize()                                  ' or every game would be the same one
begin_game()

' One turn of this loop is one picture on the screen, 60 a second.
while game_step?(g@)
  if key_hit?("esc") then break
  if playing? then
    play(game_delta(g@))
  else
    draw_text@(g@, 104, 110, "PRESS SPACE", WHITE)
    if key_hit?("space") or pad_hit?(1, "south") then begin_game()
  end if
  draw_text@(g@, 6, 6, "SCORE " + str$(score), WHITE)
  draw_text@(g@, WIDE - 78, 6, "BEST " + str$(best), WHITE)
end while
game_close@(g@)
end

sub begin_game() local t@
  for each t@ in falling@
    sprite_free@(t@.pic@)
    record_free(t@)
  next
  arr_clear@(falling@)
  sprite_move@(ship@, WIDE / 2, HIGH - 20)
  sprite_tint@(ship@, WHITE)
  score = 0
  wait_ = 0
  playing? = true
end sub

' dt is the time since the last picture, in seconds: a speed times dt is
' the same movement on a fast machine and on a slow one.
sub play(dt) local x, t@, hit@
  x = sprite_x(ship@) + steering() * 160 * dt
  sprite_move@(ship@, max(10, min(WIDE - 10, x)), HIGH - 20)

  wait_ -= dt
  if wait_ <= 0 then
    drop_one()
    wait_ = 0.6 / (1 + score / 20)
  end if

  for each t@ in falling@
    sprite_moveby@(t@.pic@, 0, t@.speed * dt)
    sprite_turn@(t@.pic@, t@.turn * dt)
    if sprite_y(t@.pic@) > HIGH + 20 then forget(t@)
  next

  hit@ = sprite_firsthit@(ship@, "star")
  if ishandle?(hit@) then
    score += 1
    best = max(best, score)
    ' It is heard on the side where it was caught.
    sound_play@(catch@, 70, side_of(hit@))
    for each t@ in falling@
      if t@.pic@ = hit@ then forget(t@)
    next
  end if
  if ishandle?(sprite_firsthit@(ship@, "rock")) then
    playing? = false
    sprite_tint@(ship@, 5263615)
    sound_play@(crash@)
  end if
end sub

' -100 at the left edge of the window, 100 at the right one.
function side_of(s@)
  return max(-100, min(100, (sprite_x(s@) / WIDE * 2 - 1) * 100))
end function

function steering() local way
  way = pad_axis(1, "leftx")
  if key_down?("left") or key_down?("a") then way = -1
  if key_down?("right") or key_down?("d") then way = 1
  return way
end function

sub drop_one() local t@
  t@ = thing@()
  if rnd(100) < 60 then
    t@.pic@ = sprite_copy@(star_model@)
  else
    t@.pic@ = sprite_copy@(rock_model@)
    t@.turn = rnd(180) - 90
  end if
  t@.speed = 50 + rnd(50) + score * 2
  sprite_move@(t@.pic@, 10 + rnd(WIDE - 20), -10)
  sprite_visible@(t@.pic@, true)
  arr_push@(falling@, t@)
end sub

sub forget(t@)
  arr_removeitem@(falling@, t@)
  sprite_free@(t@.pic@)
  record_free(t@)
end sub
