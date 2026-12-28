rem FOR with a step that is an expression (ledger 6). Every expected list below is
rem counted out by hand. Until 2026-12-28 only a signed literal was accepted.
test_case("for/step_expression")

rem The values a loop visits, as text.
function visit$(a, b, k) local i, r$
  for i = a to b step k
    r$ = r$ + str$(i) + " "
  next
  return r$
endfunction

assert_eq(visit$(1, 7, 2), "1 3 5 7 ", "up by 2, the bound included")
assert_eq(visit$(1, 8, 3), "1 4 7 ", "up by 3, the bound stepped over")
assert_eq(visit$(7, 1, -2), "7 5 3 1 ", "a negative step counts down")
assert_eq(visit$(1, 3, -1), "", "down from below the bound: no pass")
assert_eq(visit$(3, 1, 1), "", "up from above the bound: no pass")
assert_eq(visit$(1, 2, 0.5), "1 1.5 2 ", "a fraction")

rem The step is read once, before the first pass: changing k inside changes nothing.
k = 2
r$ = ""
for i = 1 to 7 step k
  r$ = r$ + str$(i) + " "
  k = 100
next
assert_eq(r$, "1 3 5 7 ", "changing the variable does not change the step")

calls = 0
function by()
  calls = calls + 1
  return 5
endfunction
n = 0
for i = 0 to 20 step by()
  n = n + 1
next
assert_eq(n, 5, "0 5 10 15 20")
assert_eq(calls, 1, "the step expression ran once")

rem A literal at the start of an expression is not the whole step.
k = 3
r$ = ""
for i = 0 to 12 step 2 * k
  r$ = r$ + str$(i) + " "
next
assert_eq(r$, "0 6 12 ", "step 2 * k")
r$ = ""
for i = 5 to 1 step -k + 1 : r$ = r$ + str$(i) + " " : next
assert_eq(r$, "5 3 1 ", "step -k + 1, on one line")

rem Nested and recursive loops each keep their own step.
r$ = ""
a = 1
b = -1
for i = 1 to 2 step a
  for j = 2 to 1 step b
    r$ = r$ + str$(i * 10 + j) + " "
  next
next
assert_eq(r$, "12 11 22 21 ", "two steps at once")

function deep(d, k) local i, s
  if d = 0 then return 1
  for i = 1 to 4 step k
    s = s + deep(d - 1, 3 - k)
  next
  return s
endfunction
rem depth 1 with step 1 makes 4 passes and with step 2 makes 2, so depth 2 is 4 * 2.
assert_eq(deep(2, 1), 8, "a recursive call does not disturb the caller's step")

r$ = ""
k = 1
for i = 1 to 6 step k
  if i = 2 then continue
  if i = 5 then break
  r$ = r$ + str$(i) + " "
next
assert_eq(r$, "1 3 4 ", "continue applies the step and break leaves")

rem A step that is not a number is an error at the for line, not an endless loop.
z$ = "2"
seen = 0
on error goto bad
for i = 1 to 3 step z$
  passes = passes + 1
next
on error goto 0
assert_eq(seen, 1, "a string step raised")
assert_eq(passes, 0, "and the loop did not run")
end

bad:
seen = seen + 1
resume next
