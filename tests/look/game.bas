' A blue square that goes right while the key is down, and turns red at a click.
g@ = game_open@("Square", 160, 120)
x = 10
ink = 255 * 65536
while game_step?(g@)
  if key_down?("right") then x = x + 1
  if mouse_hit?(1) then ink = 255
  draw_fillrect@(g@, x, 50, 20, 20, ink)
end while
println "never here"
