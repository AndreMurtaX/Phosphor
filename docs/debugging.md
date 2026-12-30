# Debugging a Phosphor program

Two ways to drive one mechanism. **In the terminal**, which is what you use now;
**over a socket**, which is what an editor attaches to. Both guarantee the same
thing, and it is the guarantee worth attacking first: **a program produces exactly
the same output with or without a debugger attached.**

The session goes to **stderr**. The program's own output goes to **stdout**. So
`phosphor debug x.bas > out.txt` captures the program and nothing else.

---

## The program used below

Save it as `demo.bas`. The line numbers matter in the examples, so copy it as it is.

```basic
' a small program with a function, to watch the debugger walk
total = 0

function dobro(n) local r
  r = n * 2
  return r
end function

for i = 1 to 3
  parcela = dobro(i)
  total = total + parcela
  println "i="; i; " parcela="; parcela
next

println "total="; total
end
```

---

## Starting it

```text
phosphor debug [--stop-at-entry] [--break N,N] <file.bas>
```

With no `--break` it stops on the first statement. With `--break` it stops only
where you said, unless you also pass `--stop-at-entry` -- anywhere on the line:
until 2026-10-09 `--stop-at-entry --break 9` lost the entry stop that
`--break 9 --stop-at-entry` kept. `--no-stop-at-entry` says the opposite, and
the two together are refused (exit 2). **`--break` may be repeated and the lists
add up**: `--break 9 --break 7` arms both lines (a second `--break` used to
replace the first list in silence). `--port` is single-valued, and a second one
is refused (exit 2) rather than taking over. docs/decisions.md has every flag's
rule and why.

`--break` counts the lines of the program itself. Stepping goes into an
[included](language-reference.md#several-files-include) file, whose name and text
are then shown; over a socket, `setBreakpoints` takes that file's `path` and its own
lines, and each file's set is replaced separately.

A file whose name starts with `-` is named after `--`:
`phosphor debug -- -report.bas`. That `--` names the file and ends nothing
else -- debug's own options are still read after it -- so the program's
arguments follow a second one: `phosphor debug -- -report.bas --break 9 -- -v`.

| key | what it does |
| --- | ------------ |
| `s` | step into — one statement, and *into* a call if the line has one |
| `n` | step over — a call on this line runs to completion |
| `o` | step out — run until the current function returns |
| `c` | continue to the next armed line |
| `w` | the call stack |
| `v` | variables: the stopped frame's locals, then the globals |
| `l` | list the source around here |
| `q` | stop the program (a clean stop, like `end`) |
| `h` | help |
| Enter | repeat the last command |

---

## Five things to try, with what you should see

### 1. Step into a function and watch the depth change

Run `phosphor debug demo.bas` and press `s` four times.

```text
-- entry at demo.bas:2  (depth 0)
    2 | total = 0
(dbg) s
-- step at demo.bas:4  (depth 0)
(dbg) s
-- step at demo.bas:9  (depth 0)
    9 | for i = 1 to 3
(dbg) s
-- step at demo.bas:10  (depth 0)
   10 |   parcela = dobro(i)
(dbg) s
-- step at demo.bas:5  (depth 1)
    5 |   r = n * 2
```

**depth 0 → 1** is the debugger having entered `dobro`. Without it, the step did
not step in.

### 2. Read the stack and the variables from inside the function

Still stopped on line 5, press `w` and then `v`.

```text
(dbg) w
#0  dobro()   line 5
#1  <top level>
(dbg) v
locals of dobro()
   n                    1
   r                    0
globals
   total                0
   i                    1
   parcela              0
```

`n = 1` is the parameter. `r = 0` because line 5 **has not run yet** — the debugger
stops *before* a statement, not after. The globals are listed beside the locals
because in this language an undeclared name inside a function **is** a global, so a
pane that hid them would hide most of what a function touches.

Every name is shown **as the program spells it**. Had `demo.bas` declared
`function Dobro(N)`, the stack would say `Dobro()` and the list `N` — a global as
it is first written, a parameter or `local` as declared, a function as its header
spells it. The language is still case-insensitive: the spelling is only what you
are shown, and `evaluate` finds `TOTAL`, `total` and `Total` alike.

### 3. Step out and see the result already computed

```text
(dbg) o
-- step at demo.bas:11  (depth 0)
   11 |   total = total + parcela
(dbg) v
globals
   total                0
   i                    1
   parcela              2
```

The function ran to completion and returned: `parcela` is 2. `total` is still 0,
because line 11 is the statement about to run, not the one that ran.

### 4. A breakpoint inside a loop

```text
phosphor debug --break 11 demo.bas
```

Press `c` three times. It must stop **once per pass**, with `parcela` reading 2,
then 4, then 6. One stop would mean the breakpoint is not re-arming.

### 5. With no terminal it must not wait

```text
phosphor debug demo.bas < /dev/null        # NUL on Windows
```

It says once that there is no terminal, runs the program to the end, and exits 0.
A debugger that waits here would hang any script or test runner that invoked it —
the same shape as the REPL trap, which is why this one is asserted in block Q of
`scripts/test.{ps1,sh}`.

---

## What would be a defect

Worth aiming at, because these are what the engine promises.

**The program's output changing.** Compare `phosphor demo.bas` with
`phosphor debug demo.bas < /dev/null`: both must print `i=1 parcela=2 … total=12`,
byte for byte. A debugger that moves the program it is debugging is the worst
failure available here, and it is asserted three ways — detached, attached and
answering *continue*, attached and stepping — over 936 generated programs in
`tests/probe_sweep.lpr`.

**A value reading wrong, or under the wrong name.** Names carry their type suffix,
because in Phosphor the suffix is part of the name: `count%` and `count$` are two
variables. Values are rendered as `print` would render them.

**Stopping on a line you did not ask for, or not stopping on one you did.** A line
with no executable statement — a comment, a blank line, `end if` — has nowhere to
stop, and a `--break` on it simply never fires.

A `function` or `sub` line is stopped on **once**, when the program goes past the definition on
its way down, and never when the routine is called, even when default values are worked out
there. That stop is of no use, so an editor is told that its breakpoint there is not installed.
(A line that has a statement of the body too, `sub hi() : println "hi" : end sub`, is stopped on
for that statement, in the terminal and in an editor.) A `local n = …` on a line of its own below
the `sub` line is a line like any other: the debugger stops on it in each call, before the value
is stored, and once for each value when the line has several, as in `local a = 1, b = 2`. A `const` of the program is a place to stop, although nothing happens there; a `const`
in the header of a routine is not.

**A `.pbc` being accepted.** Bytecode carries no source and no variable names, so
`phosphor debug x.pbc` is refused with that reason rather than run half-blind.

---

## Over a socket

The protocol is `docs/debug-protocol.md` in the PhosphorIDE repository. **The editor
listens and the debuggee connects**, which is the direction a host implementer gets
backwards first. One JSON object per line, UTF-8, terminated by a single `\n`.

```text
phosphor debug --port 5000 demo.bas
```

The quickest way to watch a whole session is the test, which stands in for the
editor and drives one:

```text
python tests/debug_protocol_test.py bin/phosphor.exe
```

It asserts more than 150 things across its sessions (the run prints the exact
tally) — `initialize` and its capabilities,
`setBreakpoints` before `launch`, **`setBreakpoints` per file** (a frame naming
another file changes nothing here, and this file spelled another way — a `..`
detour, another case, a hard link, a symlink — still takes its marks), a command
refused in the wrong state, the stop at
the armed line, `stackTrace` with frame 0 innermost and `(main)` outermost,
`variables` with name/value/kind/scope, `evaluate` over globals, locals, a
shadowed name, a const and an array element — and twelve strings it must refuse,
`continue` once per loop pass, `exited` with the code, `pause` on a
program that never stops on its own, a one-line loop body stopping once per pass,
**a breakpoint on the first executed statement**, and **a line on every frame of a
recursion** — and that the program's own stdout is untouched by all of it.

**The `lines` in a `setBreakpoints` reply are exactly what is armed.** A line no
breakpoint can bind to — a comment, a blank line, `end if`, and a `function`
header — is left out of the reply and is not armed either; until 2026-10-07 a
header was left out of the reply and armed anyway, so the program stopped on a
line the editor had been told had no breakpoint. An element that is not an
integer is dropped, a JSON number with a fraction or an exponent included:
`1.5` used to arm line 2, and `1e300` killed the debuggee.

**Three of the specification's sentences this host did not keep until 2026-10-08**
(ledger n5), each now pinned by a session of the test:

- **`initialize` is the first frame, and nothing else is answered before it.** A
  command sent before it is refused with an error naming `initialize`, and so are
  a second `initialize`, a second `launch`, and `pause` or a resume before
  `launch`. Until then a `setBreakpoints` before `initialize` was installed, a
  `launch` before it was remembered -- so the program started the moment
  `initialize` arrived -- and a second `launch` acknowledged a start that never
  happened. `disconnect` is still valid in every state.
- **An `error` event says why.** A frame that does not parse, or parses to
  something that is not an object, ends the session as before, and the event now
  carries `text` -- "did not parse as JSON", or which JSON type it was. The frame
  itself is not quoted: it is the peer's bytes, and a cut inside a UTF-8 sequence
  would make the error unreadable too.
- **A `BREAKPOINT` statement is a `trace` event** -- `text`, `line`, `path` -- and
  no longer a line on stderr, which the editor never saw. The text is the console's
  report without its `phosphor: file:line: breakpoint: ` prefix, under the same
  three ceilings, and it still fires only under `trace 1`. Once the editor has
  detached (`disconnect` with `terminate:false`, or a closed socket) the program's
  later `BREAKPOINT`s are the console's again, on stderr.
- **A frame already read when the program ends is answered**, which is the
  disconnect rule of 2026-10-05 at the other way a session ends: `disconnect`
  `ok`, anything else refused as having arrived after the program exited. The
  VM drains its inbox only at a statement boundary, and after the last one there
  is none, so a query sent behind a `continue` from the last statement was freed
  unanswered. Found on Linux, where a two-statement program finished before the
  second of two back-to-back frames was drained.

**And four more the same day, from a second adversarial round:**

- **A request carries a positive integer `seq`, and a frame that does not is not
  a request**: an `error` event says so and the session ends. `1e300` used to kill
  the host (exit 3, fpjson rounding a float), `1.5` was answered as `2` and a
  missing seq as `0`. A `frame` that is not an integer is refused the same way.
- **The socket closes when the session does** — after an `error` event, after a
  `disconnect` of either kind, after a closed connection. It used to stay open
  until the program ended, so the editor waited behind it while a program it had
  been told was stopped ran on.
- **A frame over 1 MB is reported** as an `error` event before the close, while the
  program runs as well as while it is stopped; it used to end the session in
  silence. The session ends by closing the send side only, so the editor reads
  that last event before the end of the stream: closing both sides with its bytes
  still unread made Windows reset the connection and drop the event, one run in
  eight. **Nothing the editor sends after that is acted on**: with the read side
  still open, a `disconnect terminate:true` sent after a detach used to kill the
  program the detach had let go to run to its end.
- **Every frame is UTF-8.** A string holding bytes that are not — `bytestr$(255)` —
  went out raw, which a strict editor must refuse; each such byte is written as
  the four characters `\xFF` instead. That is for display and cannot be undone: a
  string that already holds those four characters looks the same.

**And two from the round of 2026-10-09, about what a frame's bytes can do before
any field of it is read:**

- **A frame may nest at most 256 levels deep**, and one that nests deeper is
  refused like a frame that does not parse: an `error` event whose text names the
  limit, and the session ends. The parser itself counts, as it opens each array
  or object, and refuses the 257th -- because fpjson parses by recursion and
  frees the tree by recursion: about 120 KB of `[` killed the debuggee, and
  800 KB crashed it with an access violation, both well inside the 1 MB frame
  limit. 256 is the ceiling `json_parse@` already puts on a document
  (docs/libraries/json.md), for the same reason; a real frame nests three levels
  at most. What counts is what the parser actually reads: brackets inside a
  string are text, and only the first JSON value on the line is read. The same
  bound guards the frames answered after a session ends, which went through a
  second, equally unbounded parse. (Until round 3 of 2026-10-09 the depth was
  judged by a scan of the text in front of the parser, and the two disagreed:
  fpjson's lexer works by lines, and after a bare CR inside a string it
  re-reads the rest of that string as tokens, so `["` + CR + `,[[[…["` was shallow
  to the scan and 300000 deep to the parser, and crashed the host.)
- **No frame can be mistaken for the host's own bookkeeping.** The thread that
  reads the socket used to report "the connection closed" and "a frame was too
  long" as the one-byte lines `0x00` and `0x01`, in the same queue as the
  editor's frames -- so an editor (or anything on loopback) sending `0x00` and a
  newline detached the session in silence, and `0x01` drew a false "longer than
  1048576 bytes". Those two facts now travel beside the queue, not in it, and a
  one-byte frame of either is what it is: one byte that does not parse as JSON.

**`continued` is never sent, by design.** The specification sends it for a resume
the editor did not ask for, and every resume this host makes after a `stopped`
event is one the editor asked for or ends the session. Its silent resumes -- the
entry boundary it arms for itself, a breakpoint whose condition is false, a
boundary taken to read the socket -- each follow a stop the editor was never told
about, so there is nothing for a `continued` to correct.

The last two are there because PhosphorIDE found both by driving this host on
2026-09-16, and neither was visible to the 52 assertions that came before them.
A breakpoint on the first executed statement was answered installed and never
fired: this host always arms with stop-at-entry, because a stop is the only
thread-safe moment to take the running VM, and the engine tests entry BEFORE
breakpoints — so the first boundary was always an entry, and an entry the editor
had not asked for was resumed from in silence. It was never "line 1": every
fixture anyone writes opens with a comment, so it was line 2 that could not be
stopped on, and nobody noticed for a year.

It is Python rather than Pascal on purpose: the other end of this protocol is a
separate program in a separate repository, and a test written in the host's own
language could agree with the host about something the specification does not say.

### `evaluate`, and what it will not do

**`evaluate` reports `true` as of 2026-09-17**, and the paragraph it replaces was
right about the engine and is still right: there is no side-effect-free expression
entry point in here, and there is no new one. What changed is that the host stopped
needing one.

The specification's rule is that a host which cannot guarantee an evaluation
changes nothing must say `false` rather than offer a half-safe one. This host can
guarantee it, in five steps, and the guarantee is checkable rather than promised:

1. **The whole source is compiled again with one line appended** — `<hidden> =
   (<expr>)`. Appending can only ADD names and instructions, so every global index
   and every instruction of the running program is where it was; that is the
   property `TPhosphorEngine.ReplRun` has rested on since the REPL existed
   (`PhosphorEngine.pas:117-131`), and it was checked over 154 real programs rather
   than assumed. It costs one compile: 0,9 ms on the mean of 7558 `.bas` files in
   the two repositories, 15,7 ms on the worst.
2. **The gate reads the EMITTED INSTRUCTIONS, never the text.** `expr` is a string
   an editor sends verbatim, and `total) : total = 99 : println (1` is a legal line
   whose middle statement writes a global. The compiler refuses most such smuggles
   — but by accident, on the trailing fragment failing to be a statement rather
   than on the payload, so balancing the tail gets them all past it. A comment
   defeats any scheme that neutralises the tail by appending a terminator. None of
   that is visible to a text rule and all of it is plain in the instruction
   stream, which may contain only opcodes that compute, and exactly one store: the
   last instruction, into the slot this host itself named. 39 hostile strings were
   measured against it.
3. **No call the user writes is performed**, which is what `capabilities.
   evaluateCalls: false` says out loud. `len(x$)` is refused along with all 1145
   registered names, because `TPhosphorRegistry` carries no notion of an effect —
   its whole answer is Found/IsHost/Func — so this host cannot tell `len` from
   `kill` and does not guess. `e@.x` is no call and answers. `a@[i]`, `s$[n]` and `s$[[n]]` DO answer too: they reach
   a call, but not one the user wrote, because the compiler lowers bracket syntax
   to `arr_get` / `strline$` / `strchar$` (the bracket branch of
   `TPhosphorCompiler.ParsePrimary` in `engine/PhosphorCompiler.pas`), and refusing them would mean a debugger that renders an array as `@1`
   in its variables pane and then declines to look inside it. Each is allowed only
   when the program defines no function of that name and arity: `opCall` asks
   `FindUserFunc` first, so a program defining `function arr_get(a@, k)` would turn
   `a@[1]` in a watch box into arbitrary user code. Removing that one guard was
   measured turning four protocol assertions red.
4. **It runs on a VM created for the request and freed with it** — no `OnOutput`,
   no `OnInput`, no `OnBreakpoint`, no `OnDebug`, its own step, time and memory
   ceilings — seeded from the stopped VM with every global, and then with the
   chosen frame's locals over the globals of the same name, which is the
   language's own shadowing rule rather than a second copy of it. A fresh VM has
   nothing to save and restore, which is not a smaller version of that problem but
   the absence of it: the alternative needed fifteen fields put back, a list that
   is a snapshot of what `ExecFrom` touches and has no test that is not a second
   copy of itself. A `const` is in no table of the running program, so the compiler is
   told which routine the frame is in: a constant of its [header](language-reference.md#the-header-of-a-routine)
   answers there and nowhere else, and a constant of the program that a parameter or a
   `local` hides does not. A condition is read as the routine of its line would read it.
5. **The handle registry is checked either side**, because it is the one piece of
   program state a fresh VM does not isolate — it is process-wide. If the count of
   live handles moved, no answer is sent.

What this bought that a hand-written evaluator would not: the language's own
precedence, including the two irregularities a re-implementation gets wrong.
`-2 ^ 2` is `-4` because `^` takes a PRIMARY base (`PhosphorCompiler.pas:1331-
1346`), `2 ^ 3 ^ 2` is 64 because it is left-associative, and `a < b < c` does not
chain because `ParseComparison` is an `if` and not a `while` (`:1378-1398`). A
second expression reader was built and checked against the engine over 77
expressions before this was chosen; it worked, and it was a second copy of a
language whose precedence is eleven private procedures with the operator sets
written inline. The sibling repository has spent three roadmap items on rules that
existed twice and drifted.

### A breakpoint with a condition

**`capabilities.conditionalBreakpoints` reports `true` as of 2026-09-17.**
`setBreakpoints` takes an optional `conditions` array, parallel to `lines` and read
by the same index, and a breakpoint whose condition is false is **not a stop**: the
program halts at the boundary as it always did, the condition is evaluated there,
and the editor is told nothing at all. No event, no round trip, no band, no
repainted panes.

**It is the same evaluator, and that is the point.** A condition and a watch cannot
come to disagree about what an expression means, because `EvaluateExpr` has exactly
one caller-visible behaviour and two callers. Everything the section above says
about the gate, the fresh VM and the refused calls is true of a condition word for
word -- including that `len(x$)` is refused, which is worth knowing before you type
one.

**Three answers, and each is a decision that could have gone the other way:**

- **A condition that does not COMPILE is refused in the `setBreakpoints` reply**,
  under a `rejected` key carrying the line, the condition and the host's own
  wording — and the breakpoint is then installed **unconditional**. Refusing at
  reply time is what lets an editor put the message beside the line while the
  person is still looking at it. Installing it unconditional is the lesser of two
  evils: a mark that is visible and never honoured is worse than one that fires too
  often. `rejected` is omitted entirely when there is nothing to reject, so a
  client that has never heard of it sees the reply it always saw.
- **A condition that compiles and then cannot be EVALUATED stops the program**, and
  the `stopped` event carries `text` saying why. A name out of scope at that line
  cannot be caught at reply time -- scope is a frame and there is no frame yet --
  so the choice is between stopping with an explanation and a breakpoint that
  silently never fires. The first puts the mistake in front of the person who made
  it, on the line they made it on.
- **A condition that is not a BOOLEAN is the same case.** `if` in this language
  refuses a non-boolean outright, so `i% + 1` as a condition is not a truthiness
  question a debugger gets to answer differently from the language it is debugging.

**Only a breakpoint stop is filtered.** A step that happens to land on a conditional
line stops, because the person asked to step and the condition is not about them;
so does an entry, a pause and an exception.

**What it costs, measured, and what is not done about it.** One condition is one
evaluation, and an evaluation is a compile. On a six-line program that is 0,039 ms
per hit -- 5000 hits in 196 ms, which is FASTER than the 5000 round trips the same
breakpoint would have cost unconditional. On a 606-line program it is **2,3 ms per
hit**: 2000 hits in 4,5 s, against 11,5 s for the same mark with no condition.

Half of that went away when the BASE source stopped being recompiled on every
evaluation -- it cannot change, `FSource` is written once -- which took the same
measurement from 4,3 ms to 2,3. The other half is the chunk itself, and it is **not
cached, deliberately and not by oversight**: a cache keyed on the expression would
take a hit to microseconds, and `TProgram.Patch` re-points the prologue's
`opPushConst` instructions at fresh constants so the kept program does not grow --
measured at zero instruction growth over 10000 correct evaluations. It is a known
piece of work with a proven technique, and it is not in this increment.

**A defect it found on the way.** `TPhosphorVM.Create` did not initialise
`FErrHandler`, and 0 is a valid pc, so a freshly created VM carried an `ON ERROR`
handler installed at instruction 0. `Run` resets it; `RunFrom` deliberately does
not, because a handler is part of a REPL session — so the hole was exactly a VM
created and then driven by `RunFrom`, which is what `evaluate` does and nothing
else did. It was invisible because what happened next depended on the program's
own text: one containing `end` reached that halt and `RunFrom` returned **True**
for a run that had faulted, with `LastError` empty. `probe_bytecode` now pins the
pair, with and without `end`, because a check on the second half alone passes with
the defect in place.

**The editor attaches.** PhosphorIDE drives this protocol end to end as of
2026-09-16 — start, breakpoints, step over/into/out, continue, a variables pane
and a call-stack pane — on Windows and on gtk2. That sentence used to read "the
editor cannot attach yet"; it is kept in the history because the contract was
written and agreed before either end could exercise it, which is what made two
independent implementations meet at all.

A second implementation is also the only thing that finds certain defects. Both
of the ones fixed on 2026-09-16 were reported by the editor's side, and both were
invisible from here: the assertions in this file all had a comment on line 1.

---

## Where the time goes: `phosphor profile`

```text
phosphor profile [--top N] <file.bas|file.pbc> [args...]
```

Runs the program as usual and then lists on stderr the lines that cost the most:

```text
phosphor: profile: 1802826 instructions on 8 lines, 188 ms
      %   instructions         runs       ms  line
   61.1        1101000       100100       16  app.bas:2  for i = 1 to n
   38.8         700000       100000        0  app.bas:3  s = s + i * 2
    0.0              7            1      172  app.bas:11  h$ = pbkdf2_sha256$(p$, salt$, 300000, 32)
```

- **instructions** are those of the bytecode, counted exactly: the same program with
  the same input gives the same numbers on any machine. The list is in this order. What
  a function runs is counted on the function's own lines.
- **runs** is how many times the line was started; for a loop, once per pass.
- **ms** is approximate — the clock it reads ticks every few milliseconds — and is
  there for the third line above: a library call is one instruction however long it
  takes. A line with 5% of the time is shown even when `--top` (20 by default) would
  leave it out.

A program that fails is profiled up to the failure. A host has the same numbers in
`eng.Profile` after a run with `eng.Profiling := True`.

## What a host can do without either of these

The seam is public, so an embedder can drive it from Pascal directly —
`TPhosphorEngine.OnDebug` is asked at a statement boundary and its answer says what
happens next, and `ArmDebug(lines, stopAtEntry)` says where to ask. The read-only
state window is on the VM: `DbgFrameDepth`, `DbgFrameFunc`, `DbgFrameCallerLine`,
`DbgLocal`, `DbgGlobal`, and the names through `TProgram.GlobalName` /
`LocalName`.

`DbgFrameCallerLine(AFrame)` is the line the CALLER was on when it entered that
frame, and a host wants it one off from where it looks: the line where activation
`i` is standing is the caller line of the frame `i` called into. It reads
`TCallFrame.CallerStmtPC`, which has ridden on every activation since faults
learned to resume in the caller — nothing new is recorded for it.

This engine is single-threaded, so **stopping means calling back, not blocking**:
the seam is invoked from inside the hook and returns the next action. A host that
wants to wait for a person does its waiting inside the callback, which is what both
drivers above do. See `docs/embedding.md` for the rest of the embedding surface.
