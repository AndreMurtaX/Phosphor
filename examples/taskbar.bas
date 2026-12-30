rem ===============================================================
rem  A window and its button on the taskbar.
rem
rem      phosphor examples/taskbar.bas
rem
rem  Untick the box and the window's button leaves the taskbar; tick it
rem  and the button is back, with Phosphor's icon. The second window has
rem  none from the start. Close the first to end the program.
rem  docs/libraries/gui-form.md, "On the taskbar", has the details.
rem ===============================================================

window@ = form@("On the taskbar", 360, 120)
box@ = checkbox@(window@)
control_bounds@(box@, 20, 20, 320, 24)
checkbox_caption@(box@, "A button on the taskbar")
checkbox_checked@(box@, 1)
checkbox_onchange@(box@, "on_change")
form_onclose@(window@, "on_close")

tools@ = form_taskbar@(form@("Tools, with no button", 260, 100), false)

form_show@(window@)
form_show@(tools@)
app_run()

function on_change(sender@)
  form_taskbar@(window@, checkbox_checked(box@) = 1)
  return 0
end function

function on_close(sender@)
  app_quit()
  return 0
end function
