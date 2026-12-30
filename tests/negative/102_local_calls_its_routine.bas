' A local whose value calls its own routine. MUST be rejected.
function average(a@) local n% = average(a@), total = 0
  return n%
end function
