# Phosphor BASIC — language reference

A quick, didactic guide to writing programs in Phosphor BASIC. Every code block
below was run through `bin/phosphor.exe`; the comment or line after each shows the
real output.

> Phosphor is a modern BASIC built on Free Pascal — a spiritual successor to
> Plan9Basic, not a port of it. Where it made sense to be clearer or stricter than
> the old dialect, Phosphor is: indices start at **1** everywhere, a value type is
> written into every name with a one-character suffix, and a condition must be an
> honest comparison, never a bare number. The result reads like classic BASIC but
> catches more of your mistakes at compile time.

---

## Your first program

Put this in `hello.bas`:

```basic
println "Hello, Phosphor!"
```

Build the console host once, then run the file:

```powershell
scripts\build.ps1            # produces bin\phosphor.exe
bin\phosphor.exe hello.bas
```

```
Hello, Phosphor!
```

`phosphor.exe <file.bas>` runs a program; `phosphor.exe` alone opens an interactive
REPL where variables and functions persist from line to line, and a multi-line
block (an `if`, a loop, a `function`, a `sub`, a `type`) waits for its terminator
before running — as does an open `(` or `[`, and a **multi-line JSON literal**. The prompt changes to
`     ...>` while something is open, and two shapes of that are worth knowing:

- A line of a literal may end after a bracket, a brace, a comma, a key, a `:` or a
  whole value, and the prompt waits for the rest: `a@ = {`, then `"k"`, then `: 1}`
  is one statement. *(A line could not end between a key and its `:` until
  2026-12-30.)*
- **An open literal absorbs the line that finally breaks it.** Almost any token
  can start an element, so the prompt keeps waiting until something can only be
  wrong: `a@ = [` then `next` then `println "hi"` reports *'[' on line 1 without a
  matching ']'* and the
  `println` is part of the rejected literal rather than a statement of its own.
  An open block loses less — its terminator keyword is a much narrower target.
  Either way the prompt recovers on the very next line.

You can also `phosphor compile file.bas out.pbc` (bytecode) or
`phosphor compile [--check] file.bas app.pbc` followed by `phosphor pack app.pbc app.exe`
(a standalone executable — `pack` takes compiled bytecode, not source). It makes one for
the system it runs on: `app.exe` on Windows, `app` on Linux and macOS, or `App.app` on macOS for
an application the Finder opens. The `.pbc` is the same everywhere, so pack it once on each.

---

## Program structure & comments

A program is a list of statements, one per line. There is no boilerplate — the
first line is already running. A comment begins with an
apostrophe and runs to the end of the line, on a line of its own or after a
statement. The classic word `rem` does the same and is accepted everywhere:

```basic
' a whole-line comment
' another whole-line comment
x = 21 * 2        ' a trailing comment
println x
```

```
42
```

A `:` puts several statements on one line. A `:` with no statement after it is an
*empty statement*, as in classic BASIC, and is accepted wherever a statement may
begin — after a line number or a label, at the start or end of a line, twice in a
row, inside a block or a one-line `if`:

```basic
x = 1 : : y = 2
10 : println "after a line number"
again: : println "after a label"
```

**A line break inside `( )` or `[ ]` is a space**, so a long call can take several
lines, comments included. A bracket nobody closes is reported on the line that opened
it. Anywhere else, but in a `{ }` JSON literal, a statement ends with its line.
*(Since 2026-12-28.)*

```basic
function area(w, h)
  return w * h
end function

println area(12,      ' the width
             5)       ' the height
```

```
60
```

An explicit `end` stops the program early (handy before a block of subroutines or
functions — see below). It ends the *program*, not the routine that says it: a
host that has called into the script gets no return value from that call and can
make no further ones until it prepares the script again. Ending only a routine is
what `return` is for.

---

## Data types & the suffix convention

Phosphor has **five value types, and the type is part of the name**: the last
character of a variable name is its type suffix. Names are case-insensitive
(`Score` and `score` are the same variable). The suffix decides what the name may
hold: an assignment coerces the value to it or refuses, and a `const` declaration
asks the same question at the same moment (see *Variables & CONST*).

| Suffix | Type | Example | Notes |
|--------|------|---------|-------|
| *(none)* | number | `price = 19.99` | double-precision float |
| `%` | integer | `count% = 42` | whole numbers |
| `$` | string | `name$ = "Ada"` | text |
| `?` | boolean | `ready? = 3 > 2` | prints as `true` / `false` |
| `@` | handle | `list@ = dim@(3)` | arrays, dicts, files, JSON… |

```basic
count% = 42          ' % integer
price  = 19.99       '   number (Double)
name$  = "Ada"       ' $ string
ready? = 3 > 2       ' ? boolean
println count%; " "; price; " "; name$; " "; ready?
```

```
42 19.99 Ada true
```

> `#` is **not** a type suffix — no variable is declared with one. It *is* a token:
a **file number** in the classic I/O statements (`open … as #1`, `print #1`,
`input #1`, `close #1`), which names a channel rather than holding a value. File
> work is done through handle functions (see *Files*).

### Number text

One reader turns decimal text into a number everywhere the language does it: a
numeric **literal** in source, **`val`** and **`isnumeric`**, a numeric
**`input` / `input #` field**, and **JSON** — a number in a document
`json_parse@` reads, and a string member `json_getn`, `json_itemn`, `json_pathn`
or `json_value` reads as a number ([json.md](libraries/json.md)). So they all
accept the same text and all give the same answer for it. (The JSON parser's grammar
decides what a number in a *document* may look like — a `+` in front is not
JSON — and this reader decides its value.)

**The grammar.** An optional sign, then digits with an optional `.` and more
digits — at least one digit in all — then an optional exponent: `e` or `E`, an
optional sign, and at least one digit.

```
[+|-] ( digits [ . [digits] ] | . digits ) [ (e|E) [+|-] digits ]
```

So `5.`, `.5`, `+5`, `1E+05` and `007` are numbers, and `.`, `e5`, `1e`, `1,5`,
`0x10`, `inf` and `nan` are not. There is no length limit, on the digits or on
the exponent, and a NUL byte anywhere makes the text **not** a number. A literal
in source is the same text with no sign (a `-` in front is the operator) and,
because a token cannot start with `.`, a digit first and a digit after any `.`.
`val` and `isnumeric` first trim spaces, tabs, CR, LF, VT and FF from both ends
— the bytes `isspace` calls whitespace, and nothing else.

**The value is the nearest Double, correctly rounded** — IEEE 754 round-half-to-
even, the same answer Python's `float` and C's `strtod` give, on every
operating system. `1e126`, `57311.8821011` and `6.20035e28` each read as the
Double nearest them; until 2026-10-09 the reader was the compiler library's,
which was one step off for those and for about 7 random literals in 20 000, and
which refused any number text longer than 255 characters. Text written out to
hundreds of digits is rounded exactly too: `1.00000000000000011102230246251565404236316680908203125`
is the exact midpoint between `1` and the next Double, so it reads as `1` (the
even one), and the same digits followed by a `1` three hundred places further
out read as the next Double up.

A **plain integer** — no `.`, no exponent — that fits a 64-bit integer is read
as an `int%`, exactly, even past `2^53` where a Double would round. `-0` (and
`-0.0`) is a Double negative zero.

**Out of range.** A value below half the smallest positive Double (about
`2.47e-324`) is zero, with its sign; anything between reaches the subnormals,
correctly rounded. A value at or past the midpoint above the largest Double
(`1.7976931348623157e308`) has no Double, and each door says so in its own
words: a literal is a compile error (`the number 1e999 is out of range`),
`val` faults (`val has no finite result`), `isnumeric` answers `0`, an
`input` field is refused (`"1e999" is out of range`), `json_parse@` refuses the
document (`the number at [1] is out of range`), and a JSON reader coercing a
string reads it as `0`, as it reads any string `isnumeric` does not approve —
those readers never raise. Until 2026-10-09 JSON read numbers with the compiler
library's routine, with the defects above, and raised on the strings `"nan"`,
`"inf"` and `"1e999"`.

---

## Variables & CONST

Assignment is just `name = value`; the optional keyword `let` is accepted. A
`const` gives a name to a fixed number or string; assigning to a constant is a
compile-time error, so a value you never meant to change can't be changed by
accident. The literal has to fit the name's suffix, exactly as an assignment
does: `const i% = 1.5` binds 2, and `const s$ = 5` is refused at the declaration
rather than at the first line that uses it. A `?` or `@` name can never be a
constant, because no literal produces a boolean or a handle.

```basic
const MAXLIVES = 3
const GREETING$ = "Hi"
let score = MAXLIVES * 10
println GREETING$; ", score = "; score
```

```
Hi, score = 30
```

A constant is declared once, above the lines that use it, and may belong to one routine
only. [CONST in detail](#const-in-detail) has every rule, every message, and a table for
who comes from another BASIC.

### SWAP

`swap a, b` exchanges two values. Each side is a variable or an array element
(`a@[i]`, `grid@[r, c]`); an element's handle and indices are evaluated once. Each
side receives the other's value by the rule an assignment uses -- coerced to its
suffix, or refused -- so `swap x, n%` with `x = 2.5` leaves `n%` holding what
`n% = 2.5` holds.

**A swap is all-or-nothing.** Every store is checked before either is done: if one
would be refused -- `swap s$, x` (a type mismatch), `swap x, n%` with `x = 1e300`
(too large for an int%), an index out of range -- the statement fails with that
error and **both values are as they were**, including under `on error goto ...
resume next`.

```basic
a = 1
b = 2
swap a, b
println a; " "; b
names@ = sdim@(2)
names@[1] = "Ada"
names@[2] = "Alan"
swap names@[1], names@[2]
println names@[1]
```

```
2 1
Alan
```

---

## Operators

Arithmetic, with two divisions worth remembering:

| Operator | Meaning | Example → result |
|----------|---------|------------------|
| `+ - *` | add / subtract / multiply | `6 * 7` → `42` |
| `/` | **real** division (always float) | `7 / 2` → `3.5` |
| `\` | **integer** division | `7 \ 2` → `3` |
| `^` | power (always float) | `2 ^ 8` → `256` |
| `mod` | remainder — the sign of the left operand, always smaller in magnitude than the right | `17 mod 5` → `2` |
| `and or not` | logic | `not (5 < 3)` → `true` |
| `= <> < > <= >=` | comparison | `2 >= 2` → `true` |

Integer±*integer stays an integer; the moment a float joins in, the result is a
float. Integer overflow is a catchable error, not silent wraparound. `mod` with a
float operand answers the exact IEEE remainder, computed without ever forming a
quotient: `1e16 mod 3` is `1`, and `1e200 mod 1e-200` answers
`4.18199169208316E-201` rather than overflowing on a quotient nobody asked for.

Compound assignment works too: `+= -= *= /=` for numbers, and `+=` to append to a
string. The operator and `=` must be adjacent (`x += 1`, not `x + = 1`).

```basic
println 7 / 2        ' real division  -> 3.5
println 7 \ 2        ' integer division -> 3
println 2 ^ 8        ' power -> 256
println 17 mod 5     ' remainder -> 2
ok? = (2 > 1) and not (5 < 3)
if ok? = true then println "logic works"
```

```
3.5
3
256
2
logic works
```

---

## Control flow

### IF / ELSEIF / ELSE

A one-line form (`if cond then statement`) and a block form terminated by `end if`
(`endif` in one word also works). `elseif` chains extra tests, and `else if` in
two words is the same chain — not a nested `if` needing a second `end if`.

```basic
score = 72
if score >= 90 then
  println "A"
elseif score >= 60 then
  println "pass"
else
  println "retry"
end if
```

```
pass
```

The one-line form governs **the rest of the line**: `if c then a : b` runs neither
`a` nor `b` when `c` is false. An `else` on the same line ends the `then` branch,
including a statement whose operand is optional — a bare `println`, a `print`
ending in `;`, a bare `close` or `return`:

```basic
for i = 1 to 2
  if i = 1 then println else println "second pass"
next
```

Only on that line. A `then` branch that opens a block — `if c then for i = 1 to 3`
— runs on to later lines, and there `else` is an ordinary name again, as it is
everywhere outside an `if`. Until 2026-10-07 it ended a statement on every line of
such a block, so `println else` there printed a blank line and ran the next
statement as an else arm.

```

second pass
```

> **A condition is a comparison, a logical expression or a boolean.** A boolean is
> `true`, `false`, a name or call that ends in `?`, or an element of an
> [array of booleans](#arrays): `if ready? then`, `while not found?`,
> `if seen@[x, y] then`. A number or a string alone is rejected: `if x then` raises *"a
> bare value is not a condition"*, because it is far more often `if x = 1 then` cut
> short. *(Booleans alone since 2026-12-28, elements since 2026-12-30.)*

### Loops

Phosphor has a pre-test loop, a post-test loop, a counted loop, and one over the items
of a container. `while` ends
with `end while`; `endwhile` and `wend` are accepted too. `for`
ends with `next`, `do while` with `loop`, and `repeat` with `until` — those three
have no form with the word `end`.

```basic
' pre-test: while
i = 0
while i < 3
  i += 1
end while
println "while -> "; i

' post-test: repeat runs at least once
j = 0
repeat
  j += 1
until j >= 4
println "repeat -> "; j

' counted, with a step
total = 0
for n = 10 to 1 step -2
  total += n
next
println "for -> "; total

' over the items of a container
names@ = sdim@()
arr_push@(arr_push@(names@, "Ada"), "Alan")
for each who$ in names@
  println "for each -> "; who$
next
```

```
while -> 3
repeat -> 4
for -> 30
for each -> Ada
for each -> Alan
```

Notes:
- `while … end while` (or `endwhile`, or `wend`) is the pre-test loop; `do while <cond> … loop`
  is an equivalent spelling.
- `repeat … until <cond>` is the post-test loop (the body always runs once). There
  is **no** `do … loop until` form.
- `for … to … [step …] … next` — `next` is bare, with no loop variable after it.
- `for each x in c@ … next` walks an array (its elements), a string list (its lines) or
  a dictionary (its keys, so the variable is a `$` one). It walks the items there were
  when it began: the body can add to `c@` or remove from it. The items are copied for
  that, at 16 bytes each plus the text of strings, and the copy goes when the loop does,
  however it is left. *(Since 2026-12-28.)*
- `step` takes any numeric expression. It is evaluated once, before the first pass,
  as the bound is; a negative step counts down, and a step of zero never ends.
- Inside any loop, `break` exits and `continue` skips to the next iteration.

### SELECT CASE

Matches a value against cases; `case else` catches the rest. Works on numbers and
on strings, and ends with `end select` or `endselect`. **Each `case`
takes its own line** — the label is not a statement, so `case 1 : println "x"` is
a syntax error; put the body on the line below. **And each takes one value**:
`case "s", "sim"` and `case 1 to 5` are syntax errors. For several values or a range,
write `if a$ = "s" or a$ = "sim" then ... elseif ...`.

```basic
cmd$ = "help"
select case cmd$
  case "help"
    println "showing help"
  case "quit"
    println "goodbye"
  case else
    println "unknown command"
end select
```

```
showing help
```

### GOSUB / GOTO and labels

A label is a name followed by `:` (or a leading line number). `gosub` calls a
subroutine and `return` comes back; `goto` jumps.

```basic
gosub greet
println "back in main"
goto finish

greet:
  println "hello from a subroutine"
  return

finish:
println "done"
```

```
hello from a subroutine
back in main
done
```

**Labels belong to the program — to every point in it where a statement may
begin.** A `name:` written inside an `if`, a loop or a function body is never
recorded, so nothing can jump to it; the compiler says so where it is written
rather than leaving a `goto` somewhere else to report an undefined label. At
program level the opposite holds, and in more places than a line's start: the
label reader runs again after each `:` separator, after a numeric label, and
after another label, so every name before a `:` below is a label —

```basic
retry: println "again"
x = 1 : retry2: println "again"
10 retry3: println "again"
retry4: retry5: println "again"
```

That has a consequence worth knowing: wherever a statement may begin at program
level, a name whose next token is `:` is *always* the label, so a call with its
parentheses left off is read as a label there and stays silent. All three of
`randomize : x = rnd(10)`, `y = 1 : randomize : z = 2` and `10 randomize : x = 1`
define a label called `randomize` and never seed anything. Inside a block, and at
program level whenever the name is *not* followed by `:`, that mistake is refused
(see **A call needs its parentheses** below); these positions are the price of
letting a label share a line, and the compiler has no way to tell the two apart —
they are the same three tokens. A **keyword** is safe there: `close : rem done`
used to become a label called `close` and leave the file open, and words that can
begin a statement are no longer accepted as label names. A registered function
name cannot get the same treatment, because the compiler does not know the
library.

### ON … GOTO / GOSUB

A computed jump: a 1-based selector picks the *N*-th label in the list; a selector
outside the range falls through to the next statement.

```basic
choice = 2
on choice gosub first, second, third
end

first:
  println "one"
  return
second:
  println "two"
  return
third:
  println "three"
  return
```

```
two
```

---

## Functions & LOCAL

Define a function with `function name(parameters) … return value … end function`
(`endfunction` in one word is accepted). The name's suffix is the return type:
`greet$` returns a string, `factorial` returns a number. Recursion is fine, and a
function may be called above the line that declares it.

```basic
function factorial(n) local r
  if n <= 1 then return 1
  r = factorial(n - 1)
  return n * r
end function

function greet$(who$)
  return "hello " + who$
end function

println factorial(5)
println greet$("world")
```

```
120
hello world
```

Names listed after `local` are private to the call. Each begins at `0`, `""` or
`false`, or with [the value it is given](#local-with-a-value), and nothing in it is
kept for the next call. **Any name you use that is neither a parameter nor a `local`
is a global**, so declare your scratch variables as locals unless you mean to share
one with the rest of the program.

Suffixes hold at both ends of a call, by the same rule as an assignment. Each
argument is stored into its parameter as `n% = 2.5` would store it — coerced
(a parameter `n%` given `2.5` holds `2`, as that assignment makes it) or refused at the
call with a type mismatch (`123` for a parameter `a$`), before the body runs. The
value a `return` hands back is stored into the function's name the same way:
`avg%` returning `1.5` answers the `int%` that `k% = 1.5` holds, and a `$`
function returning a number is refused at that `return`. A parameter with no
suffix keeps what it is given, an `int%` or a Double. Until 2026-10-11 neither end
was checked.

**Arguments are copied, and a handle's copy leads to the same object.** Changing a
parameter that holds a number, a string or a boolean changes nothing for the caller.
An array, a record, a dictionary or a list is a handle, so what a routine puts into it
is seen by everybody who has that handle. There is no `BYREF` or `BYVAL` to write. To
answer several values, return a [record](#records-type).

```basic
sub change(n, list@)
  n = 100
  list@[1] = 100
end sub

x = 5
a@ = dim@(3)
change(x, a@)
println x; " "; a@[1]
```

```
5 100
```

### Default values

A parameter may have a default value, for a call that leaves it out. *(Since
2026-12-30.)*

```basic
sub greet(name$, greeting$ = "Hello", times% = 1) local i%
  for i% = 1 to times%
    println greeting$; ", "; name$; "!"
  next
end sub

greet("Ana")
greet("Ana", "Good morning")
greet("Ana", "Hi", 2)
```

```
Hello, Ana!
Good morning, Ana!
Hi, Ana!
Hi, Ana!
```

- **Arguments are left out from the end.** There is no way to skip one in the middle,
  so the parameters that have a default come after those that have none. `sub f(a = 1,
  b)` is refused: *parameter b needs a default value too: a, before it, has one*.
- **A default value is an expression**: a number, a text, `true`, a call, a formula. It
  is worked out **at each call** that leaves the argument out, from left to right, and
  not at all when the argument is given. `function stamp$(at$ = time$())` has the time
  of the call, not the time the program began.
- **It may use the parameters before it**, the constants of the routine's
  [header](#the-header-of-a-routine), and globals. It may not use itself, a parameter after
  it, or a `local` of the routine: *'b' has no value yet here: values are given from left to right*.
- **It is stored as an assignment stores.** `n% = 2.5` gives 2. A number, a text, `true` or
  `false`, written out, that could never be stored is refused before the program runs: *cannot
  store int into string parameter s$*, or, for `n% = 1e300`, *parameter n%: 1E300 is out of
  range for an int% variable*. Any other value, a `[ ]` or `{ }` literal too, is judged at the
  call.

```basic
function area(width, height = width)
  return width * height
end function

base = 5
function tenfold(n = base * 10)
  return n
end function

println area(4); " "; area(4, 2)
println tenfold()
base = 6
println tenfold()
```

```
16 8
50
60
```

**The defaults hold however the routine is called**: by its name,
through [callfunc](libraries/call.md), by a window's event, by `on error call`, or by the
host program. An event that gives a handler one argument can call a handler of two when
the second has a default.

Two routines may share a name when they take different counts of arguments. A routine
with defaults takes several counts, and none of them may belong to another one:

```text
function f(a)
  return a
end function

function f(a, b = 2)
  return a + b
end function
```

```
line 5: 'f' on line 1 can be called with 1 argument already, and so could this one
```

Two routines with one name, the same count and no default values are accepted too, and that is
seldom what was meant: **the first one is always called**, and nothing is said of the second. At
the [prompt](#your-first-program) this means that a routine typed again keeps its old body.

A call with a count that nobody takes says which there are: *greet takes 1 to 3
arguments, and was given 4*. When the library has a function of that name as well, and it does
not take that many either, the message says so: *max takes 1 argument, and was given 5, which the
library's max does not take either*. As every call, it is checked when it is run and not when the
program is compiled; `phosphor compile --check` reports it before that, once for each name, at its
first wrong call.

### LOCAL with a value

A `local` may begin with a value, by the same `=`. *(Since 2026-12-30.)*

```basic
function average(list@) local n = ubound(list@, 1), total = 0, i
  for i = 1 to n
    total += list@[i]
  next
  return total / n
end function

a@ = dim@(4)
for i = 1 to 4 : a@[i] = i * 10 : next
println average(a@)
```

```
25
```

The values are worked out at **every call**, after the parameters have theirs, from left
to right, so each may use the parameters and the locals before it: `local n = 5, half =
n / 2`. A local without a value begins at `0`, `""` or `false`. It is not the `STATIC`
of other BASICs: what must be kept from one call to the next belongs in a global.

**A local's value cannot call its own routine.** It is worked out before any `if` that
could stop, so such a call would never end, and the compiler refuses it:

```text
function average(list@) local n = average(list@), total = 0
  return total / n
end function
```

```
line 1: calling 'average' would call it again, without end: the value of local 'n'
```

It refuses a ring too, in which the header of one routine calls a second whose header
calls the first, also when a [record type](#records-type) stands in between. A default
value is refused only when it would really never end: `function f(a = f())` is, and
`function f(a, b = f(a, 1))` is not, because the call inside gives both arguments.
Recursion in the **body** is never refused, for there an `if` can stop it.

### The header of a routine

The **header** is everything a routine declares: its parameters, its `local`s and its
[constants](#const-in-detail). It can be written on one line, or continue on the lines
below. *(The lines below, and `const`, since 2026-12-30.)*

```basic
function price(amount, count = 1) local gross = amount * count, off
const TAX = 0.2, FREE_FROM = 100

  if gross >= FREE_FROM then off = 10
  return (gross - off) * (1 + TAX)
end function

function price2(amount, count = 1)
' The same, with a line for each part.
local gross = amount * count
local off
const TAX = 0.2
const FREE_FROM = 100

  if gross >= FREE_FROM then off = 10
  return (gross - off) * (1 + TAX)
end function

println price(50); " "; price(50, 2)
println price2(50); " "; price2(50, 2)
```

```
60 108
60 108
```

1. **It ends at the first statement.** Empty lines and comments may stand in between; they
   are not statements. After the first statement, `local` and `const` are refused:
   *'local' belongs in the header of a function or a sub, before its first statement*.
2. **The order is parameters, `local`, `const`.** There may be several lines of each, but
   no `local` after the first `const`: *in the header of a 'function', every 'local' comes
   before the first 'const'*.
3. **A name is declared once in it**, be it as parameter, local or constant: *'a' is
   declared twice in the header of 'f'*.
4. **Its constants are known in all of it**, above their own line too. `local r = PI * 2`
   may stand above `const PI = 3.1415`, and a default value may use `PI` as well.

The grammar, for tools that read Phosphor. Words in quotes are written as they are (in any
mixture of capitals), `[ ]` is optional, `{ }` is repeated or absent, `|` is a choice. `eol`
is the end of a line, with the comment before it, if any.

```text
routine    = "function" name "(" [ parameters ] ")" header body ("end function" | "endfunction")
           | "sub" name "(" [ parameters ] ")" header body ("end sub" | "endsub")
parameters = parameter { "," parameter }      once one has a value, all after it do
parameter  = name [ "=" expression ]

header     = { gap | locals } { gap | consts gap }
gap        = ":" | eol
locals     = "local" local { "," local }
local      = name [ "=" expression ]
consts     = "const" constant { "," constant }
constant   = name "=" [ "+" | "-" ] number  |  name "=" text
```

- **What follows a value.** After a `locals` whose last name has a value comes a `gap` or a
  `const`, and after a `consts` comes a `gap`. Anything else on the same line needs a `:` before
  it, be it a statement, another `local`, or `end function`: `local a = 1 : return a`. After a
  `locals` whose last name has no value, nothing is needed.
- **A `name`** is a letter from `a` to `z` or a `_`, then any number of those and of digits, then
  one suffix (`$`, `%`, `?`, `@`) or none. Capitals and small letters are the same. The name of a
  `sub` takes no suffix. `mod` and `rem` cannot be names, and `eof`, `lof`, `loc` and `input$`
  cannot be the name of a routine. Any other word can, but `true`, `false` and `not` are of no
  use as one: where a value is wanted they mean what they always mean. In the same way a word
  that begins a statement (`print`, `if`, `for`, `close`, `trace` and the others) keeps that
  meaning at the start of a statement: `close(1)` there closes a file, and never calls a
  `sub close`. Better not to use such a word as a name.
- **`local` and `const` begin a declaration only when a name follows.** `local = 3` is an
  assignment to a variable called `local`, and so the first statement of the body.
- **A line break is a space** inside the parentheses, and inside any `( )` or `[ ]` of an
  expression. Inside a `{ }` it may stand before and after a brace, a key, a `:`, a comma and a
  whole value, but not in the middle of a value. Anywhere else it is an `eol`: a list does not
  continue on the next line after its comma; begin another `local` or `const` there.
- A label or a line number is no part of a header.

### SUB: a function that answers nothing

`sub name(parameters) … end sub` (or `endsub`) is a function with nothing to return. Its
header is a function's, with default values, `local` and `const`, and so is recursion; its
name takes no suffix, `return` takes no value, and using its call as a value is a compile
error. *(Since 2026-12-28.)*

```basic
sub greet(who$)
  if who$ = "" then return
  println "hello "; who$
end sub

greet("world")
greet("")
```

```
hello world
```

`sub` and `endsub` are words only there: a variable or a label may have those names,
except that inside a `sub` the word `endsub` always ends it.

---

## CONST in detail

`const` gives a name to a value that never changes. **It is not a variable with a lock on
it.** The compiler knows the value, writes it wherever the name stands, and no name is left in
the running program: a constant costs nothing, `if` and loops mean nothing to it, and there
is no moment at which it "is executed".

```basic
const MAXLIVES = 3, TITLE$ = "Cave"
const STEP_ = -0.5

println TITLE$; ": "; MAXLIVES; " lives, step "; STEP_
```

```
Cave: 3 lives, step -0.5
```

### What may be one

**One number or one text, written out**, with a sign before the number if it needs one.
Several constants may share a line, with commas *(since 2026-12-30)*. The suffix is part of
the name, and the value is stored by the rule of an assignment: `const N% = 1.5` is 2, and
`const S$ = 5` is refused. `A` and `A$` are two constants, as they would be two variables.
Capitals are a habit and not a rule: `MAX`, `Max` and `max` are one name.

What cannot be one, and what to write:

| you want | write |
| --- | --- |
| a formula, `const AREA = 3 * 4` | its result, `const AREA = 12`, or a variable, `area = W * H` |
| the value of another constant | the literal again, or a variable |
| `true` or `false` | a number (`const DEBUG = 0`, then `if DEBUG = 1 then`), or a variable `debug? = false` |
| an array, a record, any handle | a variable: `colours@ = dim@(3)` |
| the answer of a function | a variable |

### Where it is known

There are two places for a `const`, and they are the two answers to "who sees it?".

**In the program itself, outside every routine: the whole program**, from its line to the
end, the routines included. It is the same if the line is inside an `if`, a loop, or an
[included file](#several-files-include).

**In the [header of a routine](#the-header-of-a-routine): that routine and nobody else.**
*(Since 2026-12-30.)* It hides a constant or a variable of the program with the same name;
those are as they were, outside. Two routines may each have one of the same name.

```basic
const RATE = 0.1

function normal(price)
  return price * RATE
end function

function reduced(price)
const RATE = 0.05
  return price * RATE
end function

println normal(200); " "; reduced(200); " "; RATE
```

```
20 10 0.1
```

The other way round holds too: a parameter or a `local` with the name of a constant of the
program hides it in that routine, and may be changed there.

```basic
const LEVEL = 10

function deeper(level)
  level = level + 1
  return level
end function

println deeper(1); " "; LEVEL
```

```
2 10
```

A `const` **after the first statement** of a routine is refused. It would look as if it
began to be true at that point, and it would not.

### What is refused

Each of these is found when the program is compiled, before its first line runs, with the
line at fault.

| message | what happened, and what to do |
| --- | --- |
| *'MAX' is already a constant, declared on line 2* | A second `const` for one name in the program, **with the same value or another**. Remove one. A file included twice is read once, so it does not do this. |
| *'K' is declared twice in the header of 'f'* | The name is already a parameter, a local or a constant of this routine. Give it another. |
| *'MAX' is used on line 3, before this 'const' declares it* | A name read above its `const` would be a variable there, holding 0. Move the `const` up. A routine written above counts as well: constants of the program belong at its top. |
| *'SIZE' is a constant of 'draw', and is not known outside it* | A routine's constant, read outside. If both need it, declare it in the program. A variable of that name is allowed outside: give it a value and it is one. |
| *in a function or a sub, 'const' belongs in the header, before the first statement* | Move it up, under the `function` or `sub` line. |
| *in the header of a 'sub', every 'local' comes before the first 'const'* | Exchange the two. |
| *cannot assign to constant MAX* | `=`, `+=`, `read`, `swap`, `input` or a `for` would change it. If it changes, it is a variable: take the word `const` away. |
| *constant g needs a value: '=' and a number or a string literal* | `const g` on its own declares nothing. |
| *const value must be a number or a string literal* | A name, `true`, or a call stands there. See the table above. |
| *const value must be a single number or string literal, not an expression* | Something follows the value: a formula, or a statement or another `const` that wants a `:` before it. |
| *const value: a sign goes before a number, and this is a text* | `const S$ = -"x"`. Take the sign away. |
| *cannot store int into string constant S$* | The suffix of the name and the kind of the value disagree. |
| *constant N%: 1E300 is out of range for an int% variable* | The number is too large for the suffix. |
| *expected the name of a constant* | A comma, and no name after it. A list does not go on in the next line: begin another `const` there. |

A number that no variable can hold, `1e999`, is refused in a `const` as in any other line: *the
number 1e999 is out of range*. When the other line that a message speaks of is in another file,
it says which: *line 2 of lib.bas*, or *line 2 of the main program*.

Two of them, whole:

```text
const MAX = 10
const MAX = 10
```

```
line 2: 'MAX' is already a constant, declared on line 1
```

```text
println LIMIT
const LIMIT = 5
```

```
line 2: 'LIMIT' is used on line 1, before this 'const' declares it
```

At the [prompt](#your-first-program) each entry is compiled by itself. A name printed in an
earlier entry may still be declared; one that is a constant already may not be declared again.

### Coming from another BASIC

| there | here |
| --- | --- |
| `CONST` inside a `SUB` belongs to that `SUB` (QuickBASIC, Visual Basic) | the same, but it stands in the header, before the first statement |
| `CONST A = 2 * PI` | one literal and no formula |
| `CONST A = 1, B = 2` | the same |
| `CONST X AS INTEGER = 5` | the suffix is the type: `const X% = 5` |
| `CONST DEBUG = TRUE` | a number, or a boolean variable |
| `DIM X AS INTEGER = 5` in a routine | `local x% = 5` in its header |
| `STATIC` | a global variable |
| `OPTIONAL x = 5` | `x = 5` between the parentheses |
| `BYVAL` | numbers, texts and booleans are always copied |
| `BYREF` | arrays, records, dictionaries and lists are always shared; return a value, or a record of several |

### What changed on 2026-12-30

Before that date a `const` was accepted anywhere, and three things went wrong without a word: a
second one for the same name was ignored, wherever it stood; one inside a routine was known to
the whole program from there on; and a name read above its `const` was 0. Now a constant in a
header is that routine's own, and a second one in the same place, or a name read above its
`const`, is an error. So is a sign before a text, which was ignored.

A program that runs into one of these errors had the fault already. **Two cases change their
answer with no message:**

- **A second `const` that was ignored is obeyed now**, when it stands in another place: `const K
  = 1` in the header of one routine and `const K = 2` in the header of another, or one in the
  program and one in a routine. The first value was used in both places; now each has its own.
- **A global variable `K` that is given a value above a routine with a `const K`**, and read
  below it. It answered the constant, and answers the variable now.

---

## Arrays

There is an array for each kind of value. Each of these makes one and returns a handle:

| | holds | each element begins at | takes what this name takes |
| --- | --- | --- | --- |
| `dim@` | numbers | `0` | `x`: a number or an int%, kept as it is |
| `idim@` | integers | `0` | `x%`: 2.6 is stored as 3 |
| `sdim@` | strings | `""` | `x$` |
| `bdim@` | booleans | `false` | `x?` |
| `pdim@` | handles: records, other arrays, anything with `@` | the handle 0 | `x@` |

**Indices are 1-based.** Read and write elements with bracket sugar `a@[i]`, and query
bounds with `lbound` / `ubound` / `ndims`. An array has one, two or three dimensions
(`dim@(rows, cols)`, `sdim@(3, 3, 3)`), whatever it holds, and compound assignment works on
elements (`a@[i] += 1`). *(`idim@`, `bdim@`, and more than one dimension for strings and
handles, since 2026-12-30.)*

**An element holds its array's kind.** Anything else -- `a@[1] = "hi"` on a `dim@` array --
is refused with a type mismatch (`err()` 3, *cannot store string into numeric array*) and
the element is unchanged. A number too large for an int% is refused by an `idim@` array.

```basic
a@ = dim@(5)
for i = 1 to 5
  a@[i] = i * i
next
println "a[3] = "; a@[3]
println "size = "; ubound(a@, 1)

grid@ = dim@(2, 3)
grid@[2, 3] = 99
println "grid[2,3] = "; grid@[2, 3]

names@ = sdim@(2)
names@[1] = "Ada"
names@[2] = "Alan"
println names@[1]; " and "; names@[2]
```

```
a[3] = 9
size = 5
grid[2,3] = 99
Ada and Alan
```

**An element of a `bdim@` array is a condition**, as a boolean variable is, and
`arr_fill@(a@, v)` puts one value in every element:

```basic
board@ = arr_fill@(sdim@(3, 3), "-")
board@[2, 2] = "X"
taken@ = bdim@(3, 3)
taken@[2, 2] = true
for r = 1 to 3
  for c = 1 to 3
    print board@[r, c]
  next
  println ""
next
if taken@[2, 2] then println "the middle is taken"
if not taken@[1, 1] then println "a corner is free"
```

```
---
-X-
---
the middle is taken
a corner is free
```

The compiler cannot know what `a@` will hold, so `if a@[1] then` on an array of another
kind is found while the program runs: *condition is not a boolean, got number* (`err()` 3).

**`dim@` or `idim@`?** A `dim@` array keeps an int% exact too. `idim@` is for when a
fraction would be a mistake, or must be rounded: a count, a score, an identifier.

**An array of one dimension can grow and shrink.** `dim@()`, `idim@()`, `sdim@()`, `bdim@()`
and `pdim@()` start empty; `arr_push@`, `arr_insert@`, `arr_remove@`, `arr_removeitem@`, `arr_pop` and
`arr_clear@` do the rest ([docs/libraries/array.md](libraries/array.md#grow-and-shrink)).
`ubound(a@, 1)` is the count, 0 when empty. *(Since 2026-12-28.)*

```basic
queue@ = dim@()
for i = 1 to 3
  arr_push@(queue@, i * 10)
next
arr_remove@(queue@, 1)
println "waiting: "; ubound(queue@, 1); ", first: "; queue@[1]
```

```
waiting: 2, first: 20
```

---

## Records: TYPE

A `type NAME` names the fields of a thing, and `NAME@()` makes one. *(Since 2026-12-28.)*

```basic
type point
  x, y
end type

type enemy
  x, y
  speed = 2
  name$ = "bat"
  alive? = true
  pos@ = point@()
  shots@ = pdim@()
end type

e@ = enemy@()
b@ = enemy@(100, 50)
e@.x += e@.speed
e@.pos@.y = 7
arr_push@(e@.shots@, point@(3, 4))
e@.shots@[1].x *= 10
if e@.alive? then println e@.name$; " "; e@.x; " "; e@.pos@.y; " "; e@.shots@[1].x
println b@.x; " "; b@.speed

all@ = pdim@()
arr_push@(arr_push@(all@, e@), b@)
for each o@ in all@
  o@.x -= 1
next
println e@.x; " "; b@.x
```

```
bat 2 7 30
100 2
1 99
```

- **A field's suffix is its kind**, as a variable's is, and it takes what a variable of
  that name would take. Fields are separated by commas or lines.
- **The constructor** `enemy@(…)` gives its values to the first fields, in order; the
  rest get their defaults, as [a function's parameters](#default-values) do. It is an ordinary
  function: `callfunc@("enemy@")` calls it.
- **A default** is an expression, worked out for each record made, in the program and not
  in the record: `x` in it is the variable `x`, not the field. With no default, a field
  starts at 0, `""`, `false` or the handle 0.
- **A record is a handle**, as an array is: `b@ = e@` names the same record, and a function
  given one can change it. `record_copy@(e@)` makes another, `record_free(e@)` gives it
  back, and `record_type$(e@)` answers `enemy`. Nothing frees a record by itself.
- **An empty `@` field** is the handle 0: `if ishandle?(e@.target@) then` asks whether
  anything is there, `e@.target@ = pointer@(0)` empties it again (a number is not a handle,
  so `= 0` is refused), and `a@ = b@` between two handles whether they are the same one. So a
  list is `while ishandle?(n@)` … `n@ = n@.next@` … `end while`.
- **Fields go to any depth**: a field ending in `@` holds a record, an array or any other
  handle, so `e@.target@.pos@.x` and `e@.shots@[1].x` read and assign. `=`, `+=`, `-=`,
  `*=`, `/=` and `swap` take a field; `read`, `input` and a `for` counter do not.
- **A type can be declared after it is used**, at the top level of the program only.
  `type` is still a name where no name follows it, or only `and` or `or`.
- **Mistakes found before the program runs**: a field no type declares, a field twice, more
  values than fields, a type whose name would hide a function (`type dict`), and a type
  whose defaults call a constructor that would make another of itself without end. The same
  circle through a function of yours is met while it runs, as any endless recursion is.
  Found while it runs, and catchable: a field this record does not have, and a handle that is not a record.
- **The dot belongs to what ends in `@`, `]` or `)`**, with no space around it. A number's
  dot stands between digits, so `e@.x + 10.2` cannot be misread.

A record or JSON? A record's fields are fixed, checked and quick; JSON is for data whose
shape comes from outside.

---

## Strings

Strings are 1-based and Unicode-aware (character operations count codepoints). Two
index sugars sit on a string variable:

- `s$[[n]]` — the **n-th character** (base-1, by codepoint).
- `s$[n]` — the **n-th line** (base-1); `count(s$)` gives the line count.

**Both can be written as well as read.** `s$[[2]] = "Z"` replaces the second
character and `s$[2] = "..."` replaces the second line. The character form takes
the *whole* replacement, so it splices rather than overwriting one-for-one: a
longer string lengthens, `""` deletes. Reading out of range answers `""`; **writing
out of range raises**, because a write that cannot do what was asked has no answer
to give, and until 2026-09-18 it did nothing at all and said nothing.

Escapes are supported in literals: `\n \t \r \0 \a \b \f \v \\ \"`, and a doubled
`""` also yields one quote. Because `\` is an escape, a **literal backslash must be
doubled** — a Windows path is `"C:\\temp\\a.txt"` (or just use `/`).

```basic
s$ = "Phosphor"
println "chars 1 and 8: "; s$[[1]]; s$[[8]]
println "upper: "; ucase$(s$)
println "slice: "; mid$(s$, 2, 4)
println "find:  "; instr(s$, "hor")

poem$ = "first\nsecond\nthird"
println "line 2: "; poem$[2]
println "lines:  "; count(poem$)
```

```
chars 1 and 8: Pr
upper: PHOSPHOR
slice: hosp
find:  6
line 2: second
lines:  3
```

Handy string functions: `len`, `left$`, `right$`, `mid$`, `trim$`/`ltrim$`/`rtrim$`,
`ucase$`/`lcase$`, `reverse$`, `instr`/`instrrev` (1-based, `0` when absent),
`replacestr$`/`replacetext$`, `asc`/`chr$`, `str$`/`stri$` (number → string),
`val` (string → number), `word$`/`wordcount`.

---

## Output

`print` writes with **no** trailing newline; `println` adds one. A `;` separates
items on the same call, and numbers are converted to text automatically.

```basic
print "no newline here... "
println "but this line ends."
println "x="; 10; " y="; 20
```

```
no newline here... but this line ends.
x=10 y=20
```

To turn a number into a string explicitly (e.g. to concatenate with `+`), use
`str$(n)` or the locale-invariant `stri$(n)`.

**A printed number is the number.** `print`, `println`, `print #`, `+`
concatenation and `str$` all write text that reads back as exactly the same
value, so `val(str$(x)) = x` and a number written with `print #` and read with
`input #` comes back unchanged — including a negative zero, and including at the
edges of the format, where `str$` used to produce text `val` itself refused.
Short values are unaffected: `1.5` is still `1.5`, `1E15` is still `1E15`. What
you see is the digits a value needs — `0.1 + 0.2` prints as
`0.30000000000000004`, because that sum is not `0.3`, and `1 / 3` prints as
`0.33333333333333331`. A negative zero prints as `-0`, since its sign is real.
Use `print using` when you want a number rounded for display; the text is not
always the *shortest* that would read back, and [str.md](libraries/str.md) says
exactly what it is.

### PRINT USING — formatted output

`print using <format$>; <value>[; <value>…]` fills the format's fields with the
values. Numeric fields use `#` for digit positions, `.` for the decimal point, `,`
for thousands grouping, a leading `+` or `$$` (floating dollar) or `**` (asterisk
fill) or `**$` (both), and a trailing `+`/`-`; a value too wide for its field gets
a leading `%`. String fields are `&` (the whole string), `!` (its first character),
and `\…\` (a fixed-width field). The format repeats while values remain.

```basic
println using "###.##"; 3.14159        ' "  3.14"
println using "$$#,###.##"; 1250.5     ' " $1,250.50" -- ten wide, so one pad space
println using "<#> "; 1; 2; 3          ' "<1> <2> <3> "  (format reused)
```

**Where a numeric field begins and ends.** One grammar decides it:

```
[+] [ **$ | $$ | ** ] [+]  digits  [ . #… ]  [ + | - ]
```

- **One sign mark per field**: a `+` written before or after the fill, or a
  trailing `+` or `-`. `"+$$##.##"` is one field (`  +$5.00` for 5), as
  `"$$+##.##"` is (`  $+5.00`); after a leading `+`, a `+` or `-` is text.
- **A `,` belongs to the field only between digit positions** — after a `#` or
  the fill and before another `#` or the field's point. So `"##, ##"` is two
  fields with a comma between them.
- **The point belongs to the field only when a `#` follows it**, so a sentence
  can end a format: `"Total: ###.##."` keeps its period.
- **A field may start at the point**: `".##"` has no integer positions, and a
  value below 1 prints with no leading zero (`.78` for 0.78); one of 1 or more
  overflows (`%1.50`). A fill counts as positions: `"$$.##"` prints `$0.78`.
- A bare `+` is text, and so is `^^^^`: a field is never an exponent.

```basic
println using "Rate: .###"; 0.125      ' "Rate: .125"
println using "**$#,###.##"; 1234.5    ' "**$1,234.50"
println using "+$$##.##"; 5; 6         ' "  +$5.00  +$6.00"
```

Until 2026-10-09 a field could only start at `#`, `+`, `$$` or `**`, so `".##"`
printed 0.78 as `. 1`; and `"+$$##.##"` became two fields, the first printing
`%+5` and the second taking the *next* value, which shifted every field after
it.

Because string literals use backslash escapes, a `\…\` field is written with
doubled backslashes: `println using "[\\  \\]"; "hi"` prints `[hi  ]`.

**Which digits a number field shows.** Never an exponent: every finite number,
up to the largest (about `1.8e308`), is written out in full, and a field with N
`#` after the point shows exactly N decimals, however many. An `int%` shows its
own digits exactly. A floating-point number shows **its first 17 significant
digits** — the precision that tells every Double apart — and every position past
the 17th prints as `0`. It is rounded **once, half away from zero**, at the 17th
significant digit or at the field's last decimal, whichever comes first, and the
rounding is of the number's exact binary value:

```basic
println using "#"; 1e300            ' "%1000000000000000100…0" -- 301 digits after the %
println using "#.####################"; 0.1   ' "0.10000000000000001000"
println using "#.##"; 0.125          ' "0.13"  -- an exact tie goes away from zero
println using "##.##"; 2.675         ' " 2.67" -- 2.675 is 2.67499999999999982… exactly
```

A value too wide for its field still prints every one of those digits, after
the `%`. Until 2026-10-09 a value from about `1e256` up (less, with decimals)
printed a wrong number with no `%` — `1` for `1e300` in a `#` field, and
`  1.0E+300` in `###.##` — and a field never showed more than 18 decimals.
Values like `2.675` and `0.015`, whose exact binary value sits just below the
written tie, used to round up and now round down, as C's `printf` and Python's
`format` do.

---

## Console input

`input` reads typed values from the console; `line input` reads a whole line. `input`
prints a `"? "` prompt — a string prompt with `;` keeps it, with `,` drops it — and
coerces each comma-separated field to its variable's type.

```basic
input "Your name"; who$          ' prints "Your name? ", reads a line
input "Age", years%              ' prints "Age" (no "? "), reads a number
input a, b                       ' prints "? ", reads "3, 4" -> a=3, b=4
line input note$                 ' reads the whole next line verbatim
```

`input$(k)` reads exactly `k` **bytes**. A headless host with no console reads
these as empty. (For reading from a *file*, see the `#`-channel forms under Files.)

### Input fields

How `input` and `input #` cut text into fields, and what a field becomes.

- **From the console** a field runs to the next comma or the end of the line;
  blanks inside it are kept and trailing ones dropped.
- **From a file** (`input #`) blanks — space, tab, CR, LF — before a field are
  skipped, line ends included, and an unquoted field ends at a comma **or** a
  blank. A field that starts with `"` is quoted: it runs to the closing quote,
  and `""` inside it is one quote. After a field, blanks are skipped and **one**
  comma is taken as its separator. So `a ,b` is two fields, `a,,b` is three (the
  middle one empty), and `a` then CR LF then `,b` is two.

These rules do not depend on how the file is read: a channel is read a window
at a time, and until 2026-10-09 a separator comma that fell just past the
window's edge, behind a blank or a closing quote, was read as an extra, empty
field.

A field read into a **string** is kept as it is. Into a **number** or an
`int%`, it is read as [number text](#number-text) after trimming the whitespace
`val` trims (space, tab, CR, LF, VT, FF); an
empty field is `0`, and text that is not a number is a catchable error
(`"abc" is not a number`). A numeric field may also be an integer written in
hexadecimal (`$FF`, `0x1F`), octal (`&17`) or binary (`%101`), with a sign —
`input` has always read those, and `val` and a literal in source do not. Such a
field is **sign and magnitude**, the way `hex$` writes it (`-$FF` is -255,
never a two's-complement word), with any number of leading zeros, and it must
fit an `int%`: from `-$8000000000000000` to `$7FFFFFFFFFFFFFFF`. One outside
that range is refused, into a number as into an `int%`
(`"$FFFFFFFFFFFFFFFF" is out of integer range`). Until 2026-10-09 such a field
wrapped instead — `-$FFFFFFFFFFFFFFFF` read as `1` and `$FFFFFFFFFFFFFFFF` as
`-1` — and one longer than 255 characters was refused. A plain integer that
fits 64 bits is stored exactly. Into a **boolean**, `true`, `yes` and `1` are true
and `false`, `no`, `0` and an empty field false, in any case.

---

## DATA / READ / RESTORE

`data` lines hold a stream of constants; `read` pulls the next one each time;
`restore` rewinds to the first item. Reading continues across multiple `data`
lines.

```basic
data 11, 22, 33
data 44, 55

read a
read b
println a + b        ' 33

restore              ' rewind to the first item
read c
println c            ' 11
```

```
33
11
```

---

## Files

Phosphor offers **two** ways to work with files, and you can mix them.

**1. Whole-file library functions** — return success/failure instead of raising: a
write answers `1` on success (`0` on failure), and a read of a missing file answers
`""`.

```basic
ok = file_writealltext("note.txt", "saved by Phosphor")
println "write ok: "; ok
text$ = file_readalltext$("note.txt")
println "read back: "; text$
```

```
write ok: 1
read back: saved by Phosphor
```

Related helpers include `file_exists`, `savetext$`/`opentext$`, and the `dir_*` /
`path_*` families (path helpers accept both `/` and `\` on every platform).

**2. Classic `#`-numbered channels** — `OPEN` a file on a channel number, read or
write it, then `CLOSE`. `#` is a *file number* (never a variable suffix).

```basic
open "log.txt" for output as #1      ' output | input | append
println #1, "first line"
println #1, 42; ","; "gamma"         ' ';' joins, ',' tabs, println adds a newline
close #1

open "log.txt" for input as #1
while not eof(1)
  line input #1, line$                ' a whole line
  println line$
end while
close #1

open "log.txt" for input as #1
line input #1, skip$
input #1, n%, word$                   ' comma-separated fields, coerced to each type
println n%; " / "; word$
close #1
```

Channel functions: `eof(n)` (True past the end), `lof(n)` (the file's **live** byte
length), `loc(n)` (the 1-based position of the next byte), and `input$(k, #n)` (read
exactly `k` **bytes**). `close` with no number closes every open channel.
`open … for append` adds to an existing file.

**`open` opens files, never a FIFO, a socket or a device.** In every mode it
first asks what the path leads to, links followed, and raises `cannot open "…":
not a file but a FIFO, a socket or a device` for one of those — a Linux FIFO's
open waits in the kernel for the other end, where no execution ceiling reaches,
and a device such as `CON` or `/dev/tty` waits for a person. The null device
(`/dev/null`, `NUL`) is the one device it still opens. The same rule holds
for every whole-file function; see
[io.md](libraries/io.md#functions).

**Reading is streamed.** `open … for input` does *not* load the file — it reads a
window at a time, so a file far larger than memory is fine and opening one is
instant regardless of its size. A read costs what it reads: one `line input` of
a 64 MB line, one `input` of a 64 MB field or one `input$` of 64 MB takes a
fraction of a second, within a small factor of the same bytes read in many small
pieces (measured: 0.18 s against 0.07 s), and the window grows to at most
about twice the longest single run it has to hold. (Until 2026-10-09 such a read
was quadratic: a 64 MB line took 28 seconds.) The console `input$` behaves the
same way over many short lines.

**`open … for binary` is read/write and positionable.** `seek #n, p` moves the
cursor to the 1-based byte `p`; `input$` reads there and `print #` overwrites there.
This is how you patch a large file without rewriting it. Seeking past the end grows
the file.

```basic
open "data.bin" for binary as #1
seek #1, 3
print #1, bytestr$(199)        ' overwrite byte 3 in place; nothing else moves
seek #1, 1
first$ = input$(2, #1)         ' and read from anywhere, forwards or backwards
println loc(1)                 ' 3 -- the next byte to be read
close #1
```

`seek #n, loc(n)` changes nothing, which makes the pair easy to reason about.

---

## Working with bytes (binary files)

A string carries all 256 byte values intact, so it doubles as a byte buffer — but
the ordinary string functions count UTF-8 **characters**, which is right for text
and wrong for binary. Use the byte family instead:

| function | what it gives you |
| --- | --- |
| `bytelen(s$)` | how many **bytes** the string holds |
| `byteat(s$, i)` | the value `0..255` of byte `i` (1-based) |
| `bytestr$(v)` | a **one-byte** string holding `v` — the byte constructor |
| `bytemid$(s$, i, n)` | `n` bytes starting at byte `i` (clamped, never raises) |

`file_readalltext$` and `file_writealltext` are raw whole-file byte primitives
despite the "text" in their names: no BOM, no newline translation, no transcoding.
`input$(k, #n)` reads `k` bytes and `lof(n)` is a byte count, so the `#` channels
are byte-exact too.

```basic
' build three bytes, write them, read them back, change one
b$ = bytestr$(0) + bytestr$(128) + bytestr$(255)
ok = file_writealltext("out.bin", b$)
r$ = file_readalltext$("out.bin")
println bytelen(r$); " bytes, second is "; byteat(r$, 2)      ' 3 bytes, second is 128
p$ = bytemid$(r$, 1, 1) + bytestr$(64) + bytemid$(r$, 3, bytelen(r$) - 2)
```

**Two traps.** `len` counts characters, not bytes — `len("café")` is `4` while
`bytelen("café")` is `5`. And `chr$` *encodes* a codepoint: `chr$(200)` is **two**
bytes, so it can never produce a single byte ≥ 128 — that is what `bytestr$` is for.

### A buffer, when you need to *write* bytes

The byte family above reads bytes out of a string, which is enough to inspect one.
Writing is where a string fails: strings are immutable, so the `p$ = … + … + …`
line above rebuilds all `n` bytes to change one, and doing that in a loop is
quadratic. A **buffer** is a mutable block of bytes behind a handle, so the same
loop is linear — and it is the *same handle* `file_readallbytes@` hands out, so no
conversion step sits between the reader, the edit and the writer.

```basic
b@ = buffer_new@(3)              ' three zero bytes
x = buffer_set(b@, 2, 128)       ' one byte, in place; returns the byte written
ok = file_writeallbytes("out.bin", b@)

r@ = file_readallbytes@("out.bin")
println buffer_len(r@); " bytes, second is "; buffer_get(r@, 2)   ' 3 bytes, second is 128
x = buffer_set(r@, 2, 64)                                          ' edited, not rebuilt

h@ = buffer_new@(4)
x = buffer_setint(h@, 1, 4, 305419896, true)   ' four bytes, big-endian, stated not assumed
println buffer_getint(h@, 1, 4, true)          ' 305419896
```

Positions are base-1 and byte values are `0..255`, as everywhere else. A position,
count or value outside its range is a **catchable error** — never a silent clamp,
because reading past the end of a buffer is a bug worth stopping for. `buffer_free`
is the one lenient exception, so a program can free defensively. The full list is in
the [function reference](function-reference.md).

See [examples/binary_file.bas](../examples/binary_file.bas) for a complete program
that does the same record both ways.

---

## Several files: INCLUDE

```basic notation
include "lib/shapes.bas"      ' its functions can be called from here on
```

`include "file"` puts the statements of another file here. The name is a string
literal, **relative to the file it is written in** — not to the current directory —
so a library can include its own parts wherever the program is started from.

- **A file is included once.** A second `include` of it, under any spelling, adds
  nothing; so two libraries may include the same third one, and a cycle ends.
- **Top level only**: inside a block or a function it is refused. The file is part of
  the program's text, not something an `if` chooses. A block opened in an included
  file must be closed in that file.
- The file shares the program's variables, functions, labels, constants and `DATA`. A
  constant of the program that the file declares again is refused, with the place of the first.
- An error names the file and the line in it: `phosphor: app/lib/shapes.bas:7: …`. In
  a handler, `errfile$()` is the file and `erl()` its line; `errfile$()` is `""` for
  the program itself.
- Compiled bytecode and packed programs carry the included statements: the files are
  not needed to run them.
- Under `--sandbox`, only files inside the root can be included.

`include` is not a reserved word: a variable may still be called that.

---

## Error handling (errors are values)

A runtime error jumps to an installed handler instead of aborting. `on error goto
<label>` installs one; inside it, `err()` is the error code, `errmsg$()` the
message, and `erl()` the failing line (of the file `errfile$()` names, when the
program [includes](#several-files-include) others). `resume next` continues past the failing
statement, `resume` retries it, and `on error goto 0` turns handling off.

"Past the failing statement" means where execution would have gone had it
succeeded, not the next line of text. If the failing statement is the last one in
a `then` block, that is after the `end if` — never the `else` arm, which is the
branch not taken. If it is the last in a `case` arm, that is after the
`end select`. If it is the last in a loop body, that is the loop's next pass: the
loop is not abandoned. Until 2026-09-10 each of those three went to the next line
of text instead, which ran the branch that was excluded and cut loops short.

**A loop's own test is a statement of its own.** The condition of a `while` or
`do while`, the `until` test of a `repeat`, and a `for` loop's limit check and
its increment can fail too — `while 10 / d > 1` with `d` at 0, or an `int%`
`for` variable stepping past the largest `int%`. For those:

- `resume` retries **that test** (or that increment) — not the last statement of
  the body, which has already run;
- `resume next` continues **after the loop**. The test could not say "go round
  again", so the loop is left; it is never retried for ever, and it never ends
  the program or the function it sits in.

```basic
on error goto fix
d = 2
while 10 / d > 1        ' passes with d = 2 and 1, then divides by zero
  d -= 1
end while
println "after the loop, d = "; d
end

fix:
  println "caught: "; errmsg$()
  resume next
```

```
caught: division by zero
after the loop, d = 0
```

Until 2026-10-09 a fault in a loop's test was blamed on the body's last
statement: `resume next` landed back on the test, failed again, and the second
`resume next` ran past the handler — at top level the program **ended**, exit
0, with the rest of the file unrun, and inside a function it returned its
default. `resume` re-ran the body's last statement instead of the test.

```basic
on error goto handler
x = 5 / 0
println "after the error, x = "; x
on error goto 0
end

handler:
  println "caught error "; err(); ": "; errmsg$()
  resume next
```

```
caught error 2: division by zero
after the error, x = 0
```

(The handler runs first, then `resume next` continues at the `println` after the
faulting line; `x` was never assigned, so it is still `0`.)

A handler also catches errors raised inside a function it called, and `resume
next` then continues at the next statement **of that function** — the function
runs on, returns, and the caller's half-finished expression carries on with its
result. If the fault happened on the function's *last* statement there is no next
statement in it: the function ends there and hands back the default value for its
type (`0`, or `""` for a `$` name), and the caller continues with that.

**A `return` whose value fails is the same case**, wherever it sits — in an `if`
block, a loop, a `case` arm. Had it succeeded, the function would have been left,
so `resume next` (or an `on error call` handler answering `0`) ends the function
with that default; nothing written after the `return` runs. Until 2026-10-11 it
continued at the next line of text: the line after the `return`, the code meant
for the other case of the `if`, or the loop's next pass.

**A default value or a local's value that fails counts as a statement of its own.** After
`resume next` the header goes on with the next value, and the name whose value failed holds
`0`, `""` or `false`.

Error codes: `1`
integer overflow, `2` division by zero, `3` type mismatch, `4` unknown function,
`5` syntax, `6` runtime. You can raise your own with `error("message")`, clear the
state with `err_clear()`, or route faults to a function with `on error call fn`. **That function is
called with two arguments** — the error code and the message, in that order — so it must
accept two; a third is possible only with a [default value](#default-values). A handler of one
fails with *handler takes 1 argument, and was given 2* and the program stops. So does a handler whose parameters
do not take a number and a string: `function handler(code, msg)` is refused at
`msg`, because an argument is stored into its parameter as an assignment would
store it (see [Functions & LOCAL](#functions--local)). Either way the message also names the fault
the handler was called for — *… -- while handling: division by zero (line 2)*.
The shape that works:

```basic
on error call handler
x = 5 / 0
println "after the error"
end

function handler(code, msg$)
  println "caught "; code; ": "; msg$
  return 0
end function
```

### A jump out of a function body must come back

Every label belongs to the program rather than to a function — a label written
inside a function body is not visible as one. So both `on error goto h` and
`gosub sub`, written inside a function, necessarily jump *outside* it, and the
call they jumped out of stays open while they run. Exactly two things go back
into it: `resume` / `resume next` for a handler, and `return` for a subroutine.
Nothing else can, because at top level `return` is the GOSUB return.

Reaching the end of the program from out there leaves the call pending for good,
and the engine **refuses the program** instead of ending quietly:

    the ON ERROR GOTO handler at line 14 took 'division by zero' and ran to the
    end of the program without 'resume' or 'resume next', so the call to risky it
    was raised inside was never returned from

    control reached the end of the program inside risky, so the call to it was
    never returned from. A 'gosub' made inside a function must 'return'…

That used to be silent, and it was not harmless. Through `callfunc` the caller
popped an operand it still needed and ran the tail of the program a **second**
time at exit 0 — a duplicated append, a duplicated post, reported as success —
and through a direct call the rest of the calling statement was dropped. Each
occurrence also leaked one activation frame, so a long-running program of that
shape eventually died at the frame ceiling, naming the call site and never the
handler.

Neither of the two near misses settles it. Writing `on error goto 0` in the
handler disables error handling; it does not return to the call. And resuming
some *other*, inner error inside the handler settles that one, not this one. Both
are refused just the same. The ways out are to resume the fault that was raised,
to `return` from the subroutine, or to install the handler with `on error call`,
which is a function and comes back by itself:

```basic
function risky(n) local z
  on error call rescue        ' a function handler returns into the call
  z = 1 / 0
  return 7
end function

function rescue(code, msg$)
  println "rescued "; code
  return 0                    ' 0 = resume next, non-zero = abort
end function

println risky(1)
```

**This changes what some existing programs do.** A program of either shape used
to reach exit 0 and now exits non-zero with one of the messages above. Through a
direct call the old output could look entirely right — only a frame leaked and
one statement was dropped — so a script that appeared to work may now be refused.
That is the intended trade: the refusal names the handler and the abandoned call,
where the old behaviour named nothing.

A handler installed at **top level** is unaffected however deep the fault was:
the fault puts the frame pointer back where the install stood, so the pending
calls are discarded rather than abandoned and the program ends normally. A
**top-level** `gosub` whose subroutine ends in `goto` is likewise fine — there is
no call to abandon. It is only a jump out of a *function body* that has something
to come back to.

---

## Debugging: TRACE & BREAKPOINT

`trace 1` / `trace 0` toggle tracing, and `breakpoint "msg", var…` reports a frame
to the host. It **reports and continues — it never blocks a program**, and it fires
only while tracing is on: with `trace 0` in force the statement still evaluates its
operands and then does nothing with them.

Where the frame goes is the host's choice, because reporting is a host job. The
`phosphor` command writes **one line per fired breakpoint to standard error** —
never to standard output, because a program's output is its own and a debugger
writing there would corrupt it. An embedder that installs nothing gets a
breakpoint that does nothing at all, which is the right answer for a headless
runner with no one to report to.

```basic
trace 1
breakpoint "checkpoint reached", 42, "and a string"
trace 0
println "execution continued"
```

Standard output — the program's, untouched:

```
execution continued
```

Standard error — the host's report of the frame:

```
phosphor: example.bas:2: breakpoint: checkpoint reached [1]=42 [2]="and a string"
```

Operands are numbered from 1 in the order they were written, and a string is
quoted so `42` and `"42"` cannot be confused. Expressions are welcome as operands
(`breakpoint "loop", i, i*2`); a compiled program carries no variable names, so
the line reports values and positions rather than names. A run with no source path
to name — a packed application, or a line typed at the REPL — prints just the line
number: `phosphor: 2: breakpoint: …`.

**The report has ceilings, and it says when it hits one.** A breakpoint may be
handed any number of operands of any size, and a debugger that rendered all of
them would let a four-line program spend a minute writing eighty megabytes of
diagnostics. So `phosphor` caps the message at 1024 bytes, each operand at 256,
and the whole line at about 8 KB — and a cut is always declared, never silent,
with the true size of what was cut. Two markers say so, and they are the only
two (shown here on their own rather than inside a frame, which would be too wide
to read):

```
[1]="<the first 256 bytes>"...(5000 bytes)   one operand the program made larger
 ...(269 more)                               operands the line had no room for
```

So `breakpoint "many", c$, c$, …` with 300 operands of 256 bytes prints the first
31 and ends `...(269 more)`: 31 + 269 is exactly the 300 the program passed.

A value that fits is printed exactly as it is, so `...(` in a frame always means
the program's value was larger than the line shows. A cut never lands inside a
character or inside an escape, so what is printed still reads back as the literal
it came from. Other hosts are free to choose other limits — an embedder that
wants the whole frame installs its own handler and gets the operands as values.

**And the stream is on a ceiling.** Those three caps bound *one* report; the count
of reports is the half no host can bound without lying about the program's state,
and a `breakpoint` inside a loop is a script-driven stream like any other. So the
payload the engine hands the host — the message plus each operand's size — is
charged against `MaxOutputBytes`, the same ceiling `PRINT` is charged against. The
`phosphor` command sets no output ceiling, so nothing changes there; an embedder
that sets one gets the debug stream bounded by it, and a run that crosses it ends
with `peLimit` rather than with the report half-written.

---

## The standard libraries

Built-ins are grouped into libraries, all available by default. This is the map;
the full catalog of every function is in
[docs/function-reference.md](function-reference.md).

| Area | What you get | A few names |
|------|--------------|-------------|
| Strings | case, slicing, search, replace, radix, words | `ucase$` `mid$` `instr` `replacestr$` `hex$` |
| Numbers | rounding, roots, logs, trig, random | `abs` `sqr` `round` `sin` `rnd` |
| Arrays | create, index, grow, fill, bounds, multi-dim | `dim@` `idim@` `sdim@` `bdim@` `pdim@` `arr_push@` `ubound` |
| Records | copy, free, name of the type | `record_copy@` `record_free` `record_type$` |
| Dictionaries | string-keyed maps of any kind | `dict@` `dict_set@` `dict_typeof` |
| String lists | growable text lists | `strings@` `strings_add` `strings_text$` |
| JSON | parse / build / query | `json_parse@` `json_object@` `json_get@` |
| Files & paths | whole-file text, path ops | `file_writealltext` `file_readalltext$` `path_*` |
| Byte buffers | build and edit bytes in place | `buffer_new@` `buffer_get` `buffer_setint` `buffer_tostr$` |
| Date & time | dates as numbers, arithmetic | `now` `today` `incday` `formatdatetime$` |
| Regex | pattern match / extract (pattern-first) | `regex_find$` `regex_groups@` |
| Config (INI) | read/write settings files | `cfg_open@` `cfg_get$` `cfg_setn@` |
| System | args, dirs, env, colours | `environ$` `mkdir` `temppath$` |
| Platform | OS name / version / arch | `os_name$` `os_platform$` `os_check` |
| Errors | the ON ERROR face | `err` `errmsg$` `erl` `error` |
| Indirect call | call anything by name, program routines first | `callfunc` |
| Host services | event pump, clipboard (host-filled) | `processmessages` `copytext$` |
| Retrieval (RAG) | local keyword index over markdown | `rag@` `rag_retrieve$` |
| Console | colours, cursor, keys | `color$` `at$` `getkey$` |
| Windows | forms, controls, menus, dialogs, a canvas | `form@` `button@` `mainmenu@` `app_run` |
| Pictures and charts | PNG, JPEG, BMP, GIF, transparency; bars, lines, pies | `bitmap_load@` `canvas_draw@` `chart@` |
| 2D games | sprites, maps, SVG, text, keys and pads | `game_open@` `sprite@` `tilemap@` `key_down?` |
| Sound | effects and music in a game | `sound@` `sound_play@` `music_play@` |
| Web | client, and a page answered by a program | `http_get$` `web_path$` |
| Database | SQLite | `sqlite_open@` `sqlite_query@` |
| Archives and encoding | zip, gzip, base64 | `zip_open@` `gzip_compress$` `base64_encode$` |

> `sqr()` is **square root** (not square). Booleans print as `true` / `false`.

---

## Quick reference

```basic notation
' --- values ------------------------------------------------------------
n   = 3.14        ' number (Double)      i% = 7      ' integer
s$  = "text"      ' string               b? = 1 < 2  ' boolean (true/false)
h@  = dim@(3)     ' handle (array/dict/file/json/…)
dim@ idim@ sdim@ bdim@ pdim@             ' an array of numbers, int%, strings, bool?, handles
                                         '   () to grow, or 1 to 3 sizes: bdim@(8, 8)
const PI = 3.14159, NAME$ = "Ana"        ' one literal each; once, above its use
swap a, b                                ' exchange; all-or-nothing

' --- operators ---------------------------------------------------------
+  -  *           /  (real, ->float)     \  (integer)     ^  (power)
mod   and  or  not     =  <>  <  >  <=  >=
+=  -=  *=  /=    (compound; += also appends strings)

' --- control -----------------------------------------------------------
if c then …                              ' one line
if c then … elseif c then … else … end if
while c … end while        do while c … loop        repeat … until c
for i = a to b [step k] … next     ' break / continue inside
for each x in c@ … next            ' an array, a string list, a dictionary's keys
select case v … case x … case else … end select
gosub label … return      goto label      on k goto/gosub l1, l2, …

' --- functions ---------------------------------------------------------
function f(a, b = 2) … return v … end function    ' f(1) is f(1, 2)
sub s(a, b) … return … end sub                    ' answers nothing
function f(a, b = a * K)      ' the header: parameters, then `local`, then `const`,
local t, n = a + b            '   on one line or on lines right below, before the
const K = 10                  '   first statement; K is known in this function only
'   names not in the header are GLOBALS; suffix on the name = return type

' --- records -----------------------------------------------------------
type point : x, y = 1 : end type      p@ = point@(5)      p@.x += 1

' --- strings (1-based) -------------------------------------------------
s$[[n]]  ' n-th character      s$[n]  ' n-th line       count(s$) ' #lines
len  left$  right$  mid$  ucase$  lcase$  trim$  instr  replacestr$
escapes: \n \t \r \0 \a \b \f \v \\ \"   and  ""  -> one quote

' --- output ------------------------------------------------------------
print "no newline"     println "with newline"     println a; " "; b

' --- data / errors -----------------------------------------------------
data 1, 2, 3   read x   restore
on error goto h … h:  err()  errmsg$()  erl()  resume | resume next

' --- several files -----------------------------------------------------
include "lib.bas"      ' top level; relative to this file; once per file
```

---

## Tips & common mistakes

- **A number is not a condition.** `if x then` is rejected. Use a comparison,
  `if x = 1 then`, or a boolean, `if ok? then`. An element of an array of booleans is one too.
- **Backslashes in string literals are escapes.** `"C:\temp"` is wrong (`\t` is a
  tab); write `"C:\\temp"` or `"C:/temp"`. This bites file paths most often.
- **`/` vs `\`.** `/` always gives a float (`10 / 4` → `2.5`); use `\` for integer
  division (`10 \ 4` → `2`).
- **Everything is 1-based** — arrays, string characters, string lines, `instr`
  positions, `byteat` offsets, buffer positions and JSON array indices. An absent
  `instr` match returns `0` to mean "not found".
  The **one exception is a regex capture group**, where group `0` is the whole
  match, as it is in every regex dialect: `regex_group$(pat$, s$, 0)` gives the
  text that matched, and `regex_groupcount` counts it — so two parenthesised
  groups answer `3`. Numbering the parts of a match differently from the rest of
  the language would have been worse than this exception.
- **`next` takes no variable.** Write `next`, not `next i` — and `next i` says so:
  *"'next' takes no variable -- remove the 'i'; the 'for' on line 12 already names
  it"*. It used to answer "expected end of line", which names the rule instead of
  the word to delete. *(Since 2026-09-11.)*
- **A block terminator on its own, with nothing open, is an error.** A stray
  `next`, `endif`, `wend`, `loop`, `until`, `case`, `endselect`,
  `endfunction`, `endsub` or `endtype`
  used to be accepted and do nothing, so deleting a `for` line by accident left a
  program that still ran with the loop gone. The same goes for `then`, `to` and
  `step`, which belong in the middle of a line rather than at the start of one, and
  for a `local` outside a routine's header. *(Since 2026-09-06.)*
- **And an opener with no terminator is reported where it OPENED.** The mirror of
  the rule above, in the same words: a `for` that is never closed says *"'for' on
  line 12 without a matching 'next'"*, and the error's line is 12. It used to point
  at the end of the file — and, because a file that ends with a newline has one
  more line than its text does, at a line that was not there at all: three lines of
  program reporting line 4. The end of a file is the one place in it where nothing
  can be fixed. *(Since 2026-09-11.)*
  A misspelled `case` label is not this mistake and does not get this message: it
  is reported on its own line, because the `select` above it is fine.
  The same is true of a **multi-line JSON literal**: one left open says *"'{' on
  line 12 without a matching '}'"*, naming the innermost container still open —
  the one you have to close first. A `(` or a `[` is reported the same way when the
  line that should close it is not there, and so is one that a closer of another kind
  passes over: in `[ {"n": 2 ]` it is the `{` that was left open. A closer that nothing
  open can match, and a key that is not a string, are reported on their own line,
  because what is above them is fine.
- **But those words are still ordinary names.** They are decided by the parser
  from where they appear, not reserved by the lexer, so `next = 5` and
  `elseif += 3` are assignments and always were. Only the word standing **alone**,
  where it can be doing nothing at all, is refused.
- **A call needs its parentheses, even with no arguments.** `err_clear` on a line
  of its own is a *name*, not a call: written bare it used to compile to a read of
  a variable nobody had set, and a discard — the program ran clean, the function
  never ran, and nothing said so. Write `err_clear()`, `randomize()`, `cls$()`.
  This is the same rule as the stray `next` above, with the special case taken
  out of it: a statement that is only an expression has to contain a call, so
  `x + 1` on a line of its own is refused too. There is **one shape** the rule
  cannot reach, in **every** program-level position that shape can stand in — it
  is written up under [labels](#gosub--goto-and-labels): a name whose next token
  is `:` is the label syntax, and the label reader runs wherever a statement may
  begin at program level, so `randomize : x = rnd(10)`,
  `y = 1 : randomize : z = 2` and `10 randomize : x = 1` are all labels and all
  compile. A bare integer gets its own answer, because other
  dialects jumped with it: `if x = 1 then 42` is told to write `goto 42`.
  **The rule is about a statement, and the same slip one token to the right is
  not reached at all**: on the right of an `=`, or anywhere else a value is
  wanted, a name without parentheses is still read as a variable, so `p$ = date$`
  quietly leaves `p$` empty where `date$()` answers the date. That half cannot be
  decided here — the value really is used, and `p$ = date$` and `p$ = mytext$`
  are the same two tokens to a compiler that never sees the library. Write the
  parentheses. *(Since 2026-09-11.)* **`phosphor compile --check` reports it**
  *(since 2026-10-08)*: a name the program reads and never assigns that is also
  a function taking no arguments — one of this binary's, or the program's own —
  is listed with the line it is first read on and the call it probably meant. A
  name the program assigns is its own variable and is never reported, so `now =
  3` is fine. It is a warning, never a refusal, for the reason above: which names
  are functions depends on the host the file will run on — and `--names <file>`
  says which host: one `name:codes` signature per line, added to this binary's
  own names for both checks.
- **Undeclared names inside a function are globals.** List scratch variables after
  `local` so they don't leak.
- **`local` and `const` go straight below the `function` or `sub` line**, before anything is
  done: they are part of [its header](#the-header-of-a-routine). A `const` there is known in that
  routine only, and a `const` of the program goes above the lines that use it.
- **`sqr` is square root.** For x², write `x * x` or `x ^ 2`.
