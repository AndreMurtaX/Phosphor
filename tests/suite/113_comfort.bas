rem Stage 0, first part: a boolean is a condition, a line break inside ( ) and
rem [ ] is a space, and `sub`. Expected values are written from the rules in
rem docs/superpowers/specs/2026-12-28-language-comfort-design.md.

rem ---- a boolean is a condition ----
yes? = true
no? = false
n = 0
if yes? then n += 1
if no? then n += 10
if not no? then n += 100
if yes? and not no? then n += 1000
if (yes?) then n += 10000
if true then n += 100000
if false then n += 1000000
assert_int(n, 111101, "names, not, and, parentheses, literals")

function big?(v)
  return v > 10
endfunction
n = 0
if big?(11) then n += 1
if big?(10) then n += 10
if big?(11) or big?(1) then n += 100
assert_int(n, 101, "a call whose name ends in ?")


n = 0
while true
  n += 1
  if n = 3 then break
endwhile
assert_int(n, 3, "while true, left by break")
repeat
  n += 1
  done? = n >= 7
until done?
assert_int(n, 7, "until, with a boolean")
do while not big?(n)
  n += 1
loop
assert_int(n, 11, "do while, with a call")

rem ---- a line break inside ( ) and [ ] ----
function sum3(a, b, c)
  return a + b + c
endfunction
assert_int(sum3(1,      rem a comment ends at its own line
                20,     ' and so does this one

                300), 321, "a call over several lines")
n = (1 +
     2) * 3
assert_int(n, 9, "an expression in parentheses")
m@ = dim@(2,
          2)
m@[1,
   2] = 9
m@[1, 2] += (1 +
             1)
assert_int(m@[
  1, 2
], 11, "an element, read and written")
if 1 = 2 then n = sum3(1,
                       1, 1) else n = 77
assert_int(n, 77, "else is still on the IF's own line")
j@ = {
  "list": [1,
           2, (3 +
               4)]
}
assert_int(json_len(json_get@(j@, "list")), 3, "inside a JSON literal")
assert_int(json_itemn(json_get@(j@, "list"), 3), 7, "and its last item")

rem ---- sub ----
total = 0
sub add(a, b) local both
  if a < 0 then return
  both = a + b
  total += both
endsub
add(1, 2)
add(-1, 50)
later(4)
assert_int(total, 7, "a sub, its early return, and one written further down")
sub later(n)
  if n > 1 then later(n - 1)
  total += 1
end sub

rem sub, endsub are words only where they mean something
sub = 4
endsub = 5
assert_int(sub + endsub, 9, "variables called sub and endsub")
n = 1
goto sub
n = 2
sub:
assert_int(n, 1, "a label called sub")
