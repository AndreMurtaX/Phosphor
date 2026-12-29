rem READ takes a variable, and a field is not one. MUST be rejected.
type p
  x
endtype
a@ = p@(1)
data 1
read a@.x
