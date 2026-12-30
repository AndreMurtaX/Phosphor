' A type's default calls a function whose local makes one. MUST be rejected.
type p
  x = f()
end type
function f() local q@ = p@()
  return 1
end function
