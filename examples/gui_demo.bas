' ===============================================================
' Phosphor BASIC -- interactive GUI demo.
'
' THIS PROGRAM DOES NOT RETURN. app_run() below is a message loop: it opens a
' window and blocks until a person closes it. Run it by hand, from a desktop,
' when you want to SEE it -- never from a script, a test or an agent, and never
' with a timeout you were not prepared to wait out. examples/manifest.txt marks
' this file "compile" for exactly that reason: the runner compiles it and does
' not execute it. On 2026-09-07 a review agent ran it directly and sat blocked
' for eleven minutes behind a window nobody was watching, because the line
' below used to say "Run it:" and nothing said what running it costs.
'
'   See it:   phosphor run examples/gui_demo.bas     (from a desktop, by hand)
'   Check it: it is compiled by scripts/test-examples.ps1 / .sh
'
' A GUI program needs no flag and no second binary: phosphor brings the
' widgetset up itself wherever a graphical session is reachable.
' A window with a menu, a few controls, a live canvas drawing, and
' events wired to BASIC handlers. Close it from File > Quit or the X.
' ===============================================================

greetings = 0

f@ = form@("Phosphor BASIC — GUI demo", 470, 400)

' --- a menu bar ---
mm@ = mainmenu@(f@)
mfile@ = menuitem@(mm@, "File")
mquit@ = menuitem@(mfile@, "Quit")
menuitem_onclick@(mquit@, "on_quit")

' --- name label + edit ---
lbl@ = label@(f@, "Your name:")
control_move@(lbl@, 20, 22)
control_fontsize@(lbl@, 11)
name@ = edit@(f@)
control_bounds@(name@, 120, 18, 220, 28)
edit_text@(name@, "world")

' --- an option ---
chk@ = checkbox@(f@)
checkbox_caption@(chk@, "Add an exclamation")
control_bounds@(chk@, 20, 60, 220, 24)
checkbox_checked@(chk@, 1)

' --- the button that does the work ---
b@ = button@(f@)
button_caption@(b@, "Greet")
control_bounds@(b@, 20, 96, 130, 36)
button_onclick@(b@, "on_greet")

' --- a status line the handler updates ---
status@ = label@(f@)
control_move@(status@, 20, 144)
control_fontsize@(status@, 13)
label_caption@(status@, "Type a name and press Greet.")

' --- a canvas drawing, shown in an image on the form ---
bm@ = bitmap@(430, 130)
canvas_brushcolor@(bm@, 16777215)          ' white background
canvas_fillrect@(bm@, 0, 0, 430, 130)
canvas_pencolor@(bm@, 0)                    ' black outlines
canvas_brushcolor@(bm@, 65535)              ' yellow rectangle
canvas_rectangle@(bm@, 10, 10, 205, 120)
canvas_textout@(bm@, 30, 55, "drawn by Phosphor BASIC")
canvas_brushcolor@(bm@, 65280)              ' green ellipse
canvas_ellipse@(bm@, 220, 10, 420, 120)
pic@ = image@(f@)
control_bounds@(pic@, 20, 180, 430, 130)
image_setbitmap@(pic@, bm@)

form_show@(f@)
app_run()

function on_greet(sender@)
  greetings = greetings + 1
  msg$ = "Hello, " + edit_text$(name@)
  if checkbox_checked(chk@) = 1 then msg$ = msg$ + "!"
  msg$ = msg$ + "   (greeted " + str$(greetings) + " time"
  if greetings <> 1 then msg$ = msg$ + "s"
  msg$ = msg$ + ")"
  label_caption@(status@, msg$)
  return 0
end function

function on_quit(sender@)
  app_quit()
  return 0
end function
