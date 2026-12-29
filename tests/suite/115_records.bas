rem Records: TYPE, its constructor, and fields by `.`. Every expected value is worked
rem out beside it. The types are declared below their first use on purpose.

e@ = enemy@()
assert_eq(e@.x, 0, "a field with no default starts at its kind's zero")
assert_eq(e@.speed, 2, "and one with a default at that")
assert_eq(e@.name$, "bat", "a string default")
assert_true(e@.alive?, "a boolean default")
assert_int(e@.lives%, 3, "an int% default")
assert_eq(record_type$(e@), "Enemy", "the type's name, as it was written")

type Point
  x, y
endtype

type Enemy
  x, y : speed = 2
  name$ = "bat"
  alive? = true
  lives% = 3
  pos@ = point@()
  shots@ = pdim@(),
  target@
end type

rem ---- the constructor's values go to the first fields, in order ----
b@ = enemy@(100, 50)
assert_eq(b@.x + b@.y, 150, "two values given")
assert_eq(b@.speed, 2, "the rest keep their defaults")
p@ = point@(3, 4)
assert_eq(p@.x * 10 + p@.y, 34, "every value given")
assert_eq(callfunc@("point@", 7, 8).y, 8, "the constructor is a function like any other")

rem ---- each record has its own ----
e@.pos@.x = 100
assert_eq(b@.pos@.x, 0, "a default runs once for each record")

rem ---- assignment, in place, and through any depth ----
e@.x = 10
e@.x += e@.speed
e@.x -= 1
e@.x *= 6
e@.x /= 3
assert_eq(e@.x, 22, "((10 + 2 - 1) * 6) / 3")
e@.name$ = "ghost"
e@.name$ += "!"
assert_eq(e@.name$, "ghost!", "a string field grows")
e@.name$[[1]] = "G"
assert_eq(e@.name$, "Ghost!", "one character of it")
assert_eq(e@.name$[[2]], "h", "and read back")
e@.name$ = "a\nb"
e@.name$[2] = "c"
assert_eq(e@.name$[1] + e@.name$[2], "ac", "its lines")
e@.target@ = enemy@()
e@.target@.target@ = enemy@(1)
e@.target@.target@.pos@.y = 9
assert_eq(e@.target@.target@.pos@.y, 9, "four levels down")

rem ---- arrays in records, records in arrays ----
arr_push@(e@.shots@, point@(1, 2))
arr_push@(e@.shots@, point@(3, 4))
e@.shots@[2].y += 5
assert_eq(e@.shots@[2].y, 9, "a field of an element of a field")
e@.shots@[1] = point@(5, 6)
assert_eq(e@.shots@[1].x, 5, "the element itself")
all@ = pdim@(2)
all@[1] = e@
all@[2] = b@
all@[1].shots@[1].x = 8
assert_eq(e@.shots@[1].x, 8, "the same record by another road")
all@[2].x += 1
assert_eq(b@.x, 101, "an element's field, in place")
grid@ = dim@(2, 2)
h@ = holder@(grid@)
h@.cells@[2, 1] = 4
h@.cells@[2, 1] *= 2.5
assert_eq(grid@[2, 1], 10, "two indices")
type holder
  cells@
endtype
e@.shots@[2].x = 4
sum = 0
for each s@ in e@.shots@
  sum += s@.x * s@.y
next
assert_eq(sum, 84, "8 * 6 + 4 * 9")

rem ---- a call or a parenthesis can be on the left ----
calls% = 0
function boss@()
  calls% = calls% + 1
  return e@
endfunction
boss@().x = 70
boss@().x += 7
assert_eq(boss@().x, 77, "a call's record")
assert_int(calls%, 3, "each statement called it once")
(b@).x = 66
assert_eq((b@).x, 66, "in parentheses")

rem ---- as a condition ----
if e@.alive? then assert_true(true, "a bool field is a condition")
b@.alive? = false
hits = 0
if e@.alive? and not b@.alive? then hits = 1
assert_eq(hits, 1, "and it combines")

rem ---- SWAP ----
swap e@.x, b@.x
assert_eq(e@.x * 1000 + b@.x, 66077, "two fields")
z = 5
swap z, b@.pos@.x
assert_eq(z * 10 + b@.pos@.x, 5, "a variable and a deep field")
swap e@.shots@[1], b@.target@
assert_eq(b@.target@.x, 8, "an element and a field")

rem ---- a number's dot is still a number's ----
assert_eq(e@.x + 10.5, 76.5, "76.5 = 66 + 10.5")
assert_eq(0.5 + 1.0e1, 10.5, "and with an exponent")

rem ---- copy and free ----
c@ = record_copy@(e@)
c@.x = 1
c@.pos@.x = 55
assert_eq(e@.x, 66, "a copy has its own fields")
assert_eq(e@.pos@.x, 55, "and the same record inside")
assert_eq(record_free(c@), 1, "freed")

rem ---- a field takes what a variable of its name takes ----
e@.lives% = 7.6
assert_int(e@.lives%, 8, "int% rounds as an int% variable does")
m$ = "no error"
on error goto bad
e@.x = "no"
on error goto 0
assert_eq(m$, "cannot store string into number field 'x'", "a string in a number")
m$ = "no error"
on error goto bad
e@.name$ = 5
on error goto 0
assert_eq(m$, "cannot store int into string field 'name$'", "a number in a string")
m$ = "no error"
on error goto bad
z = c@.x
on error goto 0
assert_eq(m$, "'.x' needs a record, and this handle names nothing: it was freed", "freed")
m$ = "no error"
on error goto bad
none@ = 0
z = none@.x
on error goto 0
assert_eq(m$, "'.x' needs a record, and this handle is 0: nothing was put in it", "never set")
m$ = "no error"
on error goto bad
z = p@.speed
on error goto 0
assert_eq(m$, "record 'Point' has no field 'speed'", "another type's field, read")
m$ = "no error"
on error goto bad
p@.speed = 1
on error goto 0
assert_eq(m$, "record 'Point' has no field 'speed'", "and written")
m$ = "no error"
on error goto bad
z = grid@.x
on error goto 0
assert_eq(m$, "'.x' needs a record, and this handle names something else", "an array")
m$ = "no error"
on error goto bad
z = all@[1].shots@.x
on error goto 0
assert_eq(m$, "'.x' needs a record, and this handle names something else", "an array inside")
m$ = "no error"
on error goto bad
q@ = enemy@("text")
on error goto 0
assert_eq(m$, "cannot pass string to number parameter x of Enemy@", "a value given to the constructor")
m$ = "no error"
on error goto bad
swap e@.x, e@.name$
on error goto 0
assert_true(m$ <> "no error", "two kinds do not swap")
assert_eq(e@.x, 66, "and neither side changed")
assert_eq(e@.name$[1], "a", "neither")

rem ---- a default is an expression of the program ----
x = 41
type counter
  x = 1
  y = x + 1
endtype
k@ = counter@()
assert_eq(k@.y, 42, "x is the variable, not the field")
type node
  value
  child@ = node@(1, pointer@(0))
endtype
n@ = node@()
assert_eq(n@.child@.value, 1, "a type may make one of itself when that ends")

type item
  v, next@
endtype
head@ = pointer@(0)
for i = 1 to 100
  n@ = item@(i, head@)
  head@ = n@
next
sum = 0
n@ = head@
while ishandle?(n@)
  sum += n@.v
  n@ = n@.next@
wend
assert_eq(sum, 5050, "a list, walked to the field nobody filled")
assert_true(head@ <> head@.next@ and head@ = head@, "two handles: the same one or not")
free@ = item@(1)
m@ = pdim@(1)
m@[1] = free@
record_free(free@)
assert_true(not ishandle?(m@[1]), "a freed record in an array names nothing")

rem ---- a type from an included file, used before the include ----
i@ = shape@(6, 7)
assert_eq(i@.w * i@.h, 42, "its constructor and its fields are the program's")
include "include/shape_type.inc"

rem ---- TYPE is still a name ----
type = 5
type += 1
assert_eq(type, 6, "type is a variable where no name follows it")
if 1 = 2 then type or ishandle?(n@)
if 1 = 2 then
  type and ishandle?(n@)
endif
assert_eq(type, 6, "`type and` is an expression, as it was before there were types")

rem ---- a default of the wrong kind says which field ----
type wrong
  one, two$ = 5
endtype
m$ = ""
on error goto bad
w@ = wrong@(1)
on error goto 0
assert_eq(m$, "cannot store int into string field 'two$'", "the field, by its name")
goto done
bad:
m$ = errmsg$()
resume next
done:
