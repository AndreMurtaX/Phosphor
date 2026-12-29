rem sprites moved from BASIC, one record each: ms of BASIC, ms of SDL, a frame
type ball
  s@, dx, dy
endtype
g@ = pg_open@("proto", 640, 480, 1)
println pg_info$(g@)
all@ = pdim@()
function frame(n) local i, b@, s@, x, y
  for i = 1 to n
    b@ = all@[i]
    s@ = b@.s@
    pg_moveby@(s@, b@.dx, b@.dy)
    x = pg_x(s@)
    y = pg_y(s@)
    if x < 0 or x > 640 then b@.dx = -b@.dx
    if y < 0 or y > 480 then b@.dy = -b@.dy
  next
  return 0
endfunction
pg_pace@(g@, 0)
n = 0
for step_ = 1 to 5
  want = 250 * 2 ^ (step_ - 1)
  while n < want
    n += 1
    arr_push@(all@, ball@(pg_sprite@(g@, rnd() * 640, rnd() * 480), rnd() * 4 - 2, rnd() * 4 - 2))
  wend
  basic = 0
  t = pg_ms()
  for f = 1 to 200
    a = pg_ms()
    x = frame(n)
    basic += pg_ms() - a
    x? = pg_step?(g@)
  next
  t = pg_ms() - t
  println str$(n) + " sprites: BASIC " + str$(int(basic / 2) / 100) + " ms, whole frame " + str$(int(t / 2) / 100) + " ms"
next
pg_pace@(g@, 1)
t = pg_ms()
for f = 1 to 60
  x? = pg_step?(g@)
next
println "60 paced frames: " + str$(int(pg_ms() - t)) + " ms"
on error goto h
println 1 / 0
end
h:
println "traps work after SDL: " + errmsg$()
