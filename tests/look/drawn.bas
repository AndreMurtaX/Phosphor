' A window with nothing but what it draws: red.
f@ = form@("Drawn", 200, 100)
p@ = paintbox@(f@)
control_bounds@(p@, 0, 0, 200, 100)
paintbox_onpaint@(p@, "draw")
form_show@(f@)
app_run()
end

function draw(sender@)
  canvas_brushcolor@(sender@, 255)
  canvas_fillrect@(sender@, 0, 0, 200, 100)
end function
