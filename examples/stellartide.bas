' ===============================================================
'  MARE ESTELAR -- cardumes do espaco profundo
'
'    Setas ou WASD movem a nave em todas as direcoes, ESPACO atira,
'    SHIFT segurado liga o campo de forca, P pausa, ESC sai.
'
'  Cada corrente traz cardumes de tres especies: medusas que
'  ondulam, olhos que giram em roda e peixes que cruzam a tela.
'  O campo de forca gasta energia e destroi o que encosta nele.
'  A cada doze criaturas destruidas cai uma capsula, que enche a
'  energia e da tiro duplo por algum tempo.
'
'  As imagens e os sons estao na pasta stellartide, ao lado do programa.
' ===============================================================

const WIDE = 480
const HIGH = 640
const WHITE = 16777215
const DEEP = 2756102
const TEAL = 13689951
const CORAL = 3896552
const GOLD = 6084351
const GREY = 6310470

const SHIP_SPEED = 250
const FIELD_RADIUS = 32
const KILLS_FOR_CAPSULE = 12
const SOUNDS$ = "stellartide/sons/"

' age comeca negativa: e o tempo que falta para a criatura entrar.
type creature
  pic@, kind, age, base, phase, side, speed, wait
end type

type bullet
  pic@, vx, vy
end type

g@ = game_open@("Stellar Tide", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, DEEP)
game_smooth@(g@, false)

' Modelos escondidos: o que aparece no jogo e copia de um deles.
models@ = pdim@(3)
models@[1] = sheet@("alien1_g", 32, 32, 12)
models@[2] = sheet@("alien2_p", 32, 32, 13)
models@[3] = sheet@("alien3_y", 32, 32, 12)
splats@ = pdim@(3)
splats@[1] = sheet@("splat_g", 32, 32, 1)
splats@[2] = sheet@("splat_p", 32, 32, 1)
splats@[3] = sheet@("splat_y", 32, 32, 1)
spit_model@ = sheet@("alien_bullet", 16, 8, 4)
shot_model@ = drawing@("tiro", 6, 16, 5)
capsule_model@ = drawing@("capsula", 24, 24, 14)
ship@ = sprite_layer@(drawing@("nave", 44, 44, 11), 2)
if game_error() <> 0 then
  println game_errmsg$()
  game_close@(g@)
  end
end if

' Depois da conferencia acima: sem som, o jogo continua sendo jogo.
shot_sound@ = sound@(g@, SOUNDS$ + "Weapons/Lasers/sfx_wpn_laser2.wav")
spit_sound@ = sound@(g@, SOUNDS$ + "Weapons/Lasers/sfx_wpn_laser8.wav")
pop_sound@ = sound@(g@, SOUNDS$ + "Explosions/Shortest/sfx_exp_shortest_hard1.wav")
lost_sound@ = sound@(g@, SOUNDS$ + "Explosions/Long/sfx_exp_long1.wav")
clear_sound@ = sound@(g@, SOUNDS$ + "General Sounds/Fanfares/sfx_sounds_fanfare1.wav")
capsule_sound@ = sound@(g@, SOUNDS$ + "General Sounds/Positive Sounds/sfx_sounds_powerup2.wav")
start_sound@ = sound@(g@, SOUNDS$ + "General Sounds/Menu Sounds/sfx_menu_select1.wav")

' O plancton desce sempre, atras de tudo.
plankton@ = particles_layer@(particles_area@(particles_move@(particles@(g@), WIDE / 2, -10), WIDE, 0), -1)
particles_speed@(particles_angle@(plankton@, 90, 8), 40, 130)
particles_life@(particles_scale@(plankton@, 0.25, 0.5), 6, 15)
particles_flow@(particles_opacity@(particles_tint@(plankton@, TEAL, WHITE), 150, 60), 9)

flame@ = particles_layer@(particles@(g@), 1)
particles_speed@(particles_angle@(flame@, 90, 24), 90, 170)
particles_life@(particles_scale@(flame@, 1.1, 0.2), 0.12, 0.3)
particles_blend@(particles_tint@(flame@, GOLD, CORAL), "light")

sparks@ = particles_layer@(particles@(g@), 3)
particles_speed@(particles_life@(sparks@, 0.3, 0.9), 50, 220)
particles_blend@(particles_tint@(sparks@, GOLD, CORAL), "light")

creatures@ = pdim@()
shots@ = pdim@()
spits@ = pdim@()
capsules@ = pdim@()
bursts@ = pdim@()
best = 0
mode$ = "title"
randomize()

while game_step?(g@)
  if key_hit?("esc") then break
  if key_hit?("p") and mode$ = "play" then
    paused? = not paused?
    particles_pause@(plankton@, paused?)
    particles_pause@(flame@, paused?)
    particles_pause@(sparks@, paused?)
  end if
  if not paused? then play(game_delta(g@))
  show()
end while
game_close@(g@)
end

' --- imagens -----------------------------------------------------

function sheet@(name$, w, h, radius) local s@
  s@ = sprite_frames@(sprite@(g@, "stellartide/" + name$ + ".png"), w, h)
  return sprite_visible@(sprite_hitcircle@(s@, radius), false)
end function

' Desenhada com o dobro do tamanho, para ficar nitida na janela maior.
function drawing@(name$, w, h, radius) local s@
  s@ = sprite_svg@(g@, "stellartide/" + name$ + ".svg", w * 2, h * 2)
  sprite_scale@(sprite_hitcircle@(s@, radius * 2), 0.5)
  return sprite_visible@(s@, false)
end function

function copy@(model@, x, y)
  return sprite_visible@(sprite_move@(sprite_copy@(model@), x, y), true)
end function

' --- comeco ------------------------------------------------------

sub begin_game()
  forget_all(creatures@)
  forget_all(shots@)
  forget_all(spits@)
  forget_all(capsules@)
  score = 0
  lives = 3
  kills = 0
  tide = 1
  double_time = 0
  mode$ = "play"
  sound_play@(start_sound@)
  begin_life()
  begin_tide()
end sub

sub begin_life()
  sprite_visible@(sprite_move@(ship@, WIDE / 2, HIGH - 80), true)
  alive? = true
  safe = 2
  reload = 0
  energy = 100
  field? = false
end sub

sub begin_tide() local school, i, many, kind, base, side
  message = 2
  many = 5 + min(tide, 4)
  for school = 1 to 3 + min(tide, 5)
    kind = (school + tide - 2) mod 3 + 1
    base = 110 + rnd(WIDE - 220)
    side = rnd(2) * 2 - 1
    for i = 1 to many
      bring(kind, school * 3.6 - 2 + (i - 1) * 0.4, base, i, many, side)
    next
  next
end sub

sub bring(kind, delay, base, i, many, side) local c@
  c@ = creature@()
  c@.kind = kind
  c@.pic@ = sprite_play@(sprite_copy@(models@[kind]), 1, val(word$("8 7 4", kind, " ")), 10, true)
  c@.age = -delay
  c@.base = base
  c@.side = side
  c@.speed = 1 + min(tide, 10) * 0.06
  c@.wait = 1 + rnd() * 4
  if kind = 2 then
    ' A roda entra inteira de uma vez, cada olho no seu lugar.
    c@.age = -delay + (i - 1) * 0.4
    c@.phase = i * 360 / many
  end if
  arr_push@(creatures@, c@)
end sub

' --- um passo ----------------------------------------------------

sub play(dt)
  message = max(0, message - dt)
  rest = max(0, rest - dt)
  if mode$ <> "play" then
    if rest = 0 and (key_hit?("space") or key_hit?("enter") or pad_hit?(1, "south")) then begin_game()
  elseif alive? then
    fly(dt)
  elseif rest = 0 then
    begin_life()
  end if
  move_creatures(dt)
  move_bullets(dt)
  if mode$ = "play" and alive? then touch()
  if mode$ = "play" and ubound(creatures@, 1) = 0 then
    tide += 1
    score += 500
    sound_play@(clear_sound@, 70, 0)
    begin_tide()
  end if
  best = max(best, score)
end sub

sub fly(dt) local x, y
  x = pad_axis(1, "leftx")
  y = pad_axis(1, "lefty")
  if key_down?("left") or key_down?("a") then x = -1
  if key_down?("right") or key_down?("d") then x = 1
  if key_down?("up") or key_down?("w") then y = -1
  if key_down?("down") or key_down?("s") then y = 1
  sprite_angle@(ship@, x * 10)
  x = max(24, min(WIDE - 24, sprite_x(ship@) + x * SHIP_SPEED * dt))
  y = max(HIGH / 2, min(HIGH - 40, sprite_y(ship@) + y * SHIP_SPEED * dt))
  sprite_move@(ship@, x, y)
  particles_flow@(particles_move@(flame@, x, y + 20), 110)

  safe = max(0, safe - dt)
  double_time = max(0, double_time - dt)

  ' Vazio, o campo so volta a ligar com um pouco de energia.
  if key_down?("shift") or pad_down?(1, "east") then
    if not field? then field? = energy > 15
  else
    field? = false
  end if
  if field? then
    energy = max(0, energy - 45 * dt)
    if energy = 0 then field? = false
  else
    energy = min(100, energy + 12 * dt)
  end if

  reload -= dt
  if (key_down?("space") or pad_down?(1, "south")) and reload <= 0 then
    reload = 0.22
    sound_play@(shot_sound@, 35, side_of(x))
    if double_time > 0 then
      launch(shots@, copy@(shot_model@, x - 9, y - 22), 0, -460)
      launch(shots@, copy@(shot_model@, x + 9, y - 22), 0, -460)
    else
      launch(shots@, copy@(shot_model@, x, y - 26), 0, -460)
    end if
  end if
end sub

sub launch(list@, pic@, vx, vy) local b@
  b@ = bullet@(pic@, vx, vy)
  arr_push@(list@, b@)
end sub

sub move_creatures(dt) local c@, t, x, y, oldx, oldy
  for each c@ in creatures@
    c@.age += dt
    if c@.age > 0 then
      t = c@.age * c@.speed
      oldx = sprite_x(c@.pic@)
      oldy = sprite_y(c@.pic@)
      if c@.kind = 1 then
        x = c@.base + sin(t * 1.7) * 85 * c@.side
        y = -20 + t * 75
      elseif c@.kind = 2 then
        ' A roda desce, fica um tempo e depois vai embora.
        x = WIDE / 2 + sin(t * 0.7) * 110 * c@.side + cos(degtorad(c@.phase + t * 80)) * 68
        y = min(170, -90 + t * 70) + max(0, t - 11) * 110 + sin(degtorad(c@.phase + t * 80)) * 68
      else
        x = WIDE / 2 - c@.side * (WIDE / 2 + 20 - t * 150)
        y = 70 + c@.base * 0.3 + sin(t * 0.95) * 230
      end if
      sprite_move@(c@.pic@, x, y)
      if c@.kind = 3 and sprite_visible?(c@.pic@) then sprite_angle@(c@.pic@, radtodeg(atan2(y - oldy, x - oldx)))
      sprite_visible@(c@.pic@, true)
      spit(c@, x, y, dt)
      if y > HIGH + 30 or (c@.kind = 3 and t * 150 > WIDE + 40) then forget(creatures@, c@)
    end if
  next
end sub

sub spit(c@, x, y, dt) local angle, speed, pic@
  c@.wait -= dt
  if c@.wait > 0 or mode$ <> "play" or not alive? then return
  c@.wait = max(2, 6 - tide * 0.3) + rnd() * 3
  if y < 10 or y > HIGH / 2 or x < 10 or x > WIDE - 10 then return
  angle = atan2(sprite_y(ship@) - y, sprite_x(ship@) - x)
  speed = 150 + min(tide, 10) * 10
  pic@ = sprite_play@(copy@(spit_model@, x, y), c@.kind, c@.kind, 1, true)
  sprite_frame@(pic@, val(word$("2 1 3", c@.kind, " ")))
  launch(spits@, sprite_angle@(pic@, radtodeg(angle)), speed * cos(angle), speed * sin(angle))
  sound_play@(spit_sound@, 25, side_of(x))
end sub

sub move_bullets(dt) local b@, c@, s@
  for each b@ in shots@
    sprite_moveby@(b@.pic@, b@.vx * dt, b@.vy * dt)
    if sprite_y(b@.pic@) < -12 then
      forget(shots@, b@)
    else
      for each c@ in creatures@
        if sprite_hits?(b@.pic@, c@.pic@) then
          destroy(c@)
          forget(shots@, b@)
          break
        end if
      next
    end if
  next
  for each b@ in spits@
    sprite_moveby@(b@.pic@, b@.vx * dt, b@.vy * dt)
    if outside?(b@.pic@) then forget(spits@, b@)
  next
  for each b@ in capsules@
    sprite_moveby@(b@.pic@, 0, b@.vy * dt)
    if outside?(b@.pic@) then forget(capsules@, b@)
  next
  for each s@ in bursts@
    if not sprite_playing?(s@) then
      arr_removeitem@(bursts@, s@)
      sprite_free@(s@)
    end if
  next
end sub

function outside?(s@)
  return sprite_x(s@) < -20 or sprite_x(s@) > WIDE + 20 or sprite_y(s@) < -20 or sprite_y(s@) > HIGH + 20
end function

sub destroy(c@) local x, y
  x = sprite_x(c@.pic@)
  y = sprite_y(c@.pic@)
  score += val(word$("50 80 100", c@.kind, " "))
  arr_push@(bursts@, sprite_scale@(sprite_play@(copy@(splats@[c@.kind], x, y), 1, 8, 18, false), 2))
  particles_burst@(particles_move@(sparks@, x, y), 7)
  sound_play@(pop_sound@, 45, side_of(x))
  kills += 1
  if kills mod KILLS_FOR_CAPSULE = 0 then launch(capsules@, copy@(capsule_model@, x, y), 0, 110)
  forget(creatures@, c@)
end sub

' --- quem toca em quem -------------------------------------------

sub touch() local b@, c@, hurt?
  for each b@ in capsules@
    if sprite_hits?(ship@, b@.pic@) then
      energy = 100
      double_time = 10
      score += 200
      sound_play@(capsule_sound@, 70, 0)
      forget(capsules@, b@)
    end if
  next
  for each b@ in spits@
    if reached?(b@.pic@) then
      forget(spits@, b@)
      if not field? then hurt? = true
    end if
  next
  for each c@ in creatures@
    if sprite_visible?(c@.pic@) and reached?(c@.pic@) then
      if field? or safe = 0 then destroy(c@)
      if not field? then hurt? = true
    end if
  next
  if hurt? and safe = 0 then lose_life()
end sub

' Com o campo ligado, o que conta e o raio dele e nao o da nave.
function reached?(s@) local dx, dy
  if not field? then return sprite_hits?(ship@, s@)
  dx = sprite_x(s@) - sprite_x(ship@)
  dy = sprite_y(s@) - sprite_y(ship@)
  return sqr(dx * dx + dy * dy) < FIELD_RADIUS + 10
end function

sub lose_life()
  alive? = false
  lives -= 1
  double_time = 0
  sound_play@(lost_sound@, 80, 0)
  particles_burst@(particles_move@(sparks@, sprite_x(ship@), sprite_y(ship@)), 90)
  particles_flow@(flame@, 0)
  sprite_visible@(ship@, false)
  rest = 1.4
  if lives = 0 then mode$ = "over"
end sub

' --- listas ------------------------------------------------------

sub forget(list@, t@)
  arr_removeitem@(list@, t@)
  sprite_free@(t@.pic@)
  record_free(t@)
end sub

sub forget_all(list@) local t@
  for each t@ in list@
    forget(list@, t@)
  next
end sub

' De que lado se ouve um som.
function side_of(x)
  return max(-60, min(60, (x / WIDE * 2 - 1) * 60))
end function

' --- o que se escreve por cima -----------------------------------

sub show() local x, y
  if mode$ = "title" then
    big_middle()
    middle(290, "SETAS OU WASD MOVEM A NAVE", WHITE)
    middle(310, "ESPACO ATIRA", WHITE)
    middle(330, "SHIFT LIGA O CAMPO DE FORCA", WHITE)
    middle(350, "P PAUSA   ESC SAI", WHITE)
    middle(400, "ESPACO PARA COMECAR", GOLD)
    return
  end if
  x = sprite_x(ship@)
  y = sprite_y(ship@)
  if alive? then
    if int(safe * 10) mod 2 = 1 then sprite_opacity@(ship@, 90) else sprite_opacity@(ship@, 255)
    if field? then
      draw_opacity@(g@, 50)
      draw_fillcircle@(g@, x, y, FIELD_RADIUS, TEAL)
      draw_opacity@(g@, 255)
      draw_circle@(g@, x, y, FIELD_RADIUS + rnd(3), TEAL)
      draw_circle@(g@, x, y, FIELD_RADIUS - 2, WHITE)
    end if
  end if
  draw_text@(g@, 12, 12, "PONTOS " + str$(score), WHITE)
  draw_text@(g@, 12, 28, "NAVES " + str$(lives), WHITE)
  draw_text@(g@, WIDE - 116, 12, "CORRENTE " + str$(tide), WHITE)
  draw_text@(g@, 12, HIGH - 18, "CAMPO", TEAL)
  draw_rect@(g@, 60, HIGH - 19, 104, 10, GREY)
  draw_fillrect@(g@, 62, HIGH - 17, energy, 6, TEAL)
  if double_time > 0 then draw_text@(g@, WIDE - 100, HIGH - 18, "TIRO DUPLO", GOLD)
  if mode$ = "over" then
    middle(280, "A MARE VENCEU", CORAL)
    middle(304, "PONTOS " + str$(score) + "   RECORDE " + str$(best), WHITE)
    middle(334, "ESPACO PARA JOGAR DE NOVO", GOLD)
  elseif paused? then
    middle(300, "PAUSA - P CONTINUA", WHITE)
  elseif message > 0 then
    middle(300, "CORRENTE " + str$(tide), GOLD)
  end if
end sub

sub big_middle()
  middle(200, "M A R E   E S T E L A R", TEAL)
  draw_line@(g@, 130, 220, 350, 220, CORAL)
  middle(232, "CARDUMES DO ESPACO PROFUNDO", WHITE)
end sub

sub middle(y, text$, tint)
  draw_text@(g@, WIDE / 2 - len(text$) * 4, y, text$, tint)
end sub
