rem ===============================================================
rem  SWARM -- a ship against everything that comes
rem
rem    phosphor examples/swarm.bas
rem
rem  The arrows, or W A S D, fly; SPACE held shoots; B is a bomb: every
rem  shot of theirs is gone, and whoever is in sight is badly hurt. On a
rem  pad: the stick, the lower button and the right one. P waits, F1 says how fast the game goes, ESC leaves.
rem  A wave destroyed whole leaves a prize: a red one is a better gun, a
rem  blue one a shield, a yellow one a bomb.
rem
rem  What it shows: many things that move at once (F1 counts them), a sky
rem  in two parts that go by at different speeds, enemies each with a manner
rem  of its own, and stages read from a text, swarm/waves.txt. The
rem  pictures and the sounds are in the folder swarm, beside this
rem  program; docs/libraries/game.md describes every function.
rem ===============================================================

const WIDE = 384
const HIGH = 216
const SKY = 512                              : rem how wide the pictures of the sky are
const WHITE = 16777215
const NIGHT = 2101776
const GOLD = 3985151
const BLUE = 16762936
const RED = 6048767
const PINK = 11184895
const WHO$ = "moth dart spinner rock queen"
const BEST_GUN = 4

rem Whoever has to be destroyed. age is the seconds since it came in, and
rem home the height it came in at. whole is the life it began with.
type enemy
  pic@, kind$, life, whole, age, vx, vy, home, wait, hurt, wave@
endtype
type bullet
  pic@, vx, vy
endtype
rem A line of waves.txt. left is how many of it are still alive or to
rem come, and missed how many went by.
type wave
  second, kind$, many, gap, home, left, missed
endtype
type spark
  x, y, vx, vy, life, tint
endtype

g@ = game_open@("Swarm", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
endif
game_background@(g@, NIGHT)
game_smooth@(g@, false)                      : rem square pixels, however large the window

rem The sky is two maps of one tile each, that never end. The camera goes
rem to the right, and each goes by with its own share of that; everything
rem that flies has a share of 0, and stays in the window.
sky@("far", 0.12)
sky@("near", 0.55)

rem One picture is loaded once. What flies is a copy of one of these,
rem which are never shown themselves.
ship@ = sprite_camera@(sprite_layer@(sprite@(g@, "swarm/ship.png"), 2), 0, 0)
sprite_hitcircle@(sprite_play@(sprite_frames@(ship@, 32, 20), 1, 2, 12, true), 5)
moth@ = model@("moth", 20, 20, 8)
dart@ = model@("dart", 24, 14, 7)
spinner@ = model@("spinner", 24, 24, 10)
rock@ = model@("rock", 32, 32, 13)
queen@ = model@("queen", 84, 72, 27)
shot@ = sprite_blend@(model@("shot", 14, 6, 4), "light")
spit@ = model@("spit", 10, 10, 3)
prize@ = model@("prize", 16, 16, 12)
boom@ = sprite_blend@(model@("boom", 32, 32, 1), "light")    : rem fire makes brighter what is behind it
waves$ = file_readalltext$(game_folder$() + "swarm/waves.txt")
if waves$ = "" then
  println "swarm/waves.txt: it is empty, or not there"
  game_close@(g@)
  end
endif
if game_error() <> 0 then
  println game_errmsg$()
  end
endif
stages = count_stages()
rem After the check above: with no loudspeaker the game is still a game.
shot_sound@ = sound@(g@, "swarm/shot.wav")
hit_sound@ = sound@(g@, "swarm/hit.wav")
boom_sound@ = sound@(g@, "swarm/boom.wav")
bigboom_sound@ = sound@(g@, "swarm/bigboom.wav")
lost_sound@ = sound@(g@, "swarm/lost.wav")
prize_sound@ = sound@(g@, "swarm/prize.wav")
clear_sound@ = sound@(g@, "swarm/clear.wav")
alarm_sound@ = sound@(g@, "swarm/alarm.wav")
music_volume@(g@, 30)
music_play@(g@, "swarm/tune.ogg", true, 2)   : rem grows for two seconds

waves@ = pdim@()
enemies@ = pdim@()
shots@ = pdim@()                             : rem of the ship
spits@ = pdim@()                             : rem of the others
prizes@ = pdim@()
booms@ = pdim@()                             : rem sprites that play once and go
sparks@ = pdim@()
best = 0
randomize()                                  : rem or every game would be the same one
begin_game()

while game_step?(g@)
  if key_hit?("esc") then break
  if key_hit?("f1") then speed? = not speed?
  if key_hit?("p") then
    waiting? = not waiting?
    music_pause@(g@, waiting?)
  endif
  if not waiting? then
    read_keys()
    play(game_delta(g@))
  endif
  show()
endwhile
game_close@(g@)
end

function sky@(name$, share) local m@
  m@ = tilemap@(g@, "swarm/" + name$ + ".png", SKY, HIGH, 1, 1)
  tilemap_set@(m@, 1, 1, 1)
  return tilemap_camera@(tilemap_repeat@(m@, true), share, 0)
endfunction

rem A picture with its images in a row, hidden, judged as a circle.
function model@(name$, width, height, radius) local s@
  s@ = sprite_frames@(sprite@(g@, "swarm/" + name$ + ".png"), width, height)
  sprite_hitcircle@(sprite_camera@(s@, 0, 0), radius)
  return sprite_visible@(s@, false)
endfunction

function copy@(model@, x, y)
  return sprite_visible@(sprite_move@(sprite_copy@(model@), x, y), true)
endfunction

sub begin_game()
  lives = 3
  bombs = 2
  score = 0
  gun = 1
  stage = 1
  mode$ = "play"
  begin_stage()
  begin_life()
endsub

sub begin_life()
  sprite_visible@(sprite_move@(ship@, 60, HIGH / 2), true)
  shield = 1
  safe = 2.5                                 : rem seconds in which nothing hurts
  reload = 0
endsub

rem How many stages the text has. What is wrong in any of them is said here,
rem before the game begins, and not after two stages were won.
function count_stages() local line$, n, i, found, k, tall
  n = 0
  found = 1
  for i = 1 to wordcount(waves$, chr$(10))
    line$ = trim$(word$(waves$, i, chr$(10)))
    if word$(line$, 1, " ") = "stage" then
      if found = 0 then stop_with(i, "the stage before this one has no wave")
      n += 1
      found = 0
    elseif line$ <> "" and left$(line$, 1) <> "#" then
      if n = 0 then stop_with(i, "a wave before the first stage: " + line$)
      if wordcount(line$, " ") <> 5 then stop_with(i, "a wave has five words, with one space between them: " + line$)
      if position(word$(line$, 2, " "), WHO$) = 0 then stop_with(i, "who is " + word$(line$, 2, " ") + "? There are: " + WHO$)
      for k = 1 to 5
        if k <> 2 and not number?(word$(line$, k, " ")) then stop_with(i, word$(line$, k, " ") + " is not a number (a fraction has a point, as in 0.4): " + line$)
      next
      if val(word$(line$, 3, " ")) < 1 or instr(word$(line$, 3, " "), ".") > 0 then stop_with(i, "how many? 1 or more, and whole: " + line$)
      tall = val(word$(line$, 5, " "))
      if tall <> 0 and (tall < 20 or tall > 200) then stop_with(i, "the height is from 20 to 200, or 0: " + line$)
      found += 1
    endif
  next
  if found = 0 or n = 0 then stop_with(i - 1, "there is no stage, or the last one has no wave")
  return n
endfunction

sub stop_with(line, why$)
  println "swarm/waves.txt, line "; line; ": "; why$
  game_close@(g@)
  end
endsub

rem Digits, and a point at most.
function number?(word$) local i, points
  for i = 1 to len(word$)
    if mid$(word$, i, 1) = "." then
      points += 1
    elseif instr("0123456789", mid$(word$, i, 1)) = 0 then
      return false
    endif
  next
  return points < 2 and len(word$) > points
endfunction

rem Which word of a list it is; 0, none.
function position(name$, list$) local i
  for i = 1 to wordcount(list$, " ")
    if word$(list$, i, " ") = name$ then return i
  next
  return 0
endfunction

rem Reads the waves of this stage out of the text.
sub begin_stage() local line$, n, i, w@
  forget_all(enemies@)
  forget_all(spits@)
  forget_all(shots@)
  forget_all(prizes@)
  for each w@ in waves@
    record_free(w@)
  next
  arr_clear@(waves@)
  clock = 0
  boss@ = pointer@(0)
  title$ = ""
  for i = 1 to wordcount(waves$, chr$(10))
    line$ = trim$(word$(waves$, i, chr$(10)))
    if word$(line$, 1, " ") = "stage" then
      n += 1
      if n = stage then title$ = mid$(line$, 7, 40)
    elseif n = stage and line$ <> "" and left$(line$, 1) <> "#" then
      w@ = wave@()
      w@.second = val(word$(line$, 1, " "))
      w@.kind$ = word$(line$, 2, " ")
      w@.many = val(word$(line$, 3, " "))
      w@.gap = val(word$(line$, 4, " "))
      w@.home = val(word$(line$, 5, " "))
      w@.left = w@.many
      arr_push@(waves@, w@)
    endif
  next
endsub

sub forget_all(list@) local t@
  for each t@ in list@
    sprite_free@(t@.pic@)
    record_free(t@)
  next
  arr_clear@(list@)
endsub

sub forget(list@, t@)
  arr_removeitem@(list@, t@)
  sprite_free@(t@.pic@)
  record_free(t@)
endsub

rem --- what the player asks for ---
sub read_keys() local x, y
  x = pad_axis(1, "leftx")
  y = pad_axis(1, "lefty")
  if key_down?("left") or key_down?("a") or pad_down?(1, "left") then x = -1
  if key_down?("right") or key_down?("d") or pad_down?(1, "right") then x = 1
  if key_down?("up") or key_down?("w") or pad_down?(1, "up") then y = -1
  if key_down?("down") or key_down?("s") or pad_down?(1, "down") then y = 1
  gox = x
  goy = y
  shoot? = key_down?("space") or pad_down?(1, "south")
  bomb? = key_hit?("b") or pad_hit?(1, "east")
  again? = key_hit?("space") or pad_hit?(1, "south")
endsub

rem --- one step ---
sub play(dt)
  move_sky(dt)
  move_sparks(dt)
  if mode$ = "over" or mode$ = "won" then
    rest -= dt
    if rest <= 0 and again? then begin_game()
  elseif mode$ = "lost" then
    rest -= dt
    if rest <= 0 then
      mode$ = "play"
      begin_life()
    endif
  elseif mode$ = "clear" then
    rest -= dt
    fly(dt)
    if rest <= 0 then
      stage += 1
      mode$ = "play"
      begin_stage()
    endif
  else
    clock += dt
    fly(dt)
    send_waves(dt)
  endif
  move_enemies(dt)
  move_bullets(dt)
  if mode$ = "play" or mode$ = "clear" then touch()
endsub

sub move_sky(dt)
  rem After 100 of them both parts are where they began.
  flown = (flown + 100 * dt) mod (SKY * 100)
  game_camera@(g@, flown, 0)
endsub

sub fly(dt) local x, y, i
  x = sprite_x(ship@) + gox * 150 * dt
  y = sprite_y(ship@) + goy * 150 * dt
  x = max(18, min(WIDE - 24, x))
  y = max(26, min(HIGH - 12, y))
  sprite_move@(ship@, x, y)
  safe = max(0, safe - dt)

  reload -= dt
  if shoot? and reload <= 0 then
    reload = 0.13
    sound_play@(shot_sound@, 45, side_of(x))
    if gun = 1 or gun = 3 then shoot_(x, y, 0)
    if gun = 2 or gun = 4 then
      shoot_(x, y - 5, 0)
      shoot_(x, y + 5, 0)
    endif
    if gun >= 3 then
      shoot_(x, y - 4, -12)
      shoot_(x, y + 4, 12)
    endif
  endif
  if bomb? and bombs > 0 and mode$ = "play" then explode_all()
endsub

rem A shot of the ship, so many degrees below straight ahead.
sub shoot_(x, y, slope) local b@
  b@ = bullet@()
  b@.pic@ = sprite_angle@(copy@(shot@, x + 14, y), slope)
  b@.vx = 420 * cos(degtorad(slope))
  b@.vy = 420 * sin(degtorad(slope))
  arr_push@(shots@, b@)
endsub

rem A shot of anybody else: towards an angle, 180 being to the left.
sub spit_(x, y, angle, speed) local b@
  b@ = bullet@()
  b@.pic@ = sprite_tag@(sprite_layer@(copy@(spit@, x, y), 3), "spit")
  b@.vx = speed * cos(degtorad(angle))
  b@.vy = speed * sin(degtorad(angle))
  arr_push@(spits@, b@)
endsub

sub explode_all() local e@
  bombs -= 1
  flash = 0.07
  sound_play@(bigboom_sound@)
  forget_all(spits@)
  for each e@ in enemies@
    if sprite_x(e@.pic@) < WIDE + 10 then wound(e@, 12)
  next
endsub

rem --- the waves ---
sub send_waves(dt) local w@, coming?, y
  for each w@ in waves@
    if w@.many > 0 then
      coming? = true
      if clock >= w@.second then
        w@.many -= 1
        w@.second += w@.gap
        y = w@.home
        if y = 0 then y = 34 + rnd(HIGH - 54)
        bring(w@, y)
      endif
    endif
  next
  if not coming? and ubound(enemies@, 1) = 0 then
    sound_play@(clear_sound@)
    if stage = stages then
      mode$ = "won"
      rest = 1
    else
      mode$ = "clear"
      rest = 3
    endif
  endif
endsub

sub bring(w@, y) local e@
  e@ = enemy@()
  e@.wave@ = w@
  e@.kind$ = w@.kind$
  e@.home = y
  e@.wait = 0.8 + rnd()
  if e@.kind$ = "moth" then
    e@.pic@ = sprite_play@(copy@(moth@, WIDE + 20, y), 1, 2, 8, true)
    e@.life = 1
    e@.vx = -95 - stage * 8
  elseif e@.kind$ = "dart" then
    e@.pic@ = sprite_play@(copy@(dart@, WIDE + 20, y), 1, 2, 12, true)
    e@.life = 2
    e@.vx = -105 - stage * 20
  elseif e@.kind$ = "spinner" then
    e@.pic@ = copy@(spinner@, WIDE + 20, y)
    e@.life = 10 + stage * 3
    e@.vx = -70
  elseif e@.kind$ = "rock" then
    e@.pic@ = copy@(rock@, WIDE + 20, y)
    e@.life = 4
    e@.vx = -45 - rnd(45)
    e@.vy = rnd(30) - 15
  else
    e@.pic@ = sprite_play@(copy@(queen@, WIDE + 50, y), 1, 2, 7, true)
    e@.life = 130 + stage * 60
    boss@ = e@
    sound_play@(alarm_sound@)
  endif
  e@.whole = e@.life
  sprite_tag@(e@.pic@, "enemy")
  arr_push@(enemies@, e@)
endsub

rem --- the manners of each ---
sub move_enemies(dt) local e@, x, y
  for each e@ in enemies@
    e@.age += dt
    e@.wait -= dt
    x = sprite_x(e@.pic@)
    y = sprite_y(e@.pic@)
    if e@.kind$ = "moth" then
      sprite_move@(e@.pic@, x + e@.vx * dt, e@.home + sin(e@.age * 3.2) * 26)
      if e@.wait <= 0 and stage > 1 then
        e@.wait = 2 + rnd() * 3
        aim(x, y, 85)
      endif
    elseif e@.kind$ = "dart" then
      rem It turns towards the ship, but only so fast.
      if x > sprite_x(ship@) then e@.vy += sgn(sprite_y(ship@) - y) * 130 * dt
      e@.vy = max(-70, min(70, e@.vy))
      sprite_moveby@(e@.pic@, e@.vx * dt, e@.vy * dt)
      sprite_angle@(e@.pic@, -e@.vy / 3)
    elseif e@.kind$ = "spinner" then
      rem It comes in, stays for a time and leaves.
      if x > WIDE - 70 - (e@.home mod 50) or e@.age > 9 then sprite_moveby@(e@.pic@, e@.vx * dt, 0)
      sprite_turn@(e@.pic@, 160 * dt)
      if e@.wait <= 0 and x < WIDE - 10 then
        e@.wait = 1.7 - stage * 0.2
        ring(x, y, 6 + stage * 2, e@.age * 40, 70)
      endif
    elseif e@.kind$ = "rock" then
      sprite_moveby@(e@.pic@, e@.vx * dt, e@.vy * dt)
      sprite_turn@(e@.pic@, e@.vx * dt)
    else
      move_queen(e@, x, y, dt)
    endif

    rem One that was hit is pink for a moment.
    if e@.hurt > 0 then
      e@.hurt -= dt
      if e@.hurt <= 0 then sprite_tint@(e@.pic@, WHITE)
    endif
    if x < -30 or y < -40 or y > HIGH + 40 then
      e@.wave@.missed += 1
      e@.wave@.left -= 1
      forget(enemies@, e@)
    endif
  next
endsub

rem The queen has three ways to shoot, one after the other, and more of
rem each in every stage.
sub move_queen(e@, x, y, dt) local i, turn
  sprite_moveby@(e@.pic@, sgn(WIDE - 62 - x) * min(40, abs(WIDE - 62 - x) * 4) * dt, 0)
  sprite_move@(e@.pic@, sprite_x(e@.pic@), HIGH / 2 + 8 + sin(e@.age * 0.9) * 55)
  if e@.age < 2.5 or e@.wait > 0 then return
  turn = int(e@.age / 5) mod 3
  if turn = 0 then
    e@.wait = 1.1 - stage * 0.15
    for i = -stage to stage
      spit_(x - 34, y, towards(x - 34, y) + i * 13, 95 + stage * 10)
    next
  elseif turn = 1 then
    e@.wait = 1.5 - stage * 0.2
    ring(x, y, 12 + stage * 4, e@.age * 57, 65 + stage * 8)
  else
    e@.wait = 0.16 - stage * 0.02
    spit_(x - 34, y, 180 + sin(e@.age * 4) * 50, 110)
  endif
endsub

rem The angle from a place to the ship.
function towards(x, y)
  return radtodeg(atan2(sprite_y(ship@) - y, sprite_x(ship@) - x))
endfunction

sub aim(x, y, speed)
  if x > sprite_x(ship@) + 40 and x < WIDE then spit_(x, y, towards(x, y), speed)
endsub

sub ring(x, y, many, first, speed) local i
  for i = 1 to many
    spit_(x, y, first + i * 360 / many, speed)
  next
endsub

sub move_bullets(dt) local b@, s@, x, y
  for each b@ in shots@
    sprite_moveby@(b@.pic@, b@.vx * dt, b@.vy * dt)
    if sprite_x(b@.pic@) > WIDE + 10 then
      forget(shots@, b@)
    else
      s@ = sprite_firsthit@(b@.pic@, "enemy")
      if ishandle?(s@) then
        sprite_hit(s@, b@)
        forget(shots@, b@)
      endif
    endif
  next
  for each b@ in spits@
    sprite_moveby@(b@.pic@, b@.vx * dt, b@.vy * dt)
    x = sprite_x(b@.pic@)
    y = sprite_y(b@.pic@)
    if x < -8 or x > WIDE + 8 or y < 8 or y > HIGH + 8 then forget(spits@, b@)
  next
  for each b@ in prizes@
    sprite_moveby@(b@.pic@, b@.vx * dt, 0)
    if sprite_x(b@.pic@) < -10 then forget(prizes@, b@)
  next
  for each s@ in booms@
    if not sprite_playing?(s@) then
      arr_removeitem@(booms@, s@)
      sprite_free@(s@)
    endif
  next
endsub

rem --- who hits whom ---
sub sprite_hit(s@, b@) local e@
  for each e@ in enemies@
    if e@.pic@ = s@ then
      burst(sprite_x(b@.pic@), sprite_y(b@.pic@), 2, BLUE)
      wound(e@, 1)
      return
    endif
  next
endsub

sub wound(e@, much)
  e@.life -= much
  if e@.life > 0 then
    e@.hurt = 0.06
    sprite_tint@(e@.pic@, PINK)
    sound_play@(hit_sound@, 40, side_of(sprite_x(e@.pic@)))
  else
    destroy(e@)
  endif
endsub

sub destroy(e@) local x, y, i, w@, q@
  x = sprite_x(e@.pic@)
  y = sprite_y(e@.pic@)
  w@ = e@.wave@
  if e@.kind$ = "queen" then
    earn(2000 * stage)
    for i = 1 to 14
      blast(x + rnd(80) - 40, y + rnd(70) - 35, 1 + rnd() * 1.2)
    next
    burst(x, y, 60, GOLD)
    flash = 0.07
    forget_all(spits@)
    sound_play@(bigboom_sound@)
  else
    earn(10 * val(word$("1 2 15 3", position(e@.kind$, WHO$), " ")))
    blast(x, y, 1)
    burst(x, y, 8, GOLD)
    sound_play@(boom_sound@, 60, side_of(x))
  endif
  rem A large rock is two small ones.
  if e@.kind$ = "rock" and sprite_scale(e@.pic@) = 1 then
    piece(e@, x, y, -35)
    piece(e@, x, y, 35)
  endif
  w@.left -= 1
  if w@.left = 0 and w@.missed = 0 then leave_prize(x, y)
  if e@.kind$ = "queen" then
    rem The bar is of one that is left, if there is any.
    boss@ = pointer@(0)
    for each q@ in enemies@
      if q@.kind$ = "queen" and q@ <> e@ then boss@ = q@
    next
  endif
  forget(enemies@, e@)
endsub

sub earn(points)
  score += points
  best = max(best, score)
endsub

sub piece(e@, x, y, vy) local p@
  p@ = enemy@()
  p@.wave@ = e@.wave@
  p@.wave@.left += 1
  p@.kind$ = "rock"
  p@.pic@ = sprite_tag@(sprite_scale@(copy@(rock@, x, y), 0.55), "enemy")
  p@.life = 2
  p@.vx = e@.vx - 15
  p@.vy = vy
  arr_push@(enemies@, p@)
endsub

rem One of the three prizes: always a gun for who has the first one, and a
rem bomb in its place for who has the best.
sub leave_prize(x, y) local b@, n
  n = 1 + rnd(3)
  if n = 1 and gun = BEST_GUN then n = 3
  if gun = 1 then n = 1
  b@ = bullet@()
  b@.pic@ = sprite_tag@(sprite_frame@(copy@(prize@, min(WIDE - 20, x), y), n), "prize")
  b@.vx = -40
  arr_push@(prizes@, b@)
endsub

sub touch() local s@, b@
  s@ = sprite_firsthit@(ship@, "prize")
  if ishandle?(s@) then
    for each b@ in prizes@
      if b@.pic@ = s@ then
        if sprite_frame(s@) = 1 then gun = min(BEST_GUN, gun + 1)
        if sprite_frame(s@) = 2 then shield = min(3, shield + 1)
        if sprite_frame(s@) = 3 then bombs = min(5, bombs + 1)
        earn(50)
        sound_play@(prize_sound@)
        forget(prizes@, b@)
      endif
    next
  endif
  if safe > 0 then return

  s@ = sprite_firsthit@(ship@, "spit")
  if ishandle?(s@) then
    for each b@ in spits@
      if b@.pic@ = s@ then forget(spits@, b@)
    next
    suffer()
  elseif ishandle?(sprite_firsthit@(ship@, "enemy")) then
    suffer()
  endif
endsub

sub suffer()
  safe = 1.2
  burst(sprite_x(ship@), sprite_y(ship@), 14, BLUE)
  felt? = pad_rumble?(1, 0.6, 0.25)
  if shield > 0 then
    shield -= 1
    sound_play@(boom_sound@)
    return
  endif
  sound_play@(lost_sound@)
  blast(sprite_x(ship@), sprite_y(ship@), 1.5)
  burst(sprite_x(ship@), sprite_y(ship@), 30, GOLD)
  sprite_visible@(ship@, false)
  lives -= 1
  gun = max(1, gun - 1)
  bombs = max(bombs, 1)
  if lives = 0 then
    mode$ = "over"
    rest = 1
  else
    mode$ = "lost"
    rest = 1.2
  endif
endsub

rem --- fire and sparks ---
sub blast(x, y, size)
  arr_push@(booms@, sprite_scale@(sprite_play@(sprite_layer@(copy@(boom@, x, y), 1), 1, 6, 16, false), size))
endsub

sub burst(x, y, many, tint) local i, s@, angle, speed
  for i = 1 to many
    angle = rnd() * 6.283
    speed = 30 + rnd(110)
    s@ = spark@()
    s@.x = x
    s@.y = y
    s@.vx = cos(angle) * speed
    s@.vy = sin(angle) * speed
    s@.life = 0.2 + rnd() * 0.4
    s@.tint = tint
    arr_push@(sparks@, s@)
  next
endsub

sub move_sparks(dt) local s@
  for each s@ in sparks@
    s@.life -= dt
    s@.x += s@.vx * dt
    s@.y += s@.vy * dt
    if s@.life <= 0 then
      arr_removeitem@(sparks@, s@)
      record_free(s@)
    endif
  next
  flash = max(0, flash - dt)
endsub

rem Where a sound is heard: -60 at the left edge of the window, 60 at the
rem right one, for all of it on one side is too much.
function side_of(x)
  return max(-60, min(60, (x / WIDE * 2 - 1) * 60))
endfunction

rem --- what is written over the game ---
sub show() local s@, i, x, y
  x = sprite_x(ship@)
  y = sprite_y(ship@)
  for each s@ in sparks@
    draw_fillrect@(g@, int(s@.x), int(s@.y), 2, 2, s@.tint)
  next
  if sprite_visible?(ship@) then
    rem A ship that nothing hurts blinks.
    if int(safe * 12) mod 2 = 1 then sprite_opacity@(ship@, 90) else sprite_opacity@(ship@, 255)
    for i = 1 to shield
      draw_circle@(g@, x, y, 17 + i * 2, BLUE)
    next
  endif
  draw_opacity@(g@, 170)
  if flash > 0 then draw_fillrect@(g@, 0, 0, WIDE, HIGH, WHITE)
  draw_opacity@(g@, 255)

  draw_fillrect@(g@, 0, 0, WIDE, 14, NIGHT)
  draw_text@(g@, 4, 3, "SHIPS " + str$(lives) + "  BOMBS " + str$(bombs) + "  GUN " + str$(gun), WHITE)
  draw_text@(g@, WIDE - 100, 3, "SCORE " + str$(score), GOLD)
  if ishandle?(boss@) then
    draw_rect@(g@, 90, HIGH - 9, 204, 6, WHITE)
    draw_fillrect@(g@, 92, HIGH - 7, max(0, int(200 * boss@.life / boss@.whole)), 2, RED)
  endif
  if speed? then
    draw_text@(g@, 4, HIGH - 22, str$(int(game_fps(g@))) + " STEPS A SECOND", BLUE)
    i = ubound(enemies@, 1) + ubound(shots@, 1) + ubound(spits@, 1) + ubound(sparks@, 1)
    draw_text@(g@, 4, HIGH - 11, str$(i) + " THINGS", BLUE)
  endif

  if waiting? then middle(100, "WAITING -- P GOES ON", WHITE)
  if mode$ = "play" and clock < 2.5 then
    middle(84, "STAGE " + str$(stage), WHITE)
    middle(100, title$, GOLD)
  endif
  if mode$ = "clear" then middle(92, "STAGE " + str$(stage) + " IS CLEAR", GOLD)
  if mode$ = "won" then middle(84, "THE SWARM IS NO MORE", GOLD)
  if mode$ = "over" then middle(84, "NO SHIPS LEFT", RED)
  if mode$ = "won" or mode$ = "over" then
    middle(100, "BEST " + str$(best), WHITE)
    middle(116, "SPACE TO PLAY AGAIN", WHITE)
  endif
endsub

sub middle(y, text$, tint)
  draw_text@(g@, WIDE / 2 - len(text$) * 4, y, text$, tint)
endsub
