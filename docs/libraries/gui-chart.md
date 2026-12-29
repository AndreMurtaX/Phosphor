# gui-chart — line, bar, area, scatter and pie charts

`host/gui/libs/PhosphorChartLib.pas` · 11 functions · GUI package: registered
whenever the host can bring a widgetset up

## What it is for

A chart is a control: it goes on a form, and `control_*` places it like any other. It
can also be drawn on a [bitmap](gui-bitmap.md) at any size, so a report can save a
chart that no window ever showed.

You name the kind of each series and add its points. Colours, axes, scales and the
place of the bars are chosen for you: eight colours that readers with colour-blindness
can tell apart when they are neighbours, bars of several series side by side and all of one width (where there are more bars than pixels, the series take the columns in turn, so none hides another), lines and
points in front of bars, no axes round a pie. A chart is black on white paper, on a dark desktop too.

[TAChart](https://wiki.freepascal.org/TAChart), which comes with Lazarus, does the
drawing.

## Functions

| function | what it answers |
| --- | --- |
| `chart@(parent@) → handle` | an empty chart inside `parent@`. It belongs to its parent, which frees it. `0`, with `gui_error()` at `1`, when `parent@` is not a window or a panel |
| `chart_title@(c@, text$) → handle` | `c@`, with a title above it; `""` removes it |
| `chart_legend@(c@, on) → handle` | `c@`, with the names of its series below it, as many to a line as fit, or without. `on` is a boolean or a number |
| `chart_axistitles@(c@, x$, y$) → handle` | `c@`, with a title along each axis; `""` removes one |
| `chart_series@(c@, kind$, title$) → handle` | a new series of `c@`: `"line"`, `"bar"`, `"area"`, `"scatter"` or `"pie"`, in any case. Any other kind **raises** a catchable error. `title$` is its name in the legend. One chart may mix kinds; a `"line"` of one point is drawn as a point. The series belongs to the chart and goes with it; `control_free` removes one |
| `series_add@(s@, x, y) → handle` | `s@`, with one more point. In a pie `y` is the size of the slice and `x` is not used. A number beyond 1e100, or a negative slice, **raises**; one nearer 0 than 1e-100 is 0 |
| `series_addlabel@(s@, x, y, label$) → handle` | the same, with a name. The axis shows the names in place of the numbers, those of the first series of the chart that has any, and leaves out a name that would touch the one before; a pie shows them beside the slices, by the same rule, the last one too where it meets the first, and none beside a slice of 0. A long one may reach over the slices: short names, or the legend, which has them all |
| `series_color@(s@, color) → handle` | `s@`, in that colour. In a pie, the colour of the slices added **after** it |
| `series_clear@(s@) → handle` | `s@`, with no points |
| `series_count(s@) → num` | how many points it has |
| `chart_draw@(c@, bm@) → handle` | `c@`, drawn over the whole of `bm@`, at the bitmap's size. A bitmap with transparency records `gui_error()` `1` and is not drawn on |

A handle that is wrong or was freed records `gui_error()` `1` and the call does nothing.

## A worked example

```basic
f@ = form@("Rain", 600, 400)
c@ = chart@(f@)
control_align@(c@, 5)                 : rem fills the window
chart_title@(c@, "Rain by day")
s@ = chart_series@(c@, "bar", "mm")
series_addlabel@(s@, 1, 12, "Mon")
series_addlabel@(s@, 2, 3, "Tue")
series_addlabel@(s@, 3, 21, "Wed")

b@ = bitmap@(1200, 800)
chart_draw@(c@, b@)
bitmap_save@(b@, "rain.png")
form_show@(f@)
app_run()
```

`examples/sales_chart.bas` is a whole program: two series of bars, a goal line, the
window and the PNG.

## Notes

- **A chart on a form can be explored with the mouse**: drag a rectangle to zoom in,
  drag it back up and left to see everything again, drag with the right button to move.
- **Changing a chart while it is shown** redraws it. To follow live data, add points
  from a `timer@`.
- **Numbers on the axes are written as the system writes them**, so 0.5 is `0,5` on a
  Brazilian system. Fonts are the system's too, and a drawn chart is not byte for byte
  the same on two systems.
- **Many points are no trouble**: of those that fall on one column of pixels a line and an
  area draw what can be seen, so 20,000 points of noise are drawn in under a second. So
  are 20,000 whose `x` goes back and forth, a track or an orbit.
- **`control_set@` reaches the chart's own simple properties**, `BackColor` or `AxisVisible`
  for instance. What TAChart keeps inside its axes, its legend and its series is out of
  its reach ([gui-control](gui-control.md)).
