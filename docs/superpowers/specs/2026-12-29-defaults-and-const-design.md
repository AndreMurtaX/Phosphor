# Default values, LOCAL with a value, and CONST in a routine — design

Status: **for the owner's review; nothing is built.** The rules for default values and `local`, and
leaving `BYREF` and `BYVAL` out, were agreed on 2026-12-29. The part on `const` answers his question of the
same day and is a proposal.

## Intent

A routine with five arguments, four of them nearly always the same, is written today as two routines
or called with four numbers nobody reads. A scratch variable that begins at 10 takes a line of its
own. And `const` in a routine does something no other BASIC does, without saying so.

```
function test(a%, b, c?, s$ = "Test") local v% = 10
sub routine(a% = 10, b = 37.45, s$ = "Test 1 2 3") local i%, j%
```

**Non-goals.** Leaving out an argument in the middle (`f(1, , 3)`), arguments by name, `BYREF`,
`BYVAL`, expressions in a `const`.

**Anti-goals.** A program that works today and compiles to other bytes, except where the `const`
section says so. A mistake that is silent.

## Approaches

| | For | Against |
| --- | --- | --- |
| **One entry for each count of arguments, one body (chosen)** | the constructor of a record type does it already; no new instruction, no new `.pbc` version; `callfunc` and window events work, since they too look for a name and a count | a call to such a routine runs one or two jumps more |
| The caller fills in what is missing | no jump | a routine may be declared after its call, or in another file: the caller does not know the defaults yet |
| The machine is told how many arguments came | one entry | a new instruction, a new `.pbc` version, and a test in every call |

## Default values

1. A parameter may be followed by `=` and a value. After the first that has one, all must have one.
2. The value is any expression. It is worked out **at each call** that leaves the argument out, from
   left to right, and not at all when the argument is given.
3. It may use global names and the parameters before it: `sub box(w, h = w)`. Using its own
   parameter, a later one, or a `local` of the routine is refused by the compiler; read as a global
   variable it would be 0 without a word.
4. It is stored as an assignment stores: `a% = 2.5` holds 2. A literal that cannot be stored, as in
   `s$ = 5`, is refused by the compiler; any other value, at the call.
5. `f(a)` and `f(a, b)` may still both exist. When one has defaults and both would answer the same
   count of arguments, the second is refused, with the line of the first.
6. A routine of the program goes before one of a library with the same name and count, as today. With
   defaults this holds for every count it answers.
7. An error in a default is an error on the routine's line. `resume next` goes on with the next
   default, as in a record type.

## LOCAL with a value

`local` takes the same `= value`, for any of its names. The values are stored at each call, after the
parameters, from left to right, and may use the parameters and the locals before them. Using a later
local is refused. A name without a value begins at 0, `""` or false, as today. It is not a `STATIC`:
nothing is kept from one call to the next.

## A clearer message

A call with the wrong count says `no function f:%` today. When the program has a routine of that
name, it will say what it takes: `f takes 1 to 3 arguments, and was given 4`. The number that `err()`
answers does not change.

## CONST

### What it does today

Every line was run on 2026-12-29.

| Program | Answer | |
| --- | --- | --- |
| `const K = 3` in a function, `println K` outside | 3, even if the function is never called | the name leaves the routine |
| `const K = 1` in `f`, `const K = 2` in `g` | both are 1 | **the second is ignored, in silence** |
| `const K = 3`, later `const K = 4` | 3 | the same |
| a parameter `k`, then `const k = 5` in the routine | the parameter | the same |
| `println K`, then `const K = 3` | 0 | **a variable until its line**, in silence |
| a function that uses `K`, written above `const K = 3` | 0 | the same |
| `const K = 3` inside `if false then` | 3 | it is for the compiler; nothing "runs" it |
| a parameter or a `local` with the name of a constant | the parameter or local | right, and stays |
| `K = 4`, `K += 1`, `read K`, `swap K, x`, `for K = ...` | refused by the compiler | right, and stays |

### Is a constant of a routine worth it? Yes

It is accepted there already and does the wrong thing. In QuickBASIC and the BASICs after it, a `const`
inside a `sub` belongs to that `sub`, so that is what a person expects. The choice is between
refusing it and making it true; making it true costs the compiler a little and the machine nothing, for
a constant is replaced by its value before the program runs.

### The rules proposed

1. Outside a routine, a constant is of the whole program from its line on, routines included.
2. Inside a `function` or `sub`, it is of that routine only, from its line to the end of the routine. It
   hides a global constant or variable of the same name there.
3. A second `const` for the same name in the same place is refused, with the line of the first, whatever
   its value (the owner's word, 2026-12-29). So is the name of a parameter or `local` of the routine. A
   file included twice is read once, so its constants are not declared again.
4. A name used first and declared `const` afterwards is refused, with the line of the first use. This
   includes a use inside a routine written above. In the REPL each entry stands alone, so a
   name printed before may still be declared.
5. A name that is a constant of some routine, and outside is read and never given a value, is refused:
   `K is a constant of f, and is not known here`.
6. The value stays one number or one text.

### What changes for programs that exist

Those that rule 3, 4 or 5 refuses declared a constant twice, were getting a value other than the one
written, or used a routine's constant outside it. They stop at compile time, with the line. **One case changes its answer without a
message:** a global variable `K` given a value *before* a routine that declares `const K`, and read after
it. It answered the constant; it will answer the variable. No `.bas` file in this repository
has a `const` inside a routine.

## Documentation

- A section of its own in `docs/language-reference.md`, **CONST in detail**: what a constant is
  (a value put in place by the compiler, not a variable that is locked), where it is seen, with a program
  and its output for each rule; what cannot be one (an expression, true or false, a handle)
  and what to write instead; why `if` does not matter; each error message and its cure.
- In it, a table for who comes from another BASIC: `const` in a `sub`, expressions, several in one
  line, `static`, and what `BYREF` and `BYVAL` become here: plain values are copied, while arrays,
  records and dictionaries are shared, and a record returns several answers.
- *Functions & LOCAL* and *SUB* gain the default values; the quick reference, `docs/embedding.md`
  (a host may call with fewer arguments), the tutorial, the changelog and the playbook follow.

## What must be proven

- Programs without the new forms compile to the same bytes: all of the tests, examples and benchmarks,
  old compiler against new. Calls to routines without defaults cost the same (`scripts/bench.py`).
- Every count of arguments, for `function` and `sub`, called directly, by `callfunc`, by a window
  event and by a host; before and after the declaration; recursive; from an included file.
- Every refusal has its negative test, with the reason, and each is seen failing without the rule.
- An error in a default, with `on error` and `resume next`; `return` and the end of the body from every
  entry; stepping into and out of such a routine in the debugger; the profiler's count as one routine.
- A program saved as `.pbc` gives the same answers.
- Windows, Linux, the Mac mini and CI.

## Order

1. Default values and `local` with a value, with the clearer message.
2. `const`.
3. The documentation is finished with each, and a last reading compares it with what runs.

Each step is judged by adversarial judges, by rules written before it begins.

## Seen on the way, not part of this

Two routines with the same name and the same count of arguments are accepted, and the first is the one
called. In the REPL this means that a function typed again keeps its old body.
