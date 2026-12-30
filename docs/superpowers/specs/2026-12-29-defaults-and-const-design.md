# Default values, LOCAL with a value, and CONST in a routine — design

Status: **approved by the owner on 2026-12-29, being built on the branch `defaults`.** Default values,
the header of a routine, `const` in it and the refusal of endless calls were settled with him one by one.
Nothing goes to `main` before he says so.

## Intent

A routine with five arguments, four of them nearly always the same, is written today as two routines
or called with four numbers nobody reads. A scratch variable that begins at 10 takes a line of its
own. And `const` in a routine does something no other BASIC does, without saying so.

```
function test$(age, name$ = "Stranger") local i, j const PI = 3.1415, GREET$ = "Hello "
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
   `s$ = 5` or `n% = 1e300`, is refused by the compiler; any other value, at the call.
5. `f(a)` and `f(a, b)` may still both exist. When one has defaults and both would answer the same
   count of arguments, the second is refused, with the line of the first.
6. A routine of the program goes before one of a library with the same name and count, as today. With
   defaults this holds for every count it answers.
7. An error in a default is an error on the routine's line. `resume next` goes on with the next
   default, as in a record type.

## The header of a routine

What belongs to a routine is declared in its header: the parameters, then its locals, then its
constants. The last two may be on the line of the `function` or `sub`, or on lines of their own right
below it, or some here and some there.

```
sub routine(a, b)
' the size of the screen
local x, y
local count% = 0
const WIDTH = 320
const HEIGHT = 200

  x = a
end sub
```

1. The header ends at the first statement. Empty lines and comments are not statements. After it,
   `local` and `const` are refused, with words that say where they belong.
2. There may be several lines of each. All of `local` comes before all of `const`.
3. A name is declared once in a header, whether as parameter, local or constant. `local` and `const`
   begin a declaration only when a name follows, right after the `)` too: `function f(k) local = k`,
   refused before, assigns to a variable called `local`.
4. The constants hold in the whole header, above their line too, for the compiler knows their values:
   `local r = PI * 2` may stand above `const PI = 3.1415`. The parameters' default values may use them.

## LOCAL with a value

`local` takes the same `= value`, for any of its names. The values are stored at each call, after the
parameters, from left to right, and may use the parameters and the locals before them. Using itself or a
later local is refused. When the last name of the line has a value, what follows it on that line is a
`:` or a `const`. A name without a value begins at 0, `""` or false, as today. It is not a
`STATIC`: nothing is kept from one call to the next.

## A call without end

The value of a local is worked out in every call, before any `if` that could stop. So a local whose value
calls its own routine can never end, and the compiler refuses it: `calling 'average' would call it again,
without end: the value of local 'n%'`. The same goes for a ring, where the header of `f` calls `g` and the
header of `g` calls `f`; the constructors of record types have this check already.

A default value counts only when the call leaves its argument out: `function f(a, b = f(a, 1))` ends, and
is accepted. A call in the body of a routine is never refused, for an `if` may stop it. What the compiler
cannot see (`callfunc`, or a ring that goes through a body) meets the limit of call depth, as today.

## A clearer message

A call with the wrong count says `no function f:%` today. When the program has a routine of that
name, it will say what it takes: `f takes 1 to 3 arguments, and was given 4`. When the library has a
function of that name too, the counts of the program's routine alone would be half of the truth: if the
library does not take that many either, the message says both, and if it does, the message stays as it
was, for then it is the kinds that are wrong. `phosphor compile --check` judges in the same way. The number that `err()` answers does not change.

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

### The rules

1. Outside a routine, a constant is of the whole program from its line on, routines included. One `const`
   may declare several, with commas: `const A = 1, B = 2`.
2. In the header of a `function` or `sub`, it is of that routine only. It hides a global constant or
   variable of the same name there.
3. A `const` in the body of a routine is refused.
4. A second `const` for the same name in the same place is refused, with the line of the first, whatever
   its value. A file included twice is read once, so its constants are not declared again.
5. A name used first and declared `const` afterwards, outside a routine, is refused with the line of the
   first use. This includes a use inside a routine written above. In the REPL each entry stands
   alone, so a name printed before may still be declared.
6. A name that is a constant of some routine, and outside is read and never given a value, is refused:
   `'K' is a constant of 'f', and is not known outside it`.
7. The value stays one number or one text, and there must be one. A sign goes before a number only:
   `const A$ = -"x"` was accepted without the sign, and is refused.
8. A debugger sees what the line sees: `evaluate` and a condition know the constants of the routine where
   the program stands, and a parameter or a local before a constant of the program that it hides.

### What changes for programs that exist

Programs that the rules refuse declared a constant twice, got a value other than the one written, or used
a routine's constant outside it. They stop at compile time, with the line. So does a header that
declares one name twice, as `f(a, a)` or a local called as a parameter: the second was ignored. **Two cases change their answer
without a message.** A second `const` of the same name in another place, in another routine or in a routine
under one of the program, was ignored and is obeyed. And a global variable `K` given a value *before* a routine whose header declares
`const K`, and read after it. It answered the constant; it will answer the variable. No `.bas` file in this
repository has a `const` inside a routine.

One thing beside the header is accepted that was not: in a `{ }` literal a line may end between a key and
its `:`, so that the rule about line breaks has no exception there.

## Documentation

- A section of its own in `docs/language-reference.md`, **CONST in detail**: what a constant is
  (a value put in place by the compiler, not a variable that is locked), where it is seen, with a program
  and its output for each rule; what cannot be one (an expression, true or false, a handle)
  and what to write instead; why `if` does not matter; each error message and its cure.
- In it, a table for who comes from another BASIC: `const` in a `sub`, expressions, several in one
  line, `static`, and what `BYREF` and `BYVAL` become here: plain values are copied, while arrays,
  records and dictionaries are shared, and a record returns several answers.
- **Every page that shows or explains a routine is read again**, not only searched: the owner's word of
  2026-12-29 is that these pages must be without fault before the PhosphorIDE is taken up. The grammar
  of the header is written once, exactly, for the IDE to follow.
- *Functions & LOCAL* and *SUB* gain the header and the default values; the quick reference, `docs/embedding.md`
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

1. The header on several lines, default values and `local` with a value, with the clearer message and the
   refusal of a call without end.
2. `const`.
3. The documentation is finished with each, and a last reading compares it with what runs.

Each step is judged by adversarial judges, by rules written before it begins.

## Seen on the way, not part of this

Two routines with the same name and the same count of arguments are accepted, and the first is the one
called. In the REPL this means that a function typed again keeps its old body.
