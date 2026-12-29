# Stage 0: a more comfortable language — design

Status: **approved by the owner on 2026-12-28**, the dot on condition that it can never
be confused with a number (see "The dot and numbers"). The first step of
[charts, images and games](2026-12-28-charts-and-games-design.md).

## Intent

Phosphor can hold a game's data today, in dictionaries and arrays, but the code to
reach it is long: `dict_set@(e@, "x", dict_get(e@, "x") + 2)`. This stage makes that
`e@.x += 2`, and removes the other places where the syntax makes a program longer than
the idea. It serves every program, not only games.

**Rule: nothing that compiles today changes meaning.** Every form below is a compile
error now. The new words (`type`, `endtype`, `sub`, `endsub`, `each`, `in`) are words
only in the position shown, so a variable called `type` or a label `sub:` still works.

**Non-goals.** Classes, methods, inheritance, records passed by value, operator
overloading, type inference.

## Approaches, for the records

| | For | Against |
|---|---|---|
| **A record is its own kind of handle, fields by position (chosen)** | checked names and kinds; as quick as an array element | new opcodes |
| `.` as sugar over a dictionary | little work | a misspelt field is a new key, silently; slower |
| Parallel arrays, as today | nothing to do | the program stays hard to read |

## 1. Records

```
type enemy
  x, y
  speed = 2
  name$ = "bat"
  alive? = true
  picture@
endtype

e@ = enemy@()                  rem every field at its default
b@ = enemy@(100, 50)           rem the first fields, in order; the rest at default
e@.x += e@.speed
e@.name$ = "ghost"
println e@.name$; " at "; e@.x
```

- The suffix of a field is its kind, exactly as for a variable, and is part of its name.
- A default is an expression, worked out each time a record is made. Without one: 0,
  `""`, `false` or handle 0.
- `type` is written at the top level, before or after its use, and in an included file.
- `enemy@` becomes a function; a name already taken is a compile error.
- A record is a handle, as an array is: `b@ = e@` names the same record, and a function
  given one can change it. `record_copy@(e@)` makes another; `record_free(e@)` gives it
  back; `record_type$(e@)` answers `"enemy"`.
- `.` follows any handle and chains: `en@[i].x`, `e@.target@.x`, `boss@().name$`.
- A field no type declares is a compile error. A field this record does not have, or a
  handle that is not a record, is a catchable run-time error naming both.

The handle keeps its `@`, so it is `e@.x` and not `e.x`: `e` and `e@` are two variables.

### Records inside records

The owner asked for nesting, as JSON has it. A field that ends in `@` holds any handle,
so it holds a record, an array or a JSON value, to any depth:

```
type point
  x, y
endtype

type enemy
  name$ = "bat"
  pos@ = point@()              rem each enemy is born with its own point
  shots@ = pdim@()             rem and its own array
  target@                      rem handle 0 until something is put there
endtype

e@ = enemy@()
e@.pos@.x = 100
e@.target@ = enemy@()
e@.target@.pos@.x += 5
arr_push@(e@.shots@, point@(1, 2))
println e@.shots@[1].x
```

- One record can point at another of its own type (`target@`), so lists and trees work.
  A type whose default makes one of itself is a compile error: it would never end.
- `record_copy@` copies the fields; a handle in one still names the same thing, as in an
  array. `record_free` frees that record only.

### The dot and numbers

The owner asked whether `->` or `=>` would be safer. The dot is safe because the two
uses never meet:

- In a number, the dot comes after a digit and before a digit: `10.2`. `.5`, `10.` and
  `1.e5` are not numbers in Phosphor, and stay errors.
- In a field, the dot comes after `@`, `]` or `)` and before a letter or `_`. A field's
  name never starts with a digit.

So `e@.5` and `10.x` are errors, `a@[1].x` is element 1's field, and
`e@.x + 10.2` has one of each. These cases are tests, both ways.

## 2. Arrays that grow

The arrays there are, one-dimensional, gain:

```
shots@ = pdim@()                     rem empty; dim@() and sdim@() too
arr_push@(shots@, s@)                rem at the end
arr_insert@(shots@, 1, s@)
arr_remove@(shots@, i)               rem by position; the rest move up
arr_removeitem@(shots@, s@)          rem the first equal one; none is no error
s@ = arr_pop@(shots@)                rem arr_pop, arr_pop$ for the other kinds
arr_clear@(shots@)
```

`ubound(shots@, 1)` is the count, 0 when empty, so `for i = 1 to ubound(...)` is right.

## 3. `for each`

```
for each s@ in shots@
  s@.y -= 5
  if s@.y < 0 then arr_removeitem@(shots@, s@)
next
```

Over an array (the elements), a string list (the lines) or a dictionary (the keys, a
`$` variable). It walks the items there were when it began, so removing or adding
inside is safe. `break` and `continue` work as in `for`.

## 4. A boolean is a condition

```
if e@.alive? then ...
while game_step?(g@)
if not key_down?("left") and ready? then ...
```

A condition may be a name, field or call with the `?` suffix, or `true`/`false`. **A
number or a string alone is still refused**: that rule (docs/decisions.md, "Strict
boolean") catches `if x then` written for `if x = 1 then`, and it stays. Only its
boolean half is lifted, where there is nothing to misread. The test
that refused `if true then` (negative 08) becomes a positive one, by this
decision.

So the game functions that answer yes or no end in `?`: `game_step?`, `key_down?`,
`key_hit?`, `mouse_down?`, `pad_down?`, `sprite_hits?`, `sprite_playing?` and the rest.

## 5. Lines that go on

Inside `( )` and `[ ]` a line break is a space, as it already is in a JSON literal:

```
sprite_play@(hero@,
             1, 8,           rem walking
             12, true)
```

An opening bracket nobody closes is reported at the line that opened it. The REPL waits
for more lines, as it does for a block.

## 6. `sub`

```
sub explode(x, y) local i
  if x < 0 then return
  ...
endsub

explode(100, 50)
```

A function that answers nothing: the same parameters, `local` and recursion. `return`
takes no value, and using the call as a value is a compile error. `end sub` and
`end type` are accepted, as `end function` is.

## Performance

**A program is already compiled before it runs**: to bytecode, in memory by `run`, or to
a file by `compile`, which `pack` puts in the executable. No source text is read while
a program runs. Measured on 2026-12-28 on the owner's PC, whole process, best of 7:

| | |
|---|---|
| start-up alone | 26 ms |
| a program of 24,000 lines, from source | 85 ms |
| the same from its `.pbc` | 33 ms |
| 1,000 objects moved and tested, one frame, arrays | 0.4 ms |
| the same with dictionaries | 2.0 ms |

A frame at 60 a second lasts 16.7 ms. So reading the source is not where the time is,
and the gain to seek is in the running program:

- A field is resolved to a position when the program is compiled, not looked up by name
  each time. **Target: the 1,000 objects above with records cost no more than 0.6 ms.**
- New instructions get the fast path arithmetic already has (`engine/PhosphorFast.pas`),
  and the ordinary path stays as the definition, compared by `tests/probe_fast.lpr`.
- With SDL3 the picture is the GPU's work; BASIC sends positions, not pixels.
- A program using these features is written as `.pbc` version 3. Others keep the version
  they have, so older files and older programs keep working.

Native code is not proposed now. The frame above is measured again at the end of
stage 3, on a real game; if the VM is then what limits it, that is the next design.

## Proof

- Each form: a suite test, its misuse in `tests/negative/` with its reason, and the
  same program run from `.pbc` and in both VM modes with equal output.
- Every existing `.bas` compiles to the same bytecode as before, byte for byte.
- Removal inside `for each`; a freed record in an array; deep chains; growth against
  the run's budget; a record type used before its declaration and across `include`.
- A benchmark for records beside the existing ones.
- The language reference, function reference, getting started, decisions, the playbook
  and the changelog, in English, in the same increment.

## Order

Conditions, lines and `sub` first (small, independent); growing arrays and `for each`;
then records. The example contact manager is not rewritten: old code must keep working,
and it is the largest proof that it does.
