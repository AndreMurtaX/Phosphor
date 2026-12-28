rem ---------------------------------------------------------------
rem Charts, drawn on bitmaps and read back. No window is shown.
rem
rem Text differs between systems, so nothing here asks where a label
rem fell. The questions are the ones a reader of the chart would ask:
rem is this colour there, how much of it, and which side is it on.
rem ---------------------------------------------------------------
blue = 14712101      : rem $E07D25, the first series
orange = 3175156     : rem $3072F4, the second
red = 255
green = 65280

f@ = form@("charts", 400, 300)
b@ = bitmap@(400, 300)

rem How many of every fourth pixel are exactly this colour, and their middle.
sub measure(colour) local x, y
  found = 0
  middlex = 0
  highest = 9999
  for y = 1 to 299 step 4
    for x = 1 to 399 step 4
      if bitmap_pixel(b@, x, y) = colour then
        found += 1
        middlex += x
        if y < highest then highest = y
      endif
    next
  next
  if found > 0 then middlex = middlex / found
endsub

rem ---- bars, side by side ----
c@ = chart@(f@)
assert_true(chart_title@(c@, "Sales") = c@, "a setter answers the chart")
chart_axistitles@(chart_legend@(c@, true), "Month", "Units")
n@ = chart_series@(c@, "bar", "North")
s@ = chart_series@(c@, "bar", "South")
series_addlabel@(series_addlabel@(n@, 1, 10, "Jan"), 2, 20, "Feb")
series_add@(series_add@(s@, 1, 5), 2, 5)
assert_int(series_count(n@), 2, "two points")
chart_draw@(c@, b@)
measure(blue)
northarea = found
northx = middlex
northtop = highest
measure(orange)
rem 30 units of bar against 10, both of one width
assert_true(northarea > found * 2.4 and northarea < found * 3.6, "area follows the values")
assert_true(northtop < highest, "the taller bar is taller")
assert_true(northx <> middlex, "and one series does not hide the other")

rem ---- a line is drawn over the bars, whichever came first ----
c@ = chart@(f@)
l@ = series_color@(chart_series@(c@, "line", "Limit"), red)
n@ = chart_series@(c@, "bar", "Load")
for i = 1 to 3
  series_add@(l@, i, 10)
  series_add@(n@, i, 20)
next
chart_draw@(c@, b@)
seen = 0
for y = 0 to 299
  if bitmap_pixel(b@, 210, y) = red then seen += 1
next
assert_true(seen >= 1, "the line is seen in front of the middle bar")

rem ---- clearing ----
series_clear@(n@)
assert_int(series_count(n@), 0, "cleared")
chart_draw@(c@, b@)
measure(orange)
assert_int(found, 0, "and gone from the picture")

rem ---- a pie: half red, a quarter green, a quarter blue ----
p@ = chart@(f@)
q@ = chart_series@(p@, "pie", "Share")
series_addlabel@(series_color@(q@, red), 1, 50, "half")
series_addlabel@(series_color@(q@, green), 2, 25, "quarter")
series_addlabel@(series_color@(q@, 16711680), 3, 25, "quarter")
chart_draw@(p@, b@)
measure(red)
half = found
measure(green)
assert_true(half > found * 1.8 and half < found * 2.2, "a slice of twice the value has twice the area")

rem ---- area and points ----
r@ = chart@(f@)
a@ = chart_series@(r@, "area", "a")
z@ = series_color@(chart_series@(r@, "scatter", "z"), red)
for i = 1 to 10
  series_add@(a@, i, i)
  series_add@(z@, i, i / 2)
next
chart_draw@(r@, b@)
seen = 0
for y = 0 to 299
  for x = 0 to 399
    if bitmap_pixel(b@, x, y) = red then seen += 1
  next
next
assert_true(seen > 100, "ten points, each of more than ten pixels")

rem ---- extremes: a chart is drawn, or an error is caught; never a hang ----
e@ = chart@(f@)
u@ = chart_series@(e@, "line", "u")
chart_draw@(e@, b@)
series_add@(u@, 0, 1e100)
series_add@(u@, 1e-300, -1e100)
series_add@(u@, -1e100, 0)
chart_draw@(e@, b@)
chart_draw@(e@, bitmap@(1, 1))
chart_draw@(e@, bitmap@(0, 0))
assert_int(gui_error(), 0, "nothing recorded so far")

rem ---- refusals ----
bad = 0
on error goto caught
x@ = chart_series@(e@, "donut", "?")
series_add@(u@, 1e101, 1)
series_add@(q@, 1, -1)
on error goto 0
assert_int(bad, 3, "a kind that is not one, a number too large, a negative slice")

t@ = bitmap_transparent@(bitmap@(20, 20), 0)
chart_draw@(e@, t@)
assert_int(gui_error(), 1, "a bitmap with transparency is not drawn on")
gui_clearerror()

rem ---- a chart that is gone takes its series with it ----
control_free(e@)
series_add@(u@, 1, 1)
assert_int(gui_error(), 1, "the series went with its chart")
gui_clearerror()
end

caught:
  bad += 1
  resume next
