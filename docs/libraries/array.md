# array — N-dimensional arrays, held as handles

`engine/libs/PhosphorArrayLib.pas` · 37 functions · always available

## What it is for

An array in Phosphor is an **object in the handle registry**, not a special kind of
variable. `dim@` (numbers), `idim@` (int%), `sdim@` (strings), `bdim@` (booleans) and
`pdim@` (handles) mint one and answer a handle; every other function here takes that handle as its first argument.
Because a handle is an ordinary value, an array can be passed to a function,
returned from one, stored inside another array, and freed when it is no longer
wanted — none of which a variable-shaped array could do. The bracket syntax
`a@[i]` and `a@[i] = v` is sugar the compiler turns into `arr_get` / `arr_set@`
calls; there is no second, hidden array mechanism behind it.

Two design rules run through the whole library. **Indices are base 1, everywhere**
— which is why `lbound` exists at all and why it answers the constant `1`: it is
the project's base-1 rule written down where a loop can read it, not a question the
array is actually asked. And **element access is kind-agnostic**: there is one
`get` and one `set` implementation, registered under every typed name, because the
array already knows what it holds. The typed
spellings (`narr_get`, `iarr_get%`, `sarr_get$`, `barr_get?`, `parr_get@`) exist so the *compiler* knows what
type the expression has; they do not dispatch. A consequence a caller should know:
kind-agnostic means **the array converts nothing**. The value that comes back
carries the *array's* kind, not the name's, so `sarr_get$` on a numeric array
answers the number itself — `len(sarr_get$(n@, 1))` is *no function len:%*, and
`s$ = sarr_get$(n@, 1)` aborts with *cannot store int into string variable*
(`err()` code 3). The suffix is a promise the compiler believes; the **store** is
where it finds out the promise was false. Until 2026-09-06 this page described
both spellings as converting at the call boundary, which is the one thing they do
not do: a program written to that description aborts.

**A write, unlike a read, is checked against the array's kind** — by the rule an
assignment uses, whichever way the value comes in: the bracket sugar, `arr_set@` and the typed
setters, `swap`, `arr_push@`, `arr_insert@` and `arr_fill@`. A numeric element takes what a plain
name takes (an int% or a Double, kept as given), a string element what a `$` name
takes, a handle element what an `@` name takes, an integer element what a `%` name
takes (2.6 is stored as 3, and 1e300 is refused: *is out of range for an integer
array*), a boolean element what a `?` name takes. Anything else is refused with a
type mismatch (`err()` 3) whose message names the array's kind — `a@[1] = "hi"` on
a `dim@` array is *cannot store string into numeric array* — and nothing is
written. So an array only ever holds its own kind, and the mismatch above can
only come from reading with the wrong *spelling*. Until 2026-10-12 a write was
kept as given, and `a@[1] = "hi"` put a string into a numeric array.

**Every failure here is a returned error, never a raised one** (decisions.md). A
handle that is not an array, an index outside its bounds, the wrong *number* of
indices, a dimension smaller than 1, a dimension product that overflows — each
comes back as a catchable runtime error whose message names the specific thing that
was wrong (`index 4 out of bounds 1..3 on dimension 1`, `array has 1 dimensions,
got 2 indices`). With no `on error goto` handler that message ends the program;
with one, it is a value the handler reads through `errmsg$()`.

Two things would otherwise surprise a reader. **Three dimensions are the most**, for
every kind: `dim@(2, 2, 2, 2)` is an unknown function, not a runtime error. (Until
2026-12-30 only `dim@` took more than one.) And **a pointer array stores handles without
owning them**: freeing the outer array leaves everything it pointed at alive, to be
released by its own `arr_free` or by the end of the run.

## Functions

### Create

| function | what it answers |
| --- | --- |
| `dim@(n [, n [, n]]) → handle` | a new numeric array of that shape, every element `0`. One to three dimensions. Each size must be at least 1 (`array dimension must be >= 1`), and if the sizes multiply out past the integer range the array is **refused**, not silently shrunk — a capped dimension would make `ubound` report a size that was never allocated |
| `idim@(n [, n [, n]]) → handle` | the same, an integer array, every element `0` |
| `sdim@(n [, n [, n]]) → handle` | the same, a string array, every element `""` |
| `bdim@(n [, n [, n]]) → handle` | the same, a boolean array, every element `false`. An element is a condition: `if seen@[x, y] then` |
| `pdim@(n [, n [, n]]) → handle` | the same, a handle array, every element the nil handle `0`. It holds handles; it does not own them |
| `arr_fill@(a@, v) → handle` | the array with `v` in every element, whatever its dimensions. `v` is stored as an assignment to an element stores it. In a handle array every element then names the **same** thing: for ten records, make ten |

```basic
seen@ = bdim@(3, 4)
seen@[2, 3] = true
steps@ = arr_fill@(idim@(3, 4), 99)
steps@[2, 3] = 2.6
if seen@[2, 3] then println "seen, after "; steps@[2, 3]; " steps"
println steps@[1, 1]; " "; arraytypename$(seen@); " "; arraytypename$(steps@)
```

```
seen, after 3 steps
99 boolean integer
```

### Grow and shrink

An array of **one dimension** can change its length. `dim@()`, `idim@()`, `sdim@()`,
`bdim@()` and `pdim@()` make one with nothing in it; one made with a size grows the same way. *(Since
2026-12-28.)*

| function | what it answers |
| --- | --- |
| `arr_push@(a@, v) → handle` | `v` after the last element; the array, so calls chain |
| `arr_insert@(a@, i, v) → handle` | `v` at position `i`, and what was there moves down. `i` runs from 1 to one past the last |
| `arr_remove@(a@, i) → handle` | the array without element `i`; the rest move up |
| `arr_removeitem@(a@, v) → handle` | the array without the first element equal to `v`. Text is compared exactly; two handles are equal when they name the same thing; 2.5 is equal to nothing in an integer array, and is not rounded first. None is no error |
| `arr_pop(a@) → num`, `arr_pop$(a@) → str`, `arr_pop@(a@) → handle`, `arr_pop%(a@) → int`, `arr_pop?(a@) → bool` | the last element, taken out. The name must match the array's kind. An empty array is an error |
| `arr_clear@(a@) → handle` | the array with nothing in it. What handles in it named is not freed |

```basic
shots@ = dim@()
arr_push@(shots@, 10)
arr_push@(shots@, 30)
arr_insert@(shots@, 2, 20)
arr_removeitem@(shots@, 10)
for each y in shots@
  println y
next
println "last: "; arr_pop(shots@); ", left: "; ubound(shots@, 1)
```

```
20
30
last: 30, left: 1
```

Adding at the end and taking from the end cost the same whatever the length.
Inserting and removing elsewhere move everything after that position.

### Ask an array about itself

| function | what it answers |
| --- | --- |
| `ndims(a@) → num` | how many dimensions it was created with. On anything that is not a live array handle: the error `not a valid array handle` |
| `lbound(a@, dim) → num` | `1`, always — arrays are base 1. The dimension argument is required and ignored, so `lbound(a@, 99)` is still `1`; use `ubound` when you want a dimension actually checked |
| `ubound(a@, dim) → num` | the size of that dimension, base-1 so also its highest legal index. A dimension below 1 or past `ndims` is the error `ubound: no such dimension`, not `0` |
| `arraysize(a@) → num` | the total number of elements, the product of all dimensions |
| `arraytype(a@) → num` | the element-kind code: `0` numeric, `1` string, `2` pointer, `3` integer, `4` boolean |
| `arraytypename$(a@) → str` | the same answer as a word: `"numeric"`, `"string"`, `"pointer"`, `"integer"` or `"boolean"` |

### Read and write elements

All of these take the array first and are base 1. An index is rounded to a whole
number (`a@[2.6]` is element 3), and one too large to be an index is rejected by
the bounds check rather than wrapped into a valid one.

| function | what it answers |
| --- | --- |
| `narr_set@(a@, i [, i [, i]], value) → handle` | writes a numeric element and answers **the array**, so the call chains. Wrong index count, out-of-range index or bad handle: the corresponding error, and nothing is written |
| `narr_get(a@, i [, i [, i]]) → num` | the element. On a string array it answers **the string**, unconverted — the read is kind-agnostic, not coercing — and `n = narr_get(s@, 1)` then fails at the assignment with *cannot store string into number variable* |
| `iarr_set@(a@, i [, i [, i]], value) → handle` | writes an integer element, rounding as `x% = value` does, and answers the array |
| `iarr_get%(a@, i [, i [, i]]) → int` | the element |
| `sarr_set@(a@, i [, i [, i]], value$) → handle` | writes a string element and answers the array. A value that is not a string is refused (called with a number it matches no signature: *no function*, `err()` 4); the bracket form refuses it with a type mismatch |
| `sarr_get$(a@, i [, i [, i]]) → str` | the element; `""` for a slot never written, which is a real answer and not a signal of failure. On a numeric array it answers the number, unconverted, and the mismatch surfaces at the store |
| `barr_set@(a@, i [, i [, i]], value?) → handle` | writes a boolean element and answers the array |
| `barr_get?(a@, i [, i [, i]]) → bool` | the element. Its name says that it is a boolean, so on an array of another kind `if barr_get?(a@, 1) then` is refused while the program runs |
| `parr_set@(a@, i [, i [, i]], value@) → handle` | stores a handle in a handle array and answers **the array**, not the handle stored. The array does not take ownership of what it holds |
| `parr_get@(a@, i [, i [, i]]) → handle` | the stored handle; the nil handle `0` for a slot never written. Nil is not an array, so passing it on gets `not a valid array handle` |

### Bracket sugar, and handles themselves

| function | what it answers |
| --- | --- |
| `arr_get(a@, i [, i [, i]]) → value` | what `a@[i]`, `a@[i, j]` and `a@[i, j, k]` compile to. One implementation for every element kind, reading the array's own kind |
| `arr_set@(a@, i [, i [, i]], value) → handle` | what `a@[i] = v` compiles to, for a value of any kind; a value of another kind than the array's is refused with a type mismatch and nothing is written. It answers the array, like the typed setters. What makes `a@[i] += 1` evaluate the index exactly once is not this return value — the compiler duplicates the handle and the indices on the stack and discards whatever the call answers |
| `arr_free(a@) → num` | releases the array and revokes its handle, answering `1`. Freeing the same handle twice is **the error `not a valid array handle`**, not a quiet `0` — ids are never reused within a run, so a stale handle stays detectably stale. Freeing is optional: every handle is released at the end of the run |
| `ishandle?(h@) → bool` | whether the handle names something that is still there: `false` for the handle 0, which is what a record's `@` field starts with, and for one that was freed |
| `pointer@(n) → handle` | relabels a plain number as a handle value **without creating anything**. It exists so tests can prove that a library validates a handle instead of dereferencing it: `ndims(pointer@(305419896))` answers the error `not a valid array handle` on every platform, where following the address would be a crash |

## A worked example

A frequency table kept as two parallel arrays — labels in a string array, counts in
a numeric one — walked with the bounds the arrays themselves report rather than a
length the program has to remember.

```basic
' A frequency table: labels in a string array, counts in a numeric one,
' both walked with the bounds the arrays themselves report.

label@ = sdim@(4)
count@ = dim@(4)

label@[1] = "apple"
label@[2] = "pear"
label@[3] = "plum"
label@[4] = "fig"

' a fresh numeric array is already all zeros, so these just add
count@[slot_of("pear")] += 3
count@[slot_of("fig")] += 1

println "indices run "; lbound(count@, 1); " to "; ubound(count@, 1)
for i = 1 to arraysize(count@)
  println label@[i]; " "; count@[i]
next
println arraytypename$(label@); " labels, "; ndims(count@); "-dimensional counts"
println "type code "; arraytype(count@); ", long form reads "; narr_get(count@, 2)

freed = arr_free(count@) + arr_free(label@)
println "freed "; freed

function slot_of(want$)
  for j = 1 to ubound(label@, 1)
    if sarr_get$(label@, j) = want$ then return j
  next
  return 0
end function
```

```
indices run 1 to 4
apple 0
pear 3
plum 0
fig 1
string labels, 1-dimensional counts
type code 0, long form reads 3
freed 2
```

Two things worth noticing:

- **`count@[slot_of("pear")] += 3` calls the helper once.** The compiler needs the
  handle and the index twice — to read the element and to write it back — and
  copies them on the stack instead of emitting the index expression a second time.
  An implementation that re-evaluated it would update a different element from the
  one it read, silently; `tests/suite/44_syntax_compound_arrays.bas` exists to keep
  that honest.
- **The loop asks the array, not the program.** `lbound` and `arraysize` mean the
  bounds cannot drift out of sync with the `sdim@(4)` above them, which is the
  practical reason `lbound` is a function answering a constant rather than a `1`
  the reader has to trust.

## Notes

- **37 names, 97 registry entries.** Most names are registered several times, once
  per arity or per value kind, and every one of those entries points at the same
  variadic implementation. `arr_set@` alone accounts for twelve of them: three index
  counts times four kinds of value, since a number and an int% are one kind there.
- **Handles are ids, not addresses.** A handle is an opaque `Int64` issued by the
  engine's registry (`engine/PhosphorHandles.pas`), which is what lets every
  function here answer `not a valid array handle` for a fabricated or freed one
  instead of dereferencing whatever it was given — recoverable on Windows, a hard
  crash on Linux and Android. The first handles of a run are 1, 2, 3, and it is
  tempting to read an id as a row number. It is not one: since 2026-09-10 the
  registry recycles the storage a freed handle used, and an id carries a
  generation alongside the slot so that recycling cannot reissue it. A program
  that creates and frees many handles will see large ids, and that is the
  never-reused promise being kept rather than broken. Do not compute with a
  handle or store one across a run. `=` and `<>` between two say whether they are the
  same handle; `<` and `>` are refused.
- The language side of arrays — the bracket syntax, `a@[i] += 1`, and how an array
  handle moves through variables and function arguments — is described in
  [language-reference.md](../language-reference.md); the one-line catalogue entry
  for each name is in [function-reference.md](../function-reference.md).
