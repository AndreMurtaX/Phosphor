rem x holds a number, so nothing can follow it. MUST be rejected.
type p
  x
  y@
endtype
a@ = p@()
println (a@).y@.x + f(1).x
function f(n)
  return n
endfunction
