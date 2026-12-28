rem A field's name never begins with a digit, so this dot is nothing. MUST be rejected.
type p
  x
endtype
a@ = p@()
println a@.5
