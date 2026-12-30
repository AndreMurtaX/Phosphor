' Where a constant is known: the program's, and a routine's own.
' docs/language-reference.md, "CONST in detail".

test_case("const/several on a line")
const ONE = 1, TWO = 2, NAME$ = "x"
assert_eq(ONE * 10 + TWO, 12, "two numbers")
assert_eq(NAME$, "x", "and a text")

test_case("const/a routine's own")
const RATE = 0.1
function normal(price)
  return price * RATE
end function
function reduced(price) const RATE = 0.05
  return price * RATE
end function
function other(price)
const RATE = 2
  return price * RATE
end function
assert_eq(normal(200), 20, "the program's")
assert_eq(reduced(200), 10, "its own, which hides the program's")
assert_eq(other(200), 400, "another routine's own, of the same name")
assert_eq(RATE, 0.1, "and the program's is as it was")

test_case("const/a routine's constant and a variable of the program")
size = 3
function sized() const SIZE = 8
  return SIZE
end function
assert_eq(sized(), 8, "the constant inside")
size = size + 1
assert_eq(size, 4, "the variable outside, which can be written")

test_case("const/a parameter or a local hides the program's")
const DEPTH = 10
function a1(depth)
  depth = depth + 1
  return depth
end function
function a2() local depth = 4
  return depth
end function
assert_eq(a1(1), 2, "a parameter")
assert_eq(a2(), 4, "a local")
assert_eq(DEPTH, 10, "the constant is as it was")

test_case("const/in the values of the header")
function scaled(x = HALF) local y = x * TENTH
const HALF = 0.5, TENTH = 0.1
  return y
end function
assert_eq(scaled(), 0.05, "a default and a local use constants written below them")
assert_eq(scaled(10), 1, "10 * 0.1")

test_case("const/it is not run")
if 1 = 2 then
  const NEVER = 3
end if
assert_eq(NEVER, 3, "inside an if that is false it is declared all the same")
for i = 1 to 2
  const INLOOP = 7
next
assert_eq(INLOOP, 7, "and in a loop it is declared once")
