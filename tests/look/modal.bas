' A window whose button opens another, and waits for it.
f@ = form@("First", 300, 200)
b@ = button@(f@)
control_bounds@(b@, 10, 10, 100, 30)
button_onclick@(b@, "pressed")
form_show@(f@)
app_run()
end

function pressed(sender@)
  m@ = form@("Second", 220, 120)
  c@ = button@(m@)
  button_caption@(c@, "Close")
  control_bounds@(c@, 10, 10, 100, 30)
  button_modalresult@(c@, 1)
  println "answer " + str$(form_showmodal(m@))
end function
