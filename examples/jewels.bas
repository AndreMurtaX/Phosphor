rem ===============================================================
rem  JEWELS -- a puzzle: swap two neighbours to line up three alike
rem
rem    phosphor examples/jewels.bas
rem
rem  With the mouse, click a jewel and then the one beside it, or drag
rem  the first onto the second. With the keys or a pad, the arrows move
rem  the frame, SPACE takes a jewel, and an arrow then swaps it. Every
rem  jewel that goes gives time back. ESC leaves.
rem
rem  What it shows: pictures from SVG files, things that move by
rem  themselves to where they belong, and sparks, which are small
rem  sprites that fade. The pictures and sounds are in the folder
rem  jewels, beside this program; docs/libraries/game.md describes
rem  every function.
rem ===============================================================

const SIZE = 8                               : rem jewels across, and down
const CELL = 52                              : rem from one to the next, in pixels
const LEFT_ = 207
const TOP_ = 31
const FALL = 1500                            : rem how fast a fall gathers speed
const ROUND_ = 60                            : rem seconds to begin with
const WHITE = 16777215
const LILAC = 16764108
const GOLD = 6610175

rem A jewel knows where it is and where it belongs; a spark, where it goes.
type jewel
  pic@, kind, x, y, tox, toy, speed, delay
end type
type spark
  pic@, vx, vy, life
end type
type message
  x, y, life, text$
end type

g@ = game_open@("Jewels", 640, 480)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
sprite_layer@(sprite_move@(sprite_svg@(g@, "jewels/night.svg", 640, 480), 320, 240), -1)
frame@ = sprite_layer@(sprite_svg@(g@, "jewels/frame.svg", CELL, CELL), 2)
spark_model@ = sprite_visible@(sprite_svg@(g@, "jewels/spark.svg", 22, 22), false)
models@ = pdim@()
colors@ = dim@()
for i = 1 to 6
  name$ = word$("ruby amber emerald sapphire amethyst pearl", i, " ")
  rem Drawn at twice the size and shown at half, they are sharp in a window
  rem twice as large as the game, which is how it opens on most screens.
  model@ = sprite_svg@(g@, "jewels/" + name$ + ".svg", 84, 84)
  arr_push@(models@, sprite_visible@(sprite_scale@(model@, 0.5), false))
  arr_push@(colors@, color(word$("$7864FF $46C8FF $96F05A $FFB45A $FF96DC $FFFFFF", i, " ")))
next
if game_error() <> 0 then
  println game_errmsg$()
  end
end if
rem After the check above: with no loudspeaker the game is still a game.
match@ = sound@(g@, "jewels/match.wav")
chain@ = sound@(g@, "jewels/chain.wav")
swap@ = sound@(g@, "jewels/swap.wav")
no@ = sound@(g@, "jewels/no.wav")
over@ = sound@(g@, "jewels/over.wav")

board@ = pdim@(SIZE * SIZE)                  : rem row by row
gone@ = dim@(SIZE * SIZE)                    : rem 1 where a jewel is to go
sparks@ = pdim@()
messages@ = pdim@()
best = 0
at = 28                                      : rem the place of the frame
randomize()                                  : rem or every game would be the same one
begin_game()

while game_step?(g@)
  if key_hit?("esc") then break
  play(game_delta(g@))
end while
game_close@(g@)
end

sub begin_game() local i
  score = 0
  left = ROUND_
  chains = 0
  taken = 0                                  : rem the place of a jewel in the hand
  first = 0                                  : rem the two that were just swapped
  second = 0
  playing? = true
  for i = 1 to SIZE * SIZE
    drop(i)
  next
  deal()
end sub

rem A board to begin with has nothing lined up, and at least one move.
sub deal() local i, again?
  again? = true
  while again?
    for i = 1 to SIZE * SIZE
      put(i, rnd(6) + 1, -row_of(i) * 14 - 40)
    next
    again? = find_lines() > 0
    if not again? then again? = not any_move?()
  end while
end sub

rem A new jewel of that kind for a place, that comes from above it.
sub put(i, kind, from) local j@
  drop(i)
  j@ = jewel@()
  j@.kind = kind
  j@.pic@ = sprite_visible@(sprite_copy@(models@[kind]), true)
  j@.x = place_x(i)
  j@.y = from
  board@[i] = j@
  send(j@, i, 0)
end sub

sub drop(i) local j@
  j@ = board@[i]
  if ishandle?(j@) then
    sprite_free@(j@.pic@)
    record_free(j@)
  end if
  board@[i] = pointer@(0)
end sub

rem With a speed it glides there; with none it falls.
sub send(j@, i, speed)
  j@.tox = place_x(i)
  j@.toy = place_y(i)
  j@.speed = speed
end sub

function row_of(i)
  return int((i - 1) / SIZE) + 1
end function
function column_of(i)
  return (i - 1) mod SIZE + 1
end function
function place_x(i)
  return LEFT_ + (column_of(i) - 0.5) * CELL
end function
function place_y(i)
  return TOP_ + (row_of(i) - 0.5) * CELL
end function
function neighbours?(a, b)
  return abs(row_of(a) - row_of(b)) + abs(column_of(a) - column_of(b)) = 1
end function

rem One step. The rules wait until every jewel is where it belongs.
sub play(dt)
  if move_jewels?(dt) then
    settle()
  end if
  if playing? then
    left -= dt
    if left <= 0 then
      left = 0
      playing? = false
      taken = 0
      sound_play@(over@)
    end if
  elseif key_hit?("space") or pad_hit?(1, "south") or mouse_hit?(1) then
    begin_game()
  end if
  move_sparks(dt)
  show(dt)
end sub

function move_jewels?(dt) local j@, still?, way, far
  still? = true
  for each j@ in board@
    if j@.x <> j@.tox or j@.y <> j@.toy then
      still? = false
      if j@.x <> j@.tox or j@.speed > 0 and j@.y > j@.toy then
        way = max(j@.speed, 1) * dt
        j@.x = toward(j@.x, j@.tox, way)
        j@.y = toward(j@.y, j@.toy, way)
      else
        j@.speed += FALL * dt
        j@.y = min(j@.toy, j@.y + j@.speed * dt)
      end if
    end if
    sprite_move@(j@.pic@, j@.x, j@.y)
  next
  return still?
end function

function toward(from, target, way)
  if from < target then return min(target, from + way)
  return max(target, from - way)
end function

sub settle() local n
  n = find_lines()
  if n > 0 then
    chains += 1
    first = 0
    take_away(n)
    fill_board()
    return
  end if
  if first > 0 then
    rem The swap lined nothing up: they go back.
    swap_places(first, second)
    first = 0
    sound_play@(no@)
    return
  end if
  chains = 0
  if playing? then
    if any_move?() then
      choose()
    else
      say(LEFT_ + 208, 230, "NO MOVES LEFT: A NEW BOARD")
      deal()
    end if
  end if
end sub

rem Marks in gone@ every jewel of a line of three or more, and counts them.
function find_lines() local i, n
  for i = 1 to SIZE * SIZE
    gone@[i] = 0
  next
  for i = 1 to SIZE * SIZE
    if column_of(i) <= SIZE - 2 then mark(i, 1)
    if row_of(i) <= SIZE - 2 then mark(i, SIZE)
  next
  for i = 1 to SIZE * SIZE
    n += gone@[i]
  next
  return n
end function

sub mark(i, beside)
  if kind_at(i) = kind_at(i + beside) and kind_at(i) = kind_at(i + 2 * beside) then
    gone@[i] = 1
    gone@[i + beside] = 1
    gone@[i + 2 * beside] = 1
  end if
end sub

function kind_at(i) local j@
  j@ = board@[i]
  return j@.kind
end function

sub take_away(n) local i, x, y, points
  points = n * 10 * chains
  score += points
  best = max(best, score)
  if playing? then left = min(ROUND_, left + n * 0.4)
  for i = 1 to SIZE * SIZE
    if gone@[i] = 1 then
      x += place_x(i) / n
      y += place_y(i) / n
      burst(place_x(i), place_y(i), colors@[kind_at(i)])
      drop(i)
    end if
  next
  say(x, y, "+" + str$(points))
  if chains > 1 then
    say(x, y + 14, "CHAIN " + str$(chains))
    sound_play@(chain@, 80, 0)
  else
    sound_play@(match@, 70, 0)
  end if
end sub

rem Those above an empty place come down, and new ones after them.
sub fill_board() local column, row, to_, i, j@
  for column = 1 to SIZE
    to_ = SIZE
    for row = SIZE to 1 step -1
      i = (row - 1) * SIZE + column
      j@ = board@[i]
      if ishandle?(j@) then
        if to_ <> row then
          board@[i] = pointer@(0)
          i = (to_ - 1) * SIZE + column
          board@[i] = j@
          send(j@, i, 0)
        end if
        to_ -= 1
      end if
    next
    for row = to_ to 1 step -1
      put((row - 1) * SIZE + column, rnd(6) + 1, TOP_ - (to_ - row + 0.5) * CELL)
    next
  next
end sub

rem Whether some swap would line three up: each is tried and taken back.
function any_move?() local i, found?
  for i = 1 to SIZE * SIZE
    if column_of(i) < SIZE then found? = found? or lines_up?(i, i + 1)
    if row_of(i) < SIZE then found? = found? or lines_up?(i, i + SIZE)
    if found? then return true
  next
  return false
end function

function lines_up?(a, b) local yes?
  if kind_at(a) = kind_at(b) then return false
  exchange(a, b)
  yes? = in_line?(a) or in_line?(b)
  exchange(a, b)
  return yes?
end function

function in_line?(i)
  return run_through(i, 1, column_of(i)) >= 3 or run_through(i, SIZE, row_of(i)) >= 3
end function

rem How many alike touch the place i, along a row or along a column.
function run_through(i, beside, where) local n, k
  n = 1
  k = 1
  while where - k >= 1
    if kind_at(i - k * beside) <> kind_at(i) then break
    n += 1
    k += 1
  end while
  k = 1
  while where + k <= SIZE
    if kind_at(i + k * beside) <> kind_at(i) then break
    n += 1
    k += 1
  end while
  return n
end function

sub exchange(a, b) local j@
  j@ = board@[a]
  board@[a] = board@[b]
  board@[b] = j@
end sub

sub swap_places(a, b)
  exchange(a, b)
  send(board@[a], a, 340)
  send(board@[b], b, 340)
end sub

rem The mouse, the keys and the pad: all say a place, and whether to take it.
sub choose() local i, take?, dx, dy
  i = mouse_place()
  if i > 0 and mouse_hit?(1) then
    at = i
    take? = true
  end if
  if taken > 0 and i > 0 and mouse_down?(1) then
    if neighbours?(i, taken) then
      try_swap(taken, i)
      return
    end if
  end if
  dx = pushed("right") - pushed("left")
  dy = pushed("down") - pushed("up")
  if dx <> 0 or dy <> 0 then
    if column_of(at) + dx < 1 or column_of(at) + dx > SIZE then dx = 0
    if row_of(at) + dy < 1 or row_of(at) + dy > SIZE then dy = 0
    at += dx + dy * SIZE
  end if
  if key_hit?("space") or pad_hit?(1, "south") then take? = true
  if taken > 0 and at <> taken then
    if neighbours?(at, taken) then
      try_swap(taken, at)
    elseif take? then
      taken = at
    end if
  elseif take? then
    if taken = at then taken = 0 else taken = at
  end if
end sub

function pushed(name$)
  if key_hit?(name$) or pad_hit?(1, name$) then return 1
  return 0
end function

function mouse_place() local column, row
  column = int((mouse_x() - LEFT_) / CELL) + 1
  row = int((mouse_y() - TOP_) / CELL) + 1
  if column < 1 or column > SIZE or row < 1 or row > SIZE then return 0
  return (row - 1) * SIZE + column
end function

sub try_swap(a, b)
  taken = 0
  first = a
  second = b
  swap_places(a, b)
  sound_play@(swap@, 60, 0)
end sub

sub burst(x, y, tint) local i, s@, way
  for i = 1 to 7
    s@ = spark@()
    s@.pic@ = sprite_visible@(sprite_copy@(spark_model@), true)
    sprite_layer@(sprite_tint@(sprite_move@(s@.pic@, x, y), tint), 3)
    way = rnd(628) / 100
    s@.vx = cos(way) * (60 + rnd(160))
    s@.vy = sin(way) * (60 + rnd(160)) - 60
    s@.life = 0.5 + rnd(40) / 100
    arr_push@(sparks@, s@)
  next
end sub

sub move_sparks(dt) local s@
  for each s@ in sparks@
    s@.life -= dt
    if s@.life <= 0 then
      arr_removeitem@(sparks@, s@)
      sprite_free@(s@.pic@)
      record_free(s@)
    else
      s@.vy += 420 * dt
      sprite_turn@(sprite_moveby@(s@.pic@, s@.vx * dt, s@.vy * dt), 300 * dt)
      sprite_opacity@(s@.pic@, min(255, s@.life * 500))
      sprite_scale@(s@.pic@, 0.4 + s@.life)
    end if
  next
end sub

sub say(x, y, text$) local m@
  m@ = message@()
  m@.x = x - len(text$) * 4
  m@.y = y
  m@.life = 1.1
  m@.text$ = text$
  arr_push@(messages@, m@)
end sub

sub show(dt) local m@
  sprite_move@(frame@, place_x(at), place_y(at))
  if taken > 0 then
    sprite_tint@(frame@, GOLD)
    sprite_scale@(frame@, 1.08)
  else
    sprite_tint@(frame@, LILAC)
    sprite_scale@(frame@, 1)
  end if
  sprite_visible@(frame@, playing?)

  draw_text@(g@, 24, 34, "J E W E L S", WHITE)
  draw_text@(g@, 24, 74, "SCORE", LILAC)
  draw_text@(g@, 24, 88, str$(score), WHITE)
  draw_text@(g@, 24, 114, "BEST", LILAC)
  draw_text@(g@, 24, 128, str$(best), WHITE)
  draw_text@(g@, 24, 154, "TIME " + str$(-int(-left)), LILAC)
  draw_rect@(g@, 24, 168, 154, 12, LILAC)
  if left > 0 then draw_fillrect@(g@, 26, 170, 150 * left / ROUND_, 8, GOLD)

  for each m@ in messages@
    m@.life -= dt
    m@.y -= 30 * dt
    draw_text@(g@, m@.x + 1, m@.y + 1, m@.text$, 0)
    draw_text@(g@, m@.x, m@.y, m@.text$, WHITE)
    if m@.life <= 0 then
      arr_removeitem@(messages@, m@)
      record_free(m@)
    end if
  next

  if not playing? then
    draw_fillrect@(g@, LEFT_ + 94, 206, 228, 66, 2098186)
    draw_rect@(g@, LEFT_ + 94, 206, 228, 66, LILAC)
    draw_text@(g@, LEFT_ + 164, 222, "TIME IS UP", WHITE)
    draw_text@(g@, LEFT_ + 124, 246, "SPACE TO PLAY AGAIN", LILAC)
  end if
end sub
