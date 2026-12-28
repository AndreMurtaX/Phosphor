rem Double arithmetic: escape counts over a 150 x 150 Mandelbrot grid.
t = 0
for y = 0 to 149
  for x = 0 to 149
    cr = x / 75.0 - 1.5
    ci = y / 75.0 - 1.0
    zr = 0.0
    zi = 0.0
    k = 0
    while k < 100 and zr * zr + zi * zi < 4.0
      nr = zr * zr - zi * zi + cr
      zi = 2.0 * zr * zi + ci
      zr = nr
      k = k + 1
    wend
    t = t + k
  next
next
println t
