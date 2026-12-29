rem A field no TYPE declares is a typing mistake, found before the program runs.
rem MUST be rejected.
type p
  speed
endtype
a@ = p@()
a@.speeed = 1
