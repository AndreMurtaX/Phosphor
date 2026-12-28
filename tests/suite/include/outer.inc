rem Included by tests/suite/110_include.bas. inner.inc includes this file back:
rem a cycle ends because a file is included once.
include "inner.inc"
order$ = order$ + "outer "
function outer(n)
  return inner(n) * 10
endfunction
function broken(n) local z
  return n / z
endfunction
