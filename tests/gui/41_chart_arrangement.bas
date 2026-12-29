rem ---------------------------------------------------------------
rem What a chart works out from all its series together: whose names
rem the axis shows, how wide a bar is, whether there are axes; and
rem that its words are drawn.
rem
rem Text differs between systems, so a word is never looked for: the
rem question is always whether a region has more ink, or the same
rem picture, as another chart that differs in one thing.
rem ---------------------------------------------------------------
f@ = form@("charts", 400, 300)
b@ = bitmap@(400, 300)
blue = 14712101      : rem $E07D25, the first series
orange = 3175156     : rem $3072F4, the second
green = 9746432      : rem $94B800, the third
white = 16777215

rem A number that two pictures share only when every pixel looked at is the same.
sub drawn(c@) local x, y, p
  chart_draw@(c@, b@)
  picture = 0
  for y = 0 to 299 step 2
    for x = 0 to 399 step 2
      p = bitmap_pixel(b@, x, y)
      picture = (picture * 31 + p) mod 1000003
    next
  next
endsub

rem How many pixels of a region are not white.
function ink(x1, y1, x2, y2) local x, y, n
  n = 0
  for y = y1 to y2
    for x = x1 to x2
      if bitmap_pixel(b@, x, y) <> white then n += 1
    next
  next
  return n
endfunction

rem The row of a colour in the picture that has most of it, as a width.
function widest(colour) local x, y, n, most
  most = 0
  for y = 0 to 299 step 5
    n = 0
    for x = 0 to 399
      if bitmap_pixel(b@, x, y) = colour then n += 1
    next
    if n > most then most = n
  next
  return most
endfunction

function area(colour) local x, y, n
  n = 0
  for y = 0 to 299 step 2
    for x = 0 to 399 step 2
      if bitmap_pixel(b@, x, y) = colour then n += 1
    next
  next
  return n
endfunction

function points@(c@, kind$, title$) local s@
  s@ = chart_series@(c@, kind$, title$)
  series_add@(series_add@(s@, 1, 10), 2, 20)
  return s@
endfunction

function named@(c@, kind$, title$) local s@
  s@ = chart_series@(c@, kind$, title$)
  series_addlabel@(series_addlabel@(s@, 1, 10, "apples"), 2, 20, "plums")
  return s@
endfunction

rem ---- the words ----
rem The same chart five times; the plot leaves the edge of the picture as each word
rem takes its place, and the word is there: ink where there was none.
c@ = chart@(f@)
points@(c@, "bar", "North")
drawn(c@)
bare = picture
bareleft = ink(0, 100, 14, 200)
assert_int(ink(0, 0, 399, 5), 0, "no title: nothing along the top")
chart_title@(c@, "MMMMMMMM")
drawn(c@)
assert_true(picture <> bare and ink(100, 0, 299, 24) > 100, "a title is drawn, above and in the middle")
chart_title@(c@, "")
drawn(c@)
assert_eq(picture, bare, "and an empty one takes it away")

chart_axistitles@(c@, "MMMMMMMM", "")
drawn(c@)
assert_true(picture <> bare, "a title for the bottom axis")
below = picture
chart_axistitles@(c@, "", "MMMMMMMM")
drawn(c@)
assert_true(ink(0, 100, 14, 200) > bareleft + 50, "one for the left axis, on the left")
assert_true(picture <> below, "which is not the other one")
chart_axistitles@(c@, "", "")

chart_legend@(c@, true)
drawn(c@)
assert_true(picture <> bare and ink(100, 280, 299, 299) > 30, "the legend is below")
withlegend = picture
chart_legend@(c@, false)
drawn(c@)
assert_eq(picture, bare, "and goes away")
d@ = chart_legend@(chart@(f@), true)
points@(d@, "bar", "South")
drawn(d@)
assert_true(picture <> withlegend, "it shows the name of the series")

rem ---- whose names the axis shows ----
c@ = chart@(f@)
a@ = named@(c@, "line", "a")
drawn(c@)
names = picture
c@ = chart@(f@)
a@ = points@(c@, "line", "a")
drawn(c@)
assert_true(picture <> names, "names take the place of numbers")
numbers = picture

c@ = chart@(f@)
a@ = named@(c@, "line", "a")
z@ = named@(c@, "line", "z")
series_clear@(a@)
control_free(z@)
series_add@(series_add@(a@, 1, 10), 2, 20)
drawn(c@)
assert_eq(picture, numbers, "a cleared series and one that is gone name nothing")

c@ = chart@(f@)
z@ = named@(c@, "line", "z")
a@ = named@(c@, "line", "a")
series_color@(a@, blue)
control_free(z@)
drawn(c@)
assert_eq(picture, names, "the next series with names gives them")

c@ = chart@(f@)
z@ = named@(c@, "line", "z")
a@ = named@(c@, "line", "a")
series_color@(a@, blue)
series_clear@(z@)
drawn(c@)
assert_eq(picture, names, "after a clear too")

rem ---- bars ----
c@ = chart@(f@)
a@ = chart_series@(c@, "bar", "each")
z@ = chart_series@(c@, "bar", "every other")
for i = 1 to 8
  series_add@(a@, i, 10)
  if i mod 2 = 1 then series_add@(z@, i, 10)
next
chart_draw@(c@, b@)
rem 8 bars against 4 of the same width: twice the pixels in a row
wide = widest(blue)
half = widest(orange)
assert_true(wide > half * 1.7 and wide < half * 2.3, "bars of one chart are of one width")

rem 0.1 + 0.2 is not 0.3, and beside each other they are one place
c@ = chart@(f@)
a@ = chart_series@(c@, "bar", "a")
z@ = chart_series@(c@, "bar", "z")
series_add@(series_add@(a@, 0.1, 10), 0.1 + 0.2, 10)
series_add@(series_add@(z@, 0.1, 10), 0.3, 10)
chart_draw@(c@, b@)
assert_true(widest(blue) > 60, "values that differ by rounding do not make bars thin")

rem ---- what a freed series leaves ----
c@ = chart@(f@)
a@ = points@(c@, "bar", "a")
drawn(c@)
alone = picture
z@ = points@(c@, "bar", "z")
drawn(c@)
assert_true(picture <> alone, "a second series of bars moves the first")
control_free(z@)
drawn(c@)
assert_eq(picture, alone, "and gives the room back")

c@ = chart@(f@)
q@ = chart_series@(c@, "pie", "q")
series_add@(series_add@(q@, 1, 1), 2, 1)
drawn(c@)
pie = picture
z@ = points@(c@, "line", "z")
drawn(c@)
assert_true(picture <> pie, "a line brings the axes")
control_free(z@)
drawn(c@)
assert_eq(picture, pie, "which go with it")

rem ---- colours ----
c@ = chart@(f@)
z@ = points@(c@, "bar", "z")
a@ = points@(c@, "bar", "a")
control_free(z@)
y@ = points@(c@, "bar", "y")
chart_draw@(c@, b@)
assert_true(area(orange) > 100 and area(blue) > 100, "a new series takes the colour that is free")

c@ = chart@(f@)
q@ = chart_series@(c@, "pie", "q")
for i = 1 to 9
  series_add@(q@, i, 1)
next
chart_draw@(c@, b@)
rem Nine equal slices of eight colours; the ninth lies beside the first and the eighth.
assert_true(area(orange) > area(blue) * 1.7, "the ninth slice is not the colour of the first")

rem ---- a point on its own ----
c@ = chart@(f@)
a@ = series_add@(chart_series@(c@, "line", "a"), 1, 1)
chart_draw@(c@, b@)
assert_true(area(blue) >= 5, "a line of one point shows it")

rem ---- a name with a bar in it ----
c@ = chart@(f@)
q@ = series_addlabel@(chart_series@(c@, "pie", "q"), 1, 1, "ab|cdefgh")
drawn(c@)
whole = picture
c@ = chart@(f@)
q@ = series_addlabel@(chart_series@(c@, "pie", "q"), 1, 1, "ab")
drawn(c@)
assert_true(picture <> whole, "it is not cut there")

rem ---- many points ----
rem Half a minute, once. An hour of samples, and its shape: low, then high.
sub many(kind$) local c@, a@, v, i, start
  c@ = chart@(f@)
  a@ = chart_series@(c@, kind$, "a")
  v = 1
  for i = 1 to 20000
    v = (v * 7919 + 13) mod 10007
    if i <= 10000 then series_add@(a@, i, v / 10) else series_add@(a@, i, 9000 + v / 10)
  next
  start = gettime()
  chart_draw@(c@, b@)
  assert_true((gettime() - start) * 86400 < 5, kind$ + ": 20,000 points in seconds")
  assert_true(ink(300, 5, 380, 40) > 500 and ink(100, 60, 180, 100) < 400, kind$ + ": high where it is high")
  assert_int(series_count(a@), 20000, kind$ + ": and keeps them all")
endsub
many("line")
many("area")

rem An orbit: neighbours on different columns, so nothing can be left out. The time has to
rem grow with the points: at the square of them, these are ten seconds and more.
sub orbit(kind$) local c@, a@, i, start
  c@ = chart@(f@)
  a@ = chart_series@(c@, kind$, "a")
  for i = 1 to 20000
    series_add@(a@, cos(i / 5) * 100, sin(i / 3.3) * 100)
  next
  start = gettime()
  chart_draw@(c@, b@)
  assert_true((gettime() - start) * 86400 < 5, kind$ + ": an orbit in seconds")
endsub
orbit("line")
orbit("area")

rem ---- thin bars ----
rem Of two equal series, whatever the number of bars, neither covers the other.
sub thin(n) local c@, u@, v@, i, x, blues, oranges, whites
  c@ = chart@(f@)
  u@ = chart_series@(c@, "bar", "u")
  v@ = chart_series@(c@, "bar", "v")
  for i = 1 to n
    series_add@(u@, i, 5)
    series_add@(v@, i, 5)
  next
  chart_draw@(c@, b@)
  blues = 0
  oranges = 0
  whites = 0
  for x = 30 to 399
    if bitmap_pixel(b@, x, 145) = blue then blues += 1
    if bitmap_pixel(b@, x, 145) = orange then oranges += 1
    if bitmap_pixel(b@, x, 145) = white then whites += 1
  next
  assert_eq(blues, oranges, str$(n) + " pairs: one width")
  assert_true(blues >= n and whites >= n / 2, str$(n) + " pairs: bars, and room between")
endsub
thin(40)
thin(60)
thin(100)

rem ---- bars that no Single holds ----
sub half(v) local c@, s@, y, one, two
  c@ = chart@(f@)
  s@ = series_add@(series_add@(chart_series@(c@, "bar", "a"), 1, v / 2), 2, v)
  chart_draw@(c@, b@)
  one = 0
  two = 0
  for y = 0 to 299
    if bitmap_pixel(b@, 140, y) = blue then one += 1
    if bitmap_pixel(b@, 310, y) = blue then two += 1
  next
  assert_true(abs(two - one * 2) < 4 and one > 80, str$(v) + ": half is half as high")
endsub
half(5)
half(1e39)
half(1e99)
half(1e-60)
half(-1e50)

rem ---- numbers next to nothing ----
c@ = chart@(f@)
a@ = chart_series@(c@, "line", "a")
series_add@(series_add@(a@, 0, 1e-310), 1e-320, 0)
chart_draw@(c@, b@)
assert_int(gui_error(), 0, "are drawn as nothing")

rem ----- the program's own pen and brush survive a chart ---------------------------
canvas_pencolor@(b@, 255)
canvas_penwidth@(b@, 5)
canvas_brushcolor@(b@, 65280)
chart_draw@(c@, b@)
canvas_line@(b@, 100, 0, 100, 299)
assert_int(bitmap_pixel(b@, 100, 150), 255, "the pen is the program's")
assert_int(bitmap_pixel(b@, 102, 150), 255, "and as thick as it was")
canvas_rectangle@(b@, 200, 100, 260, 160)
assert_int(bitmap_pixel(b@, 230, 130), 65280, "and the brush")

rem ----- and what they were does not reach the chart -------------------------------
other@ = bitmap@(400, 300)
drawn(c@)
once = picture
canvas_penwidth@(b@, 9)
canvas_fontsize@(b@, 30)
drawn(c@)
assert_eq(picture, once, "the same chart on a used bitmap")
b@ = other@
drawn(c@)
assert_eq(picture, once, "and on a new one")

rem ----- an area lets the grid through, and leaves the rest alone ------------------
rem Half of $E07D25 (blue, green, red) over white, 127 parts in 255:
rem 224 -> 239.56, 125 -> 190.25, 37 -> 146.42. Within one, for who rounds and who cuts.
c@ = chart@(f@)
series_add@(series_add@(chart_series@(c@, "area", "a"), 1, 10), 2, 10)
chart_draw@(c@, b@)
p = bitmap_pixel(b@, 200, 145)
assert_true(abs(int(p / 65536) - 239.5) <= 1, "blue: " + str$(int(p / 65536)))
assert_true(abs(int(p / 256) mod 256 - 190) <= 1, "green: " + str$(int(p / 256) mod 256))
assert_true(abs(p mod 256 - 146) <= 1, "red: " + str$(p mod 256))
assert_int(bitmap_pixel(b@, 2, 2), white, "white around it")
assert_true(ink(0, 280, 399, 299) > 30, "and its numbers below")
