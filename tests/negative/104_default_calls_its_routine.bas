' A default value that leaves itself out again. MUST be rejected.
function f(a = f())
  return a
end function
