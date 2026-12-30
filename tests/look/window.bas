' A window that says what was done to it.
f@ = form@("Hello", 300, 200)
b@ = button@(f@)
button_caption@(b@, "Press")
control_bounds@(b@, 10, 10, 100, 30)
button_onclick@(b@, "pressed")
e@ = edit@(f@)
control_bounds@(e@, 10, 60, 150, 25)
control_onkeydown@(e@, "key")
form_show@(f@)
app_run()
println "never here"
end

function pressed(sender@)
  msgbox("You typed " + edit_text$(e@))
  button_caption@(b@, "Pressed")
  println "pressed"
end function

function key(sender@, code, shift$)
  println "key " + str$(code)
end function
