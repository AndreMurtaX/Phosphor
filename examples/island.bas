rem ===============================================================
rem  ISLAND -- an adventure: the lighthouse is dark, and somebody has
rem  to find what it needs before night
rem
rem    phosphor examples/island.bas
rem
rem  The arrows, or W A S D, walk; SPACE talks and turns the page; TAB
rem  shows the island. On a pad: the stick, the lower button, and the
rem  upper one for the island. ESC leaves.
rem
rem  What it shows: a map of 96 by 72 tiles and a cave, each in two
rem  parts, the ground and what stands on it; people who want one thing
rem  and give another; pages of text that write themselves; and darkness
rem  with a hole of light in it, which is one picture.
rem
rem  Who is there and what they say is island/talk.txt, a text to be
rem  changed; the maps are CSV files, whose numbers from 84 on are not
rem  tiles but people and things. docs/libraries/game.md describes every
rem  function.
rem ===============================================================

const WIDE = 320
const HIGH = 240
const TILE = 16
const WHITE = 16777215
const INK = 3154960
const GOLD = 3985151
const RED = 6048767
const PACE = 85                              : rem pixels a second

rem The tiles a program has to know.
const SEA = 17                               : rem from here to 32, with a shore on some sides
const CAVE_IN = 79                           : rem 79 and 80
const CAVE_OUT = 81
const FIRST_MARK = 84
const LAMPX = 1256                          : rem where the light of the lighthouse is
const LAMPY = 145
const MARKS$ = "net shell hen lens keeper fisher shepherd smith child sign1 sign2 sign3 bat hero"
const THINGS$ = "net shell hen lens oil wick hammer lantern"
const PEOPLE$ = "keeper fisher shepherd smith child"
const SIGNS$ = "sign1 sign2 sign3"

rem Somebody, or something that lies there to be taken. key$ says where it
rem is in the map, so that what was taken once is not there again.
type being
  pic@, name$, key$, homex, homey, vx, vy, wait
end type

g@ = game_open@("Island", WIDE, HIGH)
if not ishandle?(g@) then
  println game_errmsg$()
  end
end if
game_background@(g@, INK)
game_smooth@(g@, false)                      : rem square pixels, however large the window
hero@ = sprite_layer@(sprite_frames@(sprite@(g@, "island/hero.png"), 16, 20), 2)
sprite_hitbox@(hero@, 10, 12)
folk@ = hidden@("people", 16, 20)
sprite_hitbox@(folk@, 12, 14)
hen@ = hidden@("hen", 14, 14)
bat@ = hidden@("bat", 20, 14)
sprite_hitcircle@(bat@, 5)
item@ = hidden@("items", 16, 16)
rem As large as this, it covers the window wherever the hero is in it.
dark@ = sprite_layer@(sprite_scale@(hidden@("dark", 320, 240), 2.6), 5)
rem Its first corner is a plain dark square: large and thin, it is evening.
rem With no share of the camera's way it stays in the window.
evening@ = sprite_layer@(sprite_scale@(hidden@("dark", 8, 8), 44), 4)
sprite_move@(sprite_camera@(evening@, 0, 0), WIDE / 2, HIGH / 2)
rem Light is added to what it falls on.
beam@ = sprite_blend@(sprite_layer@(hidden@("beam", 480, 120), 6), "light")
talk$ = file_readalltext$(game_folder$() + "island/talk.txt")
if talk$ = "" then
  println "island/talk.txt: it is empty, or not there"
  game_close@(g@)
  end
end if
if game_error() <> 0 then
  println game_errmsg$()
  end
end if
rem After the check above: with no loudspeaker the game is still a game.
check_talk()
talk_sound@ = sound@(g@, "island/talk.wav")
take_sound@ = sound@(g@, "island/take.wav")
give_sound@ = sound@(g@, "island/give.wav")
ouch_sound@ = sound@(g@, "island/ouch.wav")
light_sound@ = sound@(g@, "island/light.wav")
music_volume@(g@, 25)
music_play@(g@, "island/tune.ogg", true, 3)  : rem grows for three seconds

beings@ = pdim@()
bag@ = dict@()                               : rem how many of each thing
taken@ = dict@()                             : rem what was taken from the maps
met@ = dict@()                               : rem 1 for who was met, 2 for who has what was wanted
pages@ = sdim@()                             : rem what is still to be said
icons@ = pdim@()                             : rem what is in the bag, as it is shown
for n = 1 to wordcount(THINGS$, " ")
  icon@ = sprite_frame@(sprite_copy@(item@), n)
  arr_push@(icons@, sprite_layer@(sprite_camera@(icon@, 0, 0), 7))
  dict_set@(bag@, word$(THINGS$, n, " "), 0)
next
randomize()                                  : rem or the hens would always walk alike
facing$ = "down"
enter("island")
say("Somebody waves at the lighthouse, in the north-east. SPACE talks, TAB shows the island.")

while game_step?(g@)
  if key_hit?("esc") then break
  read_keys()
  play(game_delta(g@))
  show(game_delta(g@))
end while
game_close@(g@)
end

function hidden@(name$, width, height)
  return sprite_visible@(sprite_frames@(sprite@(g@, "island/" + name$ + ".png"), width, height), false)
end function

rem --- a place: its two maps, and who is in it ---
sub enter(name$) local b@, column, row, n
  for each b@ in beings@
    sprite_free@(b@.pic@)
    record_free(b@)
  next
  arr_clear@(beings@)
  if ishandle?(ground@) then
    tilemap_free@(ground@)
    tilemap_free@(things@)
  end if
  place$ = name$
  rem The first map made is the one behind.
  ground@ = map@(name$ + "_ground.csv")
  things@ = map@(name$ + "_things.csv")
  for n = SEA to SEA + 15
    tilemap_solid@(ground@, n, true)
  next
  rem The open sea has a second picture, the tile before it.
  tilemap_animate@(ground@, SEA, SEA - 1, 2)
  for n = SEA + 16 to CAVE_IN - 1
    tilemap_solid@(things@, n, true)
  next
  tilemap_solid@(things@, CAVE_OUT + 1, true)          : rem a boat
  tilemap_solid@(things@, CAVE_OUT + 2, true)
  for row = 1 to rows
    for column = 1 to columns
      n = tilemap_get(things@, column, row)
      if n >= FIRST_MARK then
        tilemap_set@(things@, column, row, 0)
        put(word$(MARKS$, n - FIRST_MARK + 1, " "), column, row)
      end if
    next
  next
  sprite_visible@(dark@, name$ = "cave")
end sub

function map@(file$) local text$, m@
  text$ = file_readalltext$(game_folder$() + "island/" + file$)
  if text$ = "" then stop_with(file$, "it is empty, or not there")
  rows = wordcount(trim$(text$), chr$(10))
  columns = wordcount(word$(text$, 1, chr$(10)), ",")
  game_clearerror()                          : rem a sound that failed is no fault of the map
  m@ = tilemap@(g@, "island/tiles.png", TILE, TILE, columns, rows)
  tilemap_load@(m@, text$)
  if game_error() <> 0 then stop_with(file$, game_errmsg$())
  return m@
end function

sub stop_with(file$, why$)
  println "island/" + file$ + ": " + why$
  game_close@(g@)
  end
end sub

sub put(name$, column, row) local b@, x, y, key$, n
  x = (column - 0.5) * TILE
  y = (row - 0.5) * TILE
  key$ = place$ + " " + str$(column) + " " + str$(row)
  if name$ = "hero" then
    rem Who comes out of the cave is at its mouth, and not where the game began.
    if comex = 0 then sprite_move@(hero@, x, y) else sprite_move@(hero@, comex, comey)
    comex = 0
    startx = x
    starty = y
    return
  end if
  if dict_get(taken@, key$) > 0 then return
  b@ = being@()
  b@.name$ = name$
  b@.key$ = key$
  b@.homex = x
  b@.homey = y
  n = position(name$, PEOPLE$)
  if n > 0 then
    b@.pic@ = sprite_play@(copy@(folk@, x, y - 2), n * 2 - 1, n * 2, 1.5, true)
  elseif name$ = "hen" then
    b@.pic@ = sprite_play@(copy@(hen@, x, y), 1, 2, 3, true)
  elseif name$ = "bat" then
    b@.pic@ = sprite_layer@(sprite_play@(copy@(bat@, x, y), 1, 2, 9, true), 3)
    if (column + row) mod 2 = 0 then b@.vx = 60 else b@.vy = 60
  else
    rem A sign is a tile of the map again, and here only what it says.
    if left$(name$, 4) = "sign" then tilemap_set@(things@, column, row, 38)
    b@.pic@ = copy@(item@, x, y)
    if left$(name$, 4) = "sign" then sprite_opacity@(b@.pic@, 0) else sprite_frame@(b@.pic@, position(name$, THINGS$))
  end if
  arr_push@(beings@, b@)
end sub

function copy@(model@, x, y)
  return sprite_visible@(sprite_move@(sprite_copy@(model@), x, y), true)
end function

rem Which word of a list it is; 0, none.
function position(name$, list$) local i
  for i = 1 to wordcount(list$, " ")
    if word$(list$, i, " ") = name$ then return i
  next
  return 0
end function

rem --- what the player asks for ---
sub read_keys() local x, y
  x = pad_axis(1, "leftx")
  y = pad_axis(1, "lefty")
  gox = 0
  goy = 0
  if key_down?("left") or key_down?("a") or pad_down?(1, "left") or x < -0.4 then gox = -1
  if key_down?("right") or key_down?("d") or pad_down?(1, "right") or x > 0.4 then gox = 1
  if key_down?("up") or key_down?("w") or pad_down?(1, "up") or y < -0.4 then goy = -1
  if key_down?("down") or key_down?("s") or pad_down?(1, "down") or y > 0.4 then goy = 1
  act? = key_hit?("space") or key_hit?("enter") or pad_hit?(1, "south")
  rem Not over a page: it would be turned without being seen.
  if said$ = "" and scene <= 0 then
    if key_hit?("tab") or pad_hit?(1, "north") then chart? = not chart?
  end if
end sub

rem --- one step ---
sub play(dt) local b@, n
  clock += dt
  rem Whoever reads or looks at the map does not walk.
  if said$ <> "" then
    turn_page(dt)
    still()
    return
  end if
  if chart? or scene > 0 then
    scene -= dt
    still()
    return
  end if
  walk(dt)
  move_beings(dt)

  near@ = nearest@()
  if act? and ishandle?(near@) then
    talk_to(near@)
    return
  end if
  n = tilemap_get(things@, column_of(sprite_x(hero@)), column_of(sprite_y(hero@)))
  if n = CAVE_IN or n = CAVE_IN + 1 then
    if dict_get(bag@, "lantern") > 0 then
      backx = sprite_x(hero@)
      backy = sprite_y(hero@) + 14
      enter("cave")
    else
      sprite_moveby@(hero@, 0, 6)
      say("It is black in there. Nobody goes in without a light.")
    end if
  elseif n = CAVE_OUT then
    comex = backx
    comey = backy
    enter("island")
  end if
end sub

function column_of(x)
  return int(x / TILE) + 1
end function

sub walk(dt) local speed, first
  if gox = 0 and goy = 0 then
    still()
    return
  end if
  speed = PACE * dt
  if gox <> 0 and goy <> 0 then speed = speed * 0.71
  go(gox * speed, 0)
  go(0, goy * speed)
  if goy > 0 then facing$ = "down"
  if goy < 0 then facing$ = "up"
  if gox <> 0 then facing$ = "side"
  if gox <> 0 then sprite_flip@(hero@, gox < 0, false)
  first = look()
  sprite_play@(hero@, first, first + 1, 7, true)
end sub

sub still()
  sprite_frame@(hero@, look())
end sub

function look()
  return position(facing$, "down up side") * 2 - 1
end function

rem As far as it can, one direction at a time: along a wall one slides.
sub go(dx, dy)
  sprite_moveby@(hero@, dx, dy)
  if stopped?() then sprite_moveby@(hero@, -dx, -dy)
end sub

function stopped?() local b@
  if sprite_hitsmap?(hero@, ground@) or sprite_hitsmap?(hero@, things@) then return true
  for each b@ in beings@
    if position(b@.name$, PEOPLE$) > 0 then
      if sprite_hits?(hero@, b@.pic@) then return true
    end if
  next
  return false
end function

sub move_beings(dt) local b@, gone$
  gone$ = ""
  for each b@ in beings@
    if b@.name$ = "bat" then
      sprite_moveby@(b@.pic@, b@.vx * dt, b@.vy * dt)
      if sprite_hitsmap?(b@.pic@, things@) then
        sprite_moveby@(b@.pic@, -b@.vx * dt, -b@.vy * dt)
        b@.vx = -b@.vx
        b@.vy = -b@.vy
      end if
      if sprite_hits?(hero@, b@.pic@) then
        sound_play@(ouch_sound@)
        sprite_move@(hero@, startx, starty)
        say("A bat! You run, and are at the door again before you know it.")
        return
      end if
    elseif b@.name$ = "hen" then
      wander(b@, dt)
      if sprite_hits?(hero@, b@.pic@) then gone$ = take$(b@)
    elseif position(b@.name$, THINGS$) > 0 then
      if sprite_hits?(hero@, b@.pic@) then gone$ = take$(b@)
    end if
  next
  if gone$ <> "" then say(gone$)
end sub

rem A hen takes a few steps, thinks, and never goes far.
sub wander(b@, dt)
  b@.wait -= dt
  if b@.wait <= 0 then
    b@.wait = 0.5 + rnd() * 1.5
    b@.vx = 0
    if rnd(2) = 0 then b@.vx = sgn(b@.homex - sprite_x(b@.pic@) + rnd(30) - 15) * 20
  end if
  sprite_moveby@(b@.pic@, b@.vx * dt, 0)
  if sprite_hitsmap?(b@.pic@, things@) or sprite_hitsmap?(b@.pic@, ground@) then sprite_moveby@(b@.pic@, -b@.vx * dt, 0)
  if b@.vx <> 0 then sprite_flip@(b@.pic@, b@.vx < 0, false)
end sub

function take$(b@) local name$, answer$
  name$ = b@.name$
  dict_set@(bag@, name$, dict_get(bag@, name$) + 1)
  dict_set@(taken@, b@.key$, 1)
  sound_play@(take_sound@)
  answer$ = "You found a " + name$ + "!"
  if name$ = "hen" then answer$ = "A hen! It sits under your arm as if it had always been there."
  arr_removeitem@(beings@, b@)
  sprite_free@(b@.pic@)
  record_free(b@)
  return answer$
end function

rem --- talking ---
function nearest@() local b@, far, best, who@
  best = 26
  who@ = pointer@(0)
  for each b@ in beings@
    if position(b@.name$, PEOPLE$) > 0 or left$(b@.name$, 4) = "sign" then
      far = sqr((sprite_x(b@.pic@) - sprite_x(hero@)) ^ 2 + (sprite_y(b@.pic@) - sprite_y(hero@)) ^ 2)
      if far < best then
        best = far
        who@ = b@
      end if
    end if
  next
  return who@
end function

sub talk_to(b@) local name$, stage, wants$
  name$ = b@.name$
  stage = dict_get(met@, name$)
  wants$ = replacestr$(lines$(name$, "wants"), chr$(10), " ")
  if stage = 2 then
    tell(name$, "after:")
  elseif wants$ <> "" and has_all?(wants$) then
    rem Who comes with everything at once hears first what it was for.
    if stage = 0 then tell(name$, "hello:")
    tell(name$, "thanks:")
    dict_set@(met@, name$, 2)
    hand_over(wants$)
    gift$ = replacestr$(lines$(name$, "gives"), chr$(10), " ")
    if name$ = "keeper" then ending? = true
  elseif stage = 0 or wants$ = "" then
    tell(name$, "hello:")
    dict_set@(met@, name$, 1)
  else
    tell(name$, "wait:")
  end if
  next_page()
end sub

rem A slip in the text would only be seen at the end, as a story that has
rem none. So every line is looked at before the beginning.
sub check_talk() local i, k, line$, first$, n, who$
  for i = 1 to wordcount(talk$, chr$(10))
    line$ = trim$(word$(talk$, i, chr$(10)))
    first$ = word$(line$, 1, " ")
    n = wordcount(line$, " ")
    if first$ = "person" then
      who$ = mid$(line$, 8, 40)
      if position(who$, PEOPLE$ + " " + SIGNS$) = 0 then stop_with("talk.txt, line " + str$(i), "who is " + who$ + "? There are: " + PEOPLE$ + " " + SIGNS$)
    elseif line$ = "" or left$(line$, 1) = "#" then
      rem Nothing to look at.
    elseif who$ = "" then
      stop_with("talk.txt, line " + str$(i), "whose is this? A line with person and a name comes first: " + line$)
    elseif first$ = "wants" then
      if n < 3 or n mod 2 = 0 then stop_with("talk.txt, line " + str$(i), "a thing and how many, with one space between them: " + line$)
      for k = 2 to n step 2
        check_thing(i, word$(line$, k, " "))
        if val(word$(line$, k + 1, " ")) < 1 then stop_with("talk.txt, line " + str$(i), "how many? " + line$)
      next
    elseif first$ = "gives" then
      for k = 2 to n
        check_thing(i, word$(line$, k, " "))
      next
    elseif position(first$, "hello: wait: thanks: after:") = 0 then
      stop_with("talk.txt, line " + str$(i), "it begins with no word that is known: " + line$)
    end if
  next
end sub

sub check_thing(i, name$)
  if position(name$, THINGS$) = 0 then stop_with("talk.txt, line " + str$(i), "what is " + name$ + "? There are: " + THINGS$)
end sub

rem The lines of somebody that begin with a word, without it.
function lines$(name$, word$) local i, line$, theirs?, answer$
  answer$ = ""
  theirs? = false
  for i = 1 to wordcount(talk$, chr$(10))
    line$ = trim$(word$(talk$, i, chr$(10)))
    if left$(line$, 7) = "person " then theirs? = mid$(line$, 8, 40) = name$
    if theirs? and left$(line$, len(word$) + 1) = word$ + " " then
      if answer$ <> "" then answer$ = answer$ + chr$(10)
      answer$ = answer$ + mid$(line$, len(word$) + 2, 1000)
    end if
  next
  return answer$
end function

sub tell(name$, word$) local text$, i
  text$ = lines$(name$, word$)
  for i = 1 to wordcount(text$, chr$(10))
    add_pages(word$(text$, i, chr$(10)))
  next
end sub

function has_all?(wants$) local i
  for i = 1 to wordcount(wants$, " ") step 2
    if dict_get(bag@, word$(wants$, i, " ")) < val(word$(wants$, i + 1, " ")) then return false
  next
  return true
end function

sub hand_over(wants$) local i, name$
  for i = 1 to wordcount(wants$, " ") step 2
    name$ = word$(wants$, i, " ")
    dict_set@(bag@, name$, dict_get(bag@, name$) - val(word$(wants$, i + 1, " ")))
  next
  helped += 1
end sub

sub say(text$)
  add_pages(text$)
  next_page()
end sub

rem In lines, and four of them to a page: what is longer goes on in the next.
sub add_pages(text$) local i, page$
  text$ = wrapped$(text$, 35)
  page$ = ""
  for i = 1 to wordcount(text$, chr$(10))
    if page$ <> "" then page$ = page$ + chr$(10)
    page$ = page$ + word$(text$, i, chr$(10))
    if i mod 4 = 0 then
      arr_push@(pages@, page$)
      page$ = ""
    end if
  next
  if page$ <> "" then arr_push@(pages@, page$)
end sub

sub next_page() local i, name$
  said$ = ""
  shown = 0
  if ubound(pages@, 1) > 0 then
    said$ = pages@[1]
    arr_remove@(pages@, 1)
    return
  end if
  rem After the last page comes what was promised in it.
  if gift$ <> "" then
    for i = 1 to wordcount(gift$, " ")
      name$ = word$(gift$, i, " ")
      dict_set@(bag@, name$, dict_get(bag@, name$) + 1)
    next
    sound_play@(give_sound@)
    gift$ = ""
  end if
  if ending? then
    ending? = false
    lit? = true
    scene = 9                                : rem seconds in which we look at the light
    sound_play@(light_sound@)
  end if
end sub

rem The letters come one after another; SPACE brings them all, and then
rem turns the page.
sub turn_page(dt) local before
  before = int(shown)
  shown = min(len(said$), shown + 45 * dt)
  if int(shown / 3) <> int(before / 3) then sound_play@(talk_sound@, 25, 0)
  if act? then
    if shown < len(said$) then shown = len(said$) else next_page()
  end if
end sub

rem --- the camera, and what is over the game ---
sub show(dt) local x, y, i, n, name$, dusk
  x = sprite_x(hero@)
  y = sprite_y(hero@)
  if scene > 0 then
    rem From the hero up to the light, and back at the end.
    n = min(1, min(9 - scene, scene) / 1.5)
    x += (LAMPX - x) * n
    y += (LAMPY - y) * n
  end if
  camx = int(max(0, min(columns * TILE - WIDE, x - WIDE / 2)))
  camy = int(max(0, min(rows * TILE - HIGH, y - HIGH / 2)))
  game_camera@(g@, camx, camy)

  sprite_move@(dark@, sprite_x(hero@), sprite_y(hero@))
  rem It gets darker with everything that is done.
  dusk = helped * 24
  sprite_visible@(evening@, place$ = "island" and dusk > 0)
  sprite_opacity@(evening@, min(130, dusk))
  sprite_visible@(beam@, lit? and place$ = "island")
  sprite_turn@(sprite_move@(beam@, LAMPX, LAMPY), 40 * dt)

  n = 0
  for i = 1 to ubound(icons@, 1)
    name$ = word$(THINGS$, i, " ")
    sprite_visible@(icons@[i], dict_get(bag@, name$) > 0 and not chart?)
    if dict_get(bag@, name$) > 0 then
      sprite_move@(icons@[i], 14 + n * 22, 14)
      if dict_get(bag@, name$) > 1 and not chart? then draw_text@(g@, 18 + n * 22, 16, str$(dict_get(bag@, name$)), WHITE)
      n += 1
    end if
  next

  if chart? then
    draw_chart()
  elseif said$ <> "" then
    draw_page()
  elseif ishandle?(near@) and scene <= 0 then
    x = int(sprite_x(near@.pic@) - camx)
    y = int(sprite_y(near@.pic@) - camy) - 26
    draw_fillrect@(g@, x - 22, y - 2, 44, 12, INK)
    draw_text@(g@, x - 20, y, "SPACE", WHITE)
  end if
  if scene > 0 then
    draw_fillrect@(g@, 60, HIGH - 24, 200, 16, INK)
    draw_text@(g@, 84, HIGH - 20, "THE LIGHT IS BACK!", GOLD)
  end if
end sub

sub draw_page()
  draw_opacity@(g@, 220)                     : rem one sees a little through it
  draw_fillrect@(g@, 8, HIGH - 68, WIDE - 16, 60, INK)
  draw_opacity@(g@, 255)
  draw_rect@(g@, 10, HIGH - 66, WIDE - 20, 56, WHITE)
  draw_text@(g@, 20, HIGH - 58, left$(said$, int(shown)), WHITE)
  if shown >= len(said$) and int(clock * 3) mod 2 = 0 then draw_fillrect@(g@, WIDE - 24, HIGH - 20, 6, 6, GOLD)
end sub

rem The same text with line breaks for some of its spaces, so that no line
rem is longer than that. A word that is longer is cut.
function wrapped$(text$, width) local i, one$, line$, answer$
  answer$ = ""
  line$ = ""
  for i = 1 to wordcount(text$, " ")
    one$ = word$(text$, i, " ")
    while len(one$) > width
      if line$ <> "" then answer$ = answer$ + line$ + chr$(10)
      answer$ = answer$ + left$(one$, width) + chr$(10)
      one$ = mid$(one$, width + 1, 1000)
      line$ = ""
    end while
    if line$ = "" then
      line$ = one$
    elseif len(line$) + 1 + len(one$) > width then
      answer$ = answer$ + line$ + chr$(10)
      line$ = one$
    else
      line$ = line$ + " " + one$
    end if
  next
  return answer$ + line$
end function

rem The whole place, two pixels for a tile.
sub draw_chart() local column, row, n, tint, left, top, b@
  left = int((WIDE - columns * 2) / 2)
  top = int((HIGH - rows * 2) / 2)
  draw_fillrect@(g@, left - 6, top - 18, columns * 2 + 12, rows * 2 + 24, INK)
  draw_text@(g@, left, top - 12, "THE " + ucase$(place$), WHITE)
  for row = 1 to rows
    for column = 1 to columns
      n = tilemap_get(ground@, column, row)
      tint = 5025375                         : rem grass
      if n >= SEA then tint = 13141564
      if n = 4 or n = 7 then tint = 7911640
      if n = 5 or n = 6 then tint = 10147820
      if n = 8 or n = 9 then tint = 6836314
      n = tilemap_get(things@, column, row)
      if n = 33 or n = 34 or n = 35 then tint = 3836474
      if n = 39 or n = 40 then tint = 4731706
      if n >= 41 and n <= 58 then tint = 3953880
      if n >= 59 and n <= 76 then tint = WHITE
      if n >= 77 and n <= 80 then tint = 2100248
      draw_fillrect@(g@, left + column * 2 - 2, top + row * 2 - 2, 2, 2, tint)
    next
  next
  for each b@ in beings@
    if position(b@.name$, PEOPLE$) > 0 then draw_fillrect@(g@, left + int(b@.homex / 8) - 1, top + int(b@.homey / 8) - 1, 3, 3, GOLD)
  next
  if int(clock * 4) mod 2 = 0 then draw_fillrect@(g@, left + int(sprite_x(hero@) / 8) - 2, top + int(sprite_y(hero@) / 8) - 2, 5, 5, RED)
end sub
