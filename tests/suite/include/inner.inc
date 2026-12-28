include "outer.inc"
order$ = order$ + "inner "
function inner(n)
  return n * 10
endfunction
