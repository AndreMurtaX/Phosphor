rem Arrays that grow, and FOR EACH. Every expected value is worked out beside it.

function join_n$(a@) local i, r$
  r$ = ""
  for i = 1 to ubound(a@, 1)
    r$ = r$ + str$(a@[i]) + ","
  next
  return r$
endfunction

function join_s$(a@) local s$, r$
  r$ = ""
  for each s$ in a@
    r$ = r$ + s$ + ","
  next
  return r$
endfunction

rem ---- growing and shrinking ----
a@ = dim@()
assert_int(ubound(a@, 1), 0, "an empty array has no element")
assert_int(arraysize(a@), 0, "and no size")
assert_int(ndims(a@), 1, "but it has its dimension")
arr_push@(a@, 10)
arr_push@(arr_push@(a@, 20), 30)
assert_eq(join_n$(a@), "10,20,30,", "push, and push answers the array")
arr_insert@(a@, 1, 5)
arr_insert@(a@, 5, 40)
arr_insert@(a@, 3, 15)
assert_eq(join_n$(a@), "5,10,15,20,30,40,", "insert: first, one past the last, middle")
arr_remove@(a@, 1)
arr_remove@(a@, 5)
arr_remove@(a@, 2)
assert_eq(join_n$(a@), "10,20,30,", "remove: first, last, middle")
arr_push@(a@, 20)
arr_removeitem@(a@, 20)
assert_eq(join_n$(a@), "10,30,20,", "removeitem takes the first equal one")
arr_removeitem@(a@, 99)
assert_int(ubound(a@, 1), 3, "and none is no error")
assert_eq(arr_pop(a@), 20, "pop answers the last")
assert_int(ubound(a@, 1), 2, "and takes it out")
a@[2] += 1
assert_eq(join_n$(a@), "10,31,", "brackets read and write what is left")
arr_clear@(a@)
assert_int(ubound(a@, 1), 0, "clear")
arr_push@(a@, 7)
assert_eq(join_n$(a@), "7,", "and it grows again")

rem a fixed array grows too
f@ = dim@(2)
arr_push@(f@, 3)
assert_eq(join_n$(f@), "0,0,3,", "an array made with a size")

rem ---- strings: the cells move, the text must not be lost or freed twice ----
s@ = sdim@()
for i = 1 to 100
  arr_push@(s@, "item " + str$(i))
next
for i = 1 to 50
  arr_remove@(s@, i)
next
rem removing 1, then 2, ... takes out the odd ones: what is left is 2, 4, ... 100
assert_int(ubound(s@, 1), 50, "fifty left")
good = 0
for i = 1 to 50
  if s@[i] = "item " + str$(i * 2) then good += 1
next
assert_int(good, 50, "and they are the even ones")
arr_insert@(s@, 1, "first")
assert_eq(arr_pop$(s@), "item 100", "pop$")
assert_eq(s@[1] + "|" + s@[2] + "|" + s@[50], "first|item 2|item 98", "both ends after an insertion")
arr_removeitem@(s@, "ITEM 2")
assert_int(ubound(s@, 1), 50, "text is compared exactly")

rem ---- handles: equal when they name the same thing ----
p@ = pdim@()
x@ = dim@(1)
y@ = dim@(1)
arr_push@(p@, x@)
arr_push@(p@, y@)
arr_removeitem@(p@, y@)
assert_int(ubound(p@, 1), 1, "two arrays with the same content are two things")
z@ = arr_pop@(p@)
z@[1] = 42
assert_eq(x@[1], 42, "and what is left, and popped, is the first")

rem ---- for each ----
total = 0
for each n in dim@(3)
  total += 1
next
assert_int(total, 3, "over an expression")
arr_clear@(a@)
for i = 1 to 6
  arr_push@(a@, i)
next
seen = 0
for each n in a@
  seen += n
  if n mod 2 = 0 then arr_removeitem@(a@, n)
  if n = 1 then arr_push@(a@, 1000)
next
assert_eq(seen, 21, "the items there were when it began: 1+2+3+4+5+6")
assert_eq(join_n$(a@), "1,3,5,1000,", "while the array changed")

total = 0
for each n in a@
  if n = 3 then continue
  if n = 1000 then break
  total += n
next
assert_eq(total, 6, "continue skips 3, break stops at 1000: 1 + 5")

l@ = strings@()
strings_add(l@, "one")
strings_add(l@, "")
strings_add(l@, "three")
r$ = ""
for each t$ in l@
  r$ = r$ + "[" + t$ + "]"
next
assert_eq(r$, "[one][][three]", "a string list, an empty line included")

d@ = dict@()
dict_set@(d@, "b", 2)
dict_set@(d@, "a", 1)
r$ = ""
for each k$ in d@
  r$ = r$ + k$ + "=" + str$(dict_get(d@, k$)) + ";"
  dict_remove(d@, k$)
next
assert_eq(r$, "b=2;a=1;", "a dictionary's keys, in its own order, removed on the way")

g@ = dim@(2, 2)
g@[1, 1] = 1
g@[1, 2] = 2
g@[2, 1] = 3
g@[2, 2] = 4
r$ = ""
for each n in g@
  r$ = r$ + str$(n)
next
assert_eq(r$, "1234", "two dimensions: a row, then the next row")

rem left by return, by goto and nested, inside a function that calls itself
function find(a@, what) local n, i
  i = 0
  for each n in a@
    i += 1
    if n = what then return i
  next
  return 0
endfunction
assert_eq(find(a@, 5), 3, "return from inside")
assert_eq(find(a@, 6), 0, "and not found")

function depth$(n) local v, r$
  r$ = ""
  for each v in dim@(2)
    if n > 0 then r$ = r$ + "(" + depth$(n - 1) + ")" else r$ = r$ + "."
  next
  return r$
endfunction
assert_eq(depth$(2), "((..)(..))((..)(..))", "each activation walks its own")

total = 0
for each n in a@
  for each m in a@
    total += 1
    if total = 6 then goto out
  next
next
out:
assert_eq(total, 6, "goto out of two of them")

total = 0
for each n in dim@()
  total += 1
next
assert_eq(total, 0, "nothing in it, no pass")

rem each and in are words only there
each = 2
in = 3
for each = 1 to 3
next
assert_eq(each + in, 7, "variables called each and in")
for each in in a@
  total = in
next
assert_eq(total, 1000, "even as the loop's own variable")

rem ---- what is refused, and the array is then as it was ----
bad = 0
rem ---- a program's own functions are its own ----
rem These were the names FOR EACH called, and a program's function is found first.
function each_count(t$)
  return 1
endfunction
function each_item(a@, i)
  return 42
endfunction
function each_items$(a@)
  return "mine"
endfunction
u@ = dim@()
arr_push@(arr_push@(u@, 7), 8)
walked$ = ""
for each v in u@
  walked$ += str$(v)
next
assert_eq(walked$, "78", "for each walks the array whatever the program defines")

a@ = dim@()
g@ = dim@(2, 2)
on error goto caught
arr_push@(a@, "text")
arr_push@(g@, 1)
arr_remove@(a@, 1)
arr_insert@(a@, 2, 1)
n = arr_pop(a@)
t$ = arr_pop$(a@)
arr_removeitem@(a@, "text")
for each n in 5
  bad = 1000
next
for each n in s@
  bad = 2000
next
on error goto 0
assert_eq(bad, 9, "nine refusals")
assert_int(ubound(a@, 1), 0, "nothing was added")
assert_int(arraysize(g@), 4, "nor to the other")
end

caught:
  bad += 1
  resume next
