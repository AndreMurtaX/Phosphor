' ---------------------------------------------------------------
' ARRAYS OF EVERY KIND: idim@ holds int%, bdim@ holds bool?, and all
' five constructors take one to three sizes.
'
' What an element takes is what a variable of the same suffix takes, so
' the expected value of each store is read from such a variable, made
' in the same case, and never written down from a run. Each trap is
' disarmed before its checks (see 49_on_error.bas).
' ---------------------------------------------------------------

BIG = 1e300

test_case("array kinds/an integer array keeps what i% keeps")
i@ = idim@(3)
assert_int(i@[1], 0, "it begins at 0")
for each v in list@()
  i% = v
  i@[2] = v
  assert_int(i@[2], i%, "stored as i% stores " + str$(v))
next
i@[3] = 9007199254740993
i@[3] += 1
assert_eq(str$(i@[3]), "9007199254740994", "past 2^53 it is exact")
assert_eq(arraytypename$(i@), "integer", "its name")
assert_int(arraytype(i@), 3, "its number")
assert_eq(str$(iarr_get%(iarr_set@(i@, 1, 2.6), 1)), "3", "the typed pair")

test_case("array kinds/an integer array refuses what i% refuses")
want = 0
code = 0
msg$ = ""
i@[1] = 5
on error goto h1
i% = BIG
want = code
code = 0
i@[1] = BIG
on error goto 0
assert_true(want <> 0, "i% refuses it")
assert_eq(code, want, "and the element does, with the same code")
assert_true(instr(msg$, "integer array") > 0, "the message says which array")
assert_int(i@[1], 5, "and nothing was written")
code = 0
on error goto h1
i@[1] = "x"
on error goto 0
assert_eq(code, 3, "a text is a type mismatch")
code = 0
on error goto h1
i@[1] = true
on error goto 0
assert_eq(code, 3, "and so is a boolean")
goto h1_done
h1:
  code = err()
  msg$ = errmsg$()
  resume next
h1_done:

test_case("array kinds/a boolean array holds booleans, and is a condition")
b@ = bdim@(2, 3)
assert_true(not b@[2, 3], "it begins at false")
b@[2, 3] = 4 > 3
n = 0
if b@[2, 3] then n += 1
if b@[1, 1] then n += 10
if not b@[1, 1] and b@[2, 3] then n += 100
if (b@[2, 3]) then n += 1000
assert_eq(n, 1101, "in if, with not and and, and in brackets")
n = 0
while not b@[1, 2]
  n += 1
  b@[1, 2] = n = 4
end while
assert_eq(n, 4, "in while")
n = 0
repeat
  n += 1
  b@[1, 3] = n = 3
until b@[1, 3]
assert_eq(n, 3, "in until")
assert_eq(arraytypename$(b@), "boolean", "its name")
assert_int(arraytype(b@), 4, "its number")
assert_true(barr_get?(barr_set@(b@, 1, 1, true), 1, 1), "the typed pair")

type door
  open@ = bdim@(2)
end type
d@ = door@()
d@.open@[2] = true
n = 0
if d@.open@[2] then n += 1
if d@.open@[1] then n += 10
assert_eq(n, 1, "an element of a field")

test_case("array kinds/a boolean array takes nothing else, nor do the others take one")
code = 0
on error goto h2
b@[1, 1] = 1
on error goto 0
assert_eq(code, 3, "a number is refused")
assert_true(b@[1, 1], "and nothing was written")
assert_true(instr(msg$, "boolean array") > 0, "the message says which array")
t = 0
for each a@ in kinds@()
  if arraytype(a@) = 4 then continue
  code = 0
  on error goto h2
  a@[1] = true
  on error goto 0
  assert_eq(code, 3, arraytypename$(a@) + " refuses a boolean")
  t += 1
next
assert_eq(t, 4, "the four others were asked")
goto h2_done
h2:
  code = err()
  msg$ = errmsg$()
  resume next
h2_done:

test_case("array kinds/an element that is no boolean is refused as a condition")
a@ = dim@(1)
i@ = idim@(1)
s@ = sdim@(1)
n = 0
code = 0
msg$ = ""
on error goto h3
if a@[1] then n = 1
on error goto 0
assert_eq(code, 3, "a number is a type mismatch")
assert_true(instr(msg$, "got number") > 0, "the message says what it was")
code = 0
on error goto h3
if i@[1] then n = 1
on error goto 0
assert_eq(code, 3, "an int% too")
code = 0
on error goto h3
if s@[1] then n = 1
on error goto 0
assert_eq(code, 3, "a text too")
assert_eq(n, 0, "and no branch was taken")
goto h3_done
h3:
  code = err()
  msg$ = errmsg$()
  resume next
h3_done:

test_case("array kinds/every kind has one, two and three dimensions")
s@ = sdim@(2, 3)
s@[2, 3] = "corner"
s@[1, 3] = "edge"
assert_eq(s@[2, 3] + s@[1, 3] + s@[2, 2], "corneredge", "texts in two")
s@ = sdim@(2, 3, 4)
s@[2, 3, 4] = "deep"
assert_eq(sarr_get$(s@, 2, 3, 4), "deep", "texts in three")
sarr_set@(sarr_set@(s@, 1, 1, 1, "first"), 2, 1, 1, "half")
assert_eq(s@[1, 1, 1] + s@[2, 1, 1], "firsthalf", "and written by name")
p@ = pdim@(2, 2)
p@[1, 2] = s@
assert_true(p@[1, 2] = s@, "handles in two")
assert_true(not ishandle?(p@[2, 2]), "an empty one is the handle 0")
p@ = pdim@(2, 2, 2)
parr_set@(p@, 2, 1, 2, s@)
assert_true(parr_get@(p@, 2, 1, 2) = s@, "handles in three")
i@ = idim@(2, 2, 2)
i@[2, 2, 2] = 8
assert_int(iarr_get%(i@, 2, 2, 2), 8, "integers in three")
b@ = bdim@(2, 2, 2)
b@[2, 1, 2] = true
assert_true(barr_get?(b@, 2, 1, 2), "booleans in three")
assert_eq(ndims(b@) * 1000 + arraysize(b@), 3008, "the shape is what was asked")

test_case("array kinds/the typed names take one, two and three indices")
s@ = sarr_set@(sdim@(2, 2), 2, 1, "two")
assert_eq(sarr_get$(s@, 2, 1), "two", "texts in two")
p@ = parr_set@(pdim@(2, 2), 2, 1, s@)
assert_true(parr_get@(p@, 2, 1) = s@, "handles in two")
i@ = iarr_set@(idim@(2, 2), 2, 1, 7)
assert_int(iarr_get%(i@, 2, 1), 7, "integers in two")
i@ = iarr_set@(idim@(2, 2, 2), 2, 1, 2, 9)
assert_int(iarr_get%(i@, 2, 1, 2), 9, "integers in three")
b@ = barr_set@(bdim@(2), 2, true)
assert_true(barr_get?(b@, 2), "booleans in one")
b@ = barr_set@(bdim@(2, 2, 2), 2, 1, 2, true)
assert_true(barr_get?(b@, 2, 1, 2), "booleans in three")

test_case("array kinds/lists of the new kinds grow and shrink")
i@ = idim@()
arr_push@(arr_push@(arr_push@(i@, 1.6), 3), 4)
arr_insert@(i@, 1, 9)
' 9 2 3 4
assert_int(i@[2], 2, "pushed as i% stores")
arr_removeitem@(i@, 2.5)
assert_eq(ubound(i@, 1), 4, "2.5 is in no integer array, though it would be stored as 3")
arr_removeitem@(i@, 3)
arr_removeitem@(i@, BIG)
assert_eq(ubound(i@, 1), 3, "and 3 was")
assert_eq(str$(arr_pop%(i@)), "4", "the last one")
b@ = bdim@()
arr_push@(arr_push@(arr_push@(b@, false), true), false)
arr_insert@(b@, 1, true)
' true false true false
arr_removeitem@(b@, false)
' true true false
assert_true(b@[1] and b@[2] and not b@[3], "booleans inserted and removed")
assert_true(not arr_pop?(b@), "the last one")
assert_true(arr_pop?(b@), "and the one before")
code = 0
msg$ = ""
on error goto h4
n = arr_pop(b@)
on error goto 0
assert_eq(code, 3, "the wrong arr_pop is refused")
assert_true(instr(msg$, "arr_pop?") > 0, "and says the right one")
code = 0
on error goto h4
arr_pop%(bdim@())
on error goto 0
assert_eq(code, 3, "an empty one of another kind too")
goto h4_done
h4:
  code = err()
  msg$ = errmsg$()
  resume next
h4_done:

test_case("array kinds/arr_fill@ fills every shape")
s@ = arr_fill@(sdim@(3, 3), "-")
s@[2, 2] = "X"
t$ = ""
for each c$ in s@
  t$ += c$
next
assert_eq(t$, "----X----", "nine texts, one of them changed after")
n = 0
for each v% in arr_fill@(idim@(2, 2, 2), 2.6)
  n += v%
next
assert_eq(n, 24, "eight times 3")
n = 0
for each v? in arr_fill@(bdim@(5), true)
  if v? then n += 1
next
assert_eq(n, 5, "five times true")
assert_eq(narr_get(arr_fill@(dim@(2), 2.5), 2), 2.5, "a number is kept")
p@ = arr_fill@(pdim@(2), s@)
assert_true(p@[1] = p@[2] and p@[1] = s@, "handles name the same thing")
assert_eq(ubound(arr_fill@(dim@(), 7), 1), 0, "an empty list stays empty")
' In a list that grew and shrank, the elements there are are filled.
a@ = dim@()
for i = 1 to 20
  arr_push@(a@, i)
next
arr_pop(a@)
arr_push@(arr_fill@(a@, 1), 5)
n = 0
for each v in a@
  n += v
next
assert_eq(n, 24, "nineteen times 1, and 5")
code = 0
on error goto h5
arr_fill@(a@, "x")
on error goto 0
assert_eq(code, 3, "another kind is refused")
assert_eq(a@[1], 1, "and nothing was written")
goto h5_done
h5:
  code = err()
  resume next
h5_done:

test_case("array kinds/for each gives each kind as it is")
b@ = bdim@(3)
b@[2] = true
t$ = ""
for each v? in b@
  if v? then t$ += "T" else t$ += "f"
next
assert_eq(t$, "fTf", "booleans, in order")
i@ = idim@(2)
i@[1] = 9007199254740993
for each v% in i@
  t$ += "," + str$(v%)
next
assert_eq(t$, "fTf,9007199254740993,0", "integers, exact")

test_case("array kinds/swap is all or nothing between an integer array and a numeric one")
i@ = idim@(2)
a@ = dim@(2, 2)
i@[1] = 5
a@[2, 1] = 2.6
swap i@[1], a@[2, 1]
assert_int(i@[1], 3, "stored as i% stores")
assert_eq(a@[2, 1], 5, "and the other")
' Both ways round: the store that fails is once the first and once the second.
for way = 1 to 2
  i@[1] = 5
  a@[2, 1] = BIG
  code = 0
  on error goto h6
  if way = 1 then swap i@[1], a@[2, 1] else swap a@[2, 1], i@[1]
  on error goto 0
  assert_true(code <> 0, "refused")
  assert_int(i@[1], 5, "the integer is as it was")
  assert_eq(a@[2, 1], BIG, "and the number too")
next
type cell
  v = 0
end type
c@ = cell@()
for way = 1 to 2
  c@.v = BIG
  code = 0
  on error goto h6
  if way = 1 then swap c@.v, i@[1] else swap i@[1], c@.v
  on error goto 0
  assert_true(code <> 0, "a field, refused")
  assert_int(i@[1], 5, "the integer is as it was, beside a field")
  assert_eq(c@.v, BIG, "and the field too")
next
c@.v = 7
swap c@.v, i@[1]
assert_eq(c@.v * 10 + i@[1], 57, "a field and an element change places")
b@ = bdim@(2)
b@[1] = true
swap b@[1], b@[2]
assert_true(b@[2] and not b@[1], "booleans")
q? = true
swap q?, b@[1]
assert_true(b@[1] and not q?, "and a variable with one")
goto h6_done
h6:
  code = err()
  resume next
h6_done:

test_case("array kinds/swap exchanges what it read, whatever the second index does")
a@ = dim@(2)
a@[1] = 1
a@[2] = 2
swap a@[1], a@[spoil(2)]
assert_eq(a@[1] * 10 + a@[2], 21, "the values are those read, not those left by the index")
c@ = cell@()
c@.v = 7
i@[1] = 1
code = 0
on error goto h7
swap c@.v, i@[lose(1)]
on error goto 0
assert_true(code <> 0, "the record is gone")
assert_int(i@[1], 1, "and the element is as it was")
goto h7_done
h7:
  code = err()
  resume next
h7_done:

function spoil(k)
  a@[1] = 100
  return k
end function

function lose(k)
  record_free(c@)
  return k
end function

function list@() local l@ = dim@()
  arr_push@(arr_push@(arr_push@(arr_push@(l@, 2.5), 2.7), -2.7), 3.5)
  arr_push@(arr_push@(arr_push@(l@, 0.4), -9007199254740992), 42)
  return l@
end function

function kinds@() local l@ = pdim@()
  arr_push@(arr_push@(arr_push@(l@, dim@(1)), sdim@(1)), pdim@(1))
  arr_push@(arr_push@(l@, idim@(1)), bdim@(1))
  return l@
end function
