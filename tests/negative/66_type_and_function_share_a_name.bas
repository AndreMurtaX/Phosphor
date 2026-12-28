rem The constructor of p is p@, and so is this function. MUST be rejected.
type p
  x
endtype
function p@(a, b, c)
  return 0
endfunction
