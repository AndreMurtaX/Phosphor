rem Each a makes a b, which makes an a. MUST be rejected.
type a
  x
  other@ = b@()
endtype
type b
  back@ = a@()
endtype
