' A routine writes its own constant. MUST be rejected.
sub f() const a = 1
  a = 2
end sub
