' Two routines whose locals call each other. MUST be rejected.
function f() local a = g()
  return a
end function
function g()
local b = f()
  return b
end function
