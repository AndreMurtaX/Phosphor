rem A game's frame: 1000 objects moved and tested, 1000 times.
type obj
  x, y, dx = 1, dy = 0.5
end type
all@ = pdim@()
for i = 1 to 1000
  arr_push@(all@, obj@(i, i))
next
hits = 0
for f = 1 to 1000
  for i = 1 to 1000
    o@ = all@[i]
    o@.x += o@.dx
    o@.y += o@.dy
    if o@.x > 1500 then hits += 1
  next
next
println hits
