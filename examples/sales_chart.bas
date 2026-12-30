rem ===============================================================
rem  A sales report: a chart in a window, saved as a PNG too.
rem
rem      phosphor run sales_chart.bas
rem
rem  Change the numbers in the loop at the top and run it again. The
rem  picture is written as sales_chart.png, in the folder you are in.
rem
rem  With PHOSPHOR_SELFTEST=1 in the environment it draws the picture,
rem  looks at it, says what it found and returns without a window.
rem ===============================================================

type region
  name$
  sales@ = dim@()
end type

regions@ = pdim@()          : rem an array of handles

function add_region@(name$) local r@
  r@ = region@(name$)
  arr_push@(regions@, r@)
  return r@
end function

north@ = add_region@("North")
south@ = add_region@("South")
months$ = "JanFebMarAprMayJun"
for m = 1 to 6
  arr_push@(north@.sales@, 12 + m * 3)
  arr_push@(south@.sales@, 27 - m)
next

rem ---- the window ----
window@ = form@("Sales", 720, 480)
chart@ = chart@(window@)
control_align@(chart@, 5)     : rem fills the window
chart_title@(chart@, "Sales by month")
chart_axistitles@(chart@, "Month", "Thousands")
chart_legend@(chart@, true)

for each r@ in regions@
  bars@ = chart_series@(chart@, "bar", r@.name$)
  for m = 1 to ubound(r@.sales@, 1)
    series_addlabel@(bars@, m, r@.sales@[m], mid$(months$, m * 3 - 2, 3))
  next
next

goal@ = chart_series@(chart@, "line", "Goal")
for m = 1 to 6
  series_add@(goal@, m, 22)
next

rem ---- the picture ----
picture@ = bitmap@(900, 600)
chart_draw@(chart@, picture@)

if environ$("PHOSPHOR_SELFTEST") = "1" then
  colours = 0
  last = -1
  for x = 0 to bitmap_width(picture@) - 1
    now_ = bitmap_pixel(picture@, x, 400)
    if now_ <> last then colours += 1
    last = now_
  next
  passed = 0
  if colours > 20 then passed = 1
  println "passed: "; passed
  println "failed: "; 1 - passed
  end
end if

bitmap_save@(picture@, "sales_chart.png")
if gui_error() <> 0 then msgbox("The picture could not be saved.")
form_show@(window@)
app_run()
