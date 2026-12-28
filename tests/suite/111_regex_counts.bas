rem A counted repeat must not depend on where the pattern puts it. FPC's TRegExpr
rem keeps the limits of {n,m} inside the compiled pattern, and on Apple silicon
rem read them from a rounded address that was not the one they were written at:
rem right or wrong by the LENGTH of what stood before. So the length is swept, over
rem more than the eight positions the rounding has. Every expected answer is built
rem from the count asked for, never read off a run.
test_case("regex/counts at every alignment")
bad = 0
first$ = ""
for k = 0 to 24
  p$ = string$(k, 120)
  t$ = p$ + "aaaaab"
  check(p$ + "a{2}", t$, p$ + "aa")
  check(p$ + "a{2,4}", t$, p$ + "aaaa")
  check(p$ + "a{2,4}?", t$, p$ + "aa")
  check(p$ + "a{3,}", t$, p$ + "aaaaa")
  check(p$ + "a{6}", t$, "")
  check(p$ + "[a-c]{3}", t$, p$ + "aaa")
  check(p$ + "(a)\\1{2}", t$, p$ + "aaa")
  check(p$ + "(a)\\1{1,3}b", t$, right_part$(k))
  check(p$ + "(?:aa){2}", t$, p$ + "aaaa")
  check(p$ + "(?:a){1,3}?b", t$, right_part3$(k))
  check(p$ + "(a|b){2,3}", t$, p$ + "aaa")
next
assert_eq(bad, 0, "a counted repeat answered wrongly, first: " + first$)
assert_eq(regex_replace$("[0-9]{4}-([0-9]{2})", "on 2026-12-28", "$1"), "on 12-28", "and through regex_replace$")
end

rem Only with no x in front can the match start later than the first a.
function right_part$(k) local r$
  r$ = ""
  if k = 0 then r$ = "aaaab"
  return r$
endfunction

function right_part3$(k) local r$
  r$ = ""
  if k = 0 then r$ = "aaab"
  return r$
endfunction

function check(pat$, txt$, want$) local got$
  got$ = regex_find$(pat$, txt$)
  if got$ <> want$ then
    bad = bad + 1
    if first$ = "" then first$ = pat$ + " found [" + got$ + "], not [" + want$ + "]"
  endif
  return 0
endfunction
