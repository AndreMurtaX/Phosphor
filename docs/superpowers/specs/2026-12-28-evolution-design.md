# Phosphor evolution, 2026-12-28 — design

Approved by the owner on 2026-12-28 ("pode seguir com todas elas"), including the
parts that `docs/proposal-1.0.md` section 1 would have frozen: `include`, the
profiler, the web host and `regex_replace$` are in scope now, by that decision.

## Intent

Ideas taken from reading the *documentation* of SedaiBasic
(https://github.com/camauri/SedaiBasic, Maurizio Cammalleri) and answered in
Phosphor's own way. SedaiBasic is GPL-3.0 and Phosphor is MIT: **its source was not
read and none of it may be copied**. What is taken is the list of questions -- is it
fast, how is that measured, how is a fast path proved -- not the answers.

Non-goals, because they would make this a different project: a Commodore or FreeBASIC
dialect, sprites and sound, classes, pointers, threads. JIT, native code and
WebAssembly are not worth their complexity now.

## Where it started

Four programs, `phosphor.exe` of 2026-10-12, Windows, against CPython 3.13: loop
6.7 s / 0.61 s, Mandelbrot 4.5 / 0.38, recursive Fibonacci 0.70 / 0.10, sieve
7.5 / 0.47. A `TValue` is 48 bytes with a managed string in it, and the dispatch loop
copied it several times per instruction.

## 1. The fast VM

Approaches considered:

- **A. In-place fast paths over the same bytecode (chosen).** Stack cells are worked
  by address when the operands are plain; anything unusual falls to the ordinary arm.
  The `.pbc` format, the opcodes and every error message stay as they are.
- B. New typed opcodes. Faster still, but it changes the `.pbc` format, and the
  compiler does not know types: `x` may hold an int or a Double.
- C. A register VM. A rewrite of the most tested unit in the tree.

Parts: `engine/PhosphorFast.pas` (arithmetic on two cells; answers False to decline),
the fast arms in `ExecFrom`, a call-site cache (the callee is resolved once per site,
invalidated by a program or registry revision), and `Registry.AddDirect`, by which a
library offers an in-place version of one signature. The array library uses it.

**The ordinary arms stay, and `FastPaths = False` runs only them.** They are the
definition; the fast arms are an optimisation that must be indistinguishable.

Proof: `tests/probe_fast.lpr` crosses every operator with a grid of operand values in
both modes, and runs every suite program both ways comparing output and step count.

## 2. Benchmarks

`benchmarks/*.bas` with a runner that checks each program's answer before it reports
a time, best of N. No timing threshold is a gate: this machine is shared.

## 3. Small gaps

`regex_replace$` (with `$1` groups), and `for ... step <expression>`.

## 4. `include`

`include "file.bas"` at top level, relative to the including file, once per file. The
engine asks a host seam for the text; with no seam it is a compile error. Errors name
the included file.

## 5. `phosphor profile`

Counts instructions per source line and reports the hottest lines. Counts, not
samples: the same program gives the same report.

## 6. `phosphor serve`

An HTTP host that runs a script per request. Handles, the sandbox root and the budget
are process-wide, so requests run one at a time. The sandbox and a time limit are on
by default; it listens on 127.0.0.1 unless told otherwise.

## Done

Every item: zero warnings, suites green on Windows and Linux, `-ProveFailure` seen
failing, documented, changelog.
