' The header of a routine: default values, LOCAL with a value, and lines of its own.
' docs/language-reference.md, "The header of a routine". What each call must answer is
' worked out by hand beside it; nothing here was copied from a run.

' What the values below leave a mark in, in the order they are worked out.
trail$ = ""
function mark(n)
  trail$ = trail$ + str$(n) + " "
  return n
end function

test_case("header/each count of arguments")
assert_eq(three(), 123, "a call above the declaration, all three left out")
function three(a = 1, b = 2, c = 3)
  return a * 100 + b * 10 + c
end function
assert_eq(three(), 123, "none given")
assert_eq(three(9), 923, "one")
assert_eq(three(9, 8), 983, "two")
assert_eq(three(9, 8, 7), 987, "all")
assert_eq(callfunc("three"), 123, "callfunc, none given")
assert_eq(callfunc("three", 9, 8), 983, "callfunc, two")

out$ = ""
sub tell(who$, greeting$ = "Hello", times% = 1) local i%
  for i% = 1 to times%
    out$ = out$ + greeting$ + " " + who$ + ";"
  next
end sub
tell("Ana")
tell("Ana", "Good day")
tell("Ana", "Hi", 2)
assert_eq(out$, "Hello Ana;Good day Ana;Hi Ana;Hi Ana;", "a sub, with one that must be given")

test_case("header/when a value is worked out")
function lazy(a = mark(1), b = mark(2))
  return a + b
end function
assert_eq(lazy(), 3, "both")
assert_eq(trail$, "1 2 ", "from left to right")
trail$ = ""
assert_eq(lazy(10), 12, "the first given")
assert_eq(trail$, "2 ", "and not worked out")
trail$ = ""
assert_eq(lazy(10, 20), 30, "both given")
assert_eq(trail$, "", "and nothing worked out")
base = 5
function late(a = base * 2)
  return a
end function
assert_eq(late(), 10, "5 * 2")
base = 7
assert_eq(late(), 14, "at each call, and not where it is declared")

test_case("header/a value uses what stands before it")
function area(w, h = w)
  return w * h
end function
assert_eq(area(5), 25, "h is w")
assert_eq(area(5, 3), 15, "h is given")
function chain(a, b = a + 1, c = a + b) local d = c * 2, e = d + b
  return e
end function
assert_eq(chain(1), 8, "b 2, c 3, d 6, e 8")
assert_eq(chain(1, 10), 32, "b 10, c 11, d 22, e 32")
assert_eq(chain(1, 10, 100), 210, "d 200, e 210")
w = 1000
assert_eq(area(2), 4, "the parameter w, and not the global one")

test_case("header/the suffix rules")
function halves%(n% = 2.5)
  return n%
end function
n% = 2.5
assert_int(halves%(), n%, "stored as an assignment stores")
function flags$(ok? = true, name$ = "x", list@ = dim@(3))
  if ok? then return name$ + str$(ubound(list@, 1))
  return "no"
end function
assert_eq(flags$(), "x3", "a boolean, a string and a handle")
assert_eq(flags$(false), "no", "the boolean given")

test_case("header/lines of its own")
function several(a, b = 2)
' a comment, and an empty line, end nothing

local x = a * 10, y       ' one with a value and one without
local z = x + b + LIMIT
const LIMIT = 500, NAME$ = "n"

const MORE = 1000
  y = y + 1
  return z + y + MORE
end function
assert_eq(several(1), 1513, "10 + 2 + 500, then 1, then 1000")
assert_eq(several(1, 3), 1514, "and with b given")
sub mixed(a) local b = a * 2
local c = b * 2
const TEN = 10
  out$ = str$(a + b + c + TEN)
end sub
mixed(1)
assert_eq(out$, "17", "locals on the first line and below it: 1 + 2 + 4 + 10")
sub oneline(x) : local a = x : const K2 = 2 : out$ = str$(a * K2) : end sub
oneline(4)
assert_eq(out$, "8", "and all of it on one line")

test_case("header/a local begins again")
function counter() local n% = 10
  n% += 1
  return n%
end function
assert_int(counter(), 11, "the first call")
assert_int(counter(), 11, "the second: nothing is kept")
function fact(n) local r = 1
  if n > 1 then r = n * fact(n - 1)
  return r
end function
assert_eq(fact(5), 120, "each call of a recursion has its own")
function down(n, acc = 0)
  if n = 0 then return acc
  return down(n - 1, acc + n)
end function
assert_eq(down(4), 10, "a recursion that gives what the first call left out")
function ends(a, b = ends(a, 1))
  return a + b
end function
assert_eq(ends(5), 11, "a default may call its routine with the value given: 5 + (5 + 1)")

test_case("header/still two routines by their count")
function two(a)
  return 1
end function
function two(a, b)
  return 2
end function
assert_eq(two(0) * 10 + two(0, 0), 12, "neither has a default")
function two(a, b, c, d = 1)
  return 3 + d
end function
assert_eq(two(0, 0, 0), 4, "and one whose defaults take other counts")

test_case("header/an error in a value")
function bad(a = 1 / zero, b = 5) local c = 1 / zero, d = 7
  return a * 1000 + b * 100 + c * 10 + d
end function
zero = 0
times = 0
on error goto trap
x = bad()
on error goto 0
assert_eq(times, 2, "both divisions were caught")
assert_eq(x, 507, "`resume next` went on with the next value, and what failed is 0")
zero = 1
assert_eq(bad(), 1517, "and without an error: 1000 + 500 + 10 + 7")
times = 0
zero = 0
on error goto trap
x = bad(1)
on error goto 0
assert_eq(times, 1, "a value that is given is not worked out, so only the local fails")
assert_eq(x, 1507, "1000 + 500 + 0 + 7")
function lastfails(a = 1, b = 2)
  x = a + b
  return x / zero
end function
times = 0
on error goto trap
r = 9 : r = lastfails(4)
on error goto 0
assert_eq(times, 1, "a fault in the last statement of the body")
assert_eq(r, 0, "ends the function from every entry")

test_case("header/what the wrong count says")
m$ = ""
on error goto trap
x = three(1, 2, 3, 4)
on error goto 0
assert_eq(m$, "three takes 0 to 3 arguments, and was given 4", "a range")
on error goto trap
x = two()
on error goto 0
assert_eq(m$, "two takes 1 to 4 arguments, and was given 0", "from three routines")
on error goto trap
x = fact()
on error goto 0
assert_eq(m$, "fact takes 1 argument, and was given 0", "one")
on error goto trap
x = callfunc("fact", 1, 2)
on error goto 0
assert_eq(m$, "fact takes 1 argument, and was given 2", "through callfunc")
function gap(a)
  return 1
end function
function gap(a, b, c)
  return 3
end function
on error goto trap
x = gap(1, 2)
on error goto 0
assert_eq(m$, "gap takes 1 or 3 arguments, and was given 2", "with a gap")

test_case("header/from another file")
include "include/defaults.inc"
assert_eq(fromfile(1), 11, "1 + 1 * 10")
assert_eq(fromfile(1, 2), 3, "and with both")

test_case("header/names that are still names")
sub names() local step, to
  local = 3
  const = 4
  step = 5 : to = 6
  out$ = str$(local * 1000 + const * 100 + step * 10 + to)
end sub
names()
assert_eq(out$, "3456", "variables called local and const")
' `local` straight after the ')' too: a name must follow it to make a declaration.
function straight(k) local = k
  return local + 1
end function
assert_eq(straight(3), 4, "a variable called local, in the first statement")
function word(const) local x = const mod 4, B$ = "b"
  return x
end function
assert_eq(word(7), 3, "a parameter called const, before an operator: 7 mod 4")
function wordtoo?(const?, x? = const? and const?) local y? = x? or const?
  return y?
end function
assert_true(wordtoo?(true), "`and` and `or` go on with the value")

test_case("header/what may follow the value of a local")
function f1() local a = 1, b local c = 5
  return a + b + c
end function
assert_eq(f1(), 6, "the last name has none, so another `local` may")
function f2() local a = 1, b return a + 7
end function
assert_eq(f2(), 8, "or a statement")
sub f3() local i = 1 const K3 = 2
  out$ = str$(i + K3)
end sub
f3()
assert_eq(out$, "3", "a `const` always may")
function f4(p@) local q = p@[1] + (p@[2]) * -p@[1], s$ = "a" + "b", t@ = {"k"
  : 1, "m":
  [2, 3]}
const K4 = 4
  return q + json_getn(t@, "k") + K4 + len(s$)
end function
p@ = dim@(2)
p@[1] = 2 : p@[2] = 3
assert_eq(f4(p@), 3, "2 + 3 * -2 is -4, then 1, 4 and 2")

test_case("header/the smallest int% is a literal that fits")
function least%(n% = -9223372036854775808) local m% = -9223372036854775808
  if n% <> m% then return 0
  return n% + 1
end function
assert_int(least%(), -9223372036854775807, "its digits without the sign would not fit")

test_case("header/an error says whose value it is")
function handled(a = [1, 2])
  return 1
end function
m$ = ""
on error goto trap
x = handled()
on error goto 0
assert_eq(m$, "cannot store handle into number parameter a", "a parameter")
function handled2() local a = [1, 2]
  return 1
end function
on error goto trap
x = handled2()
on error goto 0
assert_eq(m$, "cannot store handle into number local", "and a local")

test_case("header/a name of the library, with a count that nobody takes")
function max(a)
  return a
end function
assert_eq(max(4) + max(1, 2), 6, "the program's by its count, the library's by its own")
on error goto trap
x = max(1, 2, 3, 4, 5)
on error goto 0
assert_eq(m$, "max takes 1 argument, and was given 5, which the library's max does not take either", "both are said")
' The library takes two, but not these two: a count is not what is wrong.
m$ = ""
on error goto trap
x = max("a", "b")
on error goto 0
assert_eq(m$, "no function max:$$", "a count that the library takes, with other kinds")
end

trap:
m$ = errmsg$()
times = times + 1
resume next
