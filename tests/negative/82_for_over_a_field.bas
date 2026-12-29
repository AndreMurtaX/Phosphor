rem A FOR counter is a variable, and a field is not one. MUST be rejected.
type p
  x
endtype
a@ = p@(1)
for a@.x = 1 to 3
next
