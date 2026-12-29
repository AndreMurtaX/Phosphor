# Phosphor BASIC — architecture

An embeddable BASIC interpreter in Free Pascal (FPC 3.2.2 / Lazarus). Desktop
only: Windows, Linux and macOS. The spiritual successor to Plan9Basic, not a port —
several language decisions change on purpose (see [decisions.md](decisions.md)).

## The one rule

**The engine is a library. The host is a consumer of it.** The engine knows
nothing about **consoles, windows, or the LCL**: everything a program *prints*
leaves through a callback, everything it *reads from the user* comes back the same
way, and the engine cannot tell which host it is talking to. The console host is
merely the first consumer; the GUI host is another.

The engine does reach the **filesystem** directly, and that is deliberate rather
than an exception to the rule: `engine/libs/PhosphorIoLib` implements 58 names on
`TFileStream`/`FileExists`/`ForceDirectories`, and the `#`-channel statements live
in the VM. A file is not a user interface — it needs no callback to be portable,
and routing it through one would have made every host reimplement it. What the rule
protects is the *interaction* surface, which is what differs between a terminal, a
window and an embedder.

This is enforced, not just intended. `scripts/build.ps1` scans every `engine/`
unit's `uses` clauses and fails the build if one names a host- or GUI-facing
unit (`crt`, `lcl`, `forms`, `windows`, `unix`, …). It is the Phosphor
equivalent of Plan9Basic's FireMonkey-boundary check, and like that one it is
meant to catch the mistake before it can be linked.

## Layout

```
Phosphor/
  engine/                 the library core. Host-agnostic, GUI-free, no I/O of its own.
    PhosphorEngine.pas      public facade (TPhosphorEngine, OnOutput callback).
    PhosphorValue/Errors/Opcodes/Lexer/Compiler/VM/Registry/Handles.pas  the core.
    PhosphorRecords.pas     what TYPE declares and what its constructor makes
    PhosphorFast.pas        arithmetic on two stack cells in place, for the VM's fast
                          arms. PhosphorValue is the definition; this one
                          declines whatever it is not sure of.
    PhosphorSandbox.pas     the filesystem ceiling: the one place that decides
                          whether a path a script named may be touched. Every
                          library that opens, lists, writes or deletes asks it,
                          and scripts/check-sandbox.py fails the suite if one
                          stops asking.
    libs/                 function packages, integrated only through the registry
                          (like Plan9Basic's engine/Libs): PhosphorArrayLib,
                          PhosphorDictLib, ... The engine registers them in Create.
  host/
    console/              the first consumer: REPL + file runner.
      phosphor.lpr          program; produces the `phosphor` binary.
      phosphor.lpi          Lazarus project file (opens/builds in the IDE).
    gui/                  20 LCL packages under libs/, plus phosphorguitest, the
                          headless runner for the GUI suite. There is no separate
                          GUI host: `phosphor` links the widgetset and opens the
                          display only when a script asks for a window.
    packages/             the six opt-in packages a host may register.
    embed/                the third consumer: phosphorembed, which is what the
                          embedding API is tested through.
  tests/
    skeleton/            day-1 smoke test (hello.bas + golden hello.expected).
    suite/ negative/ classic/ packages/ gui/   the corpora that grew from it.
  benchmarks/            five programs with known answers; scripts/bench.py times them.
  scripts/
    build.ps1            authoritative build (drives fpc directly).
    test.ps1            build + run + byte-exact golden compare.
    test-suite / -classic / -examples / -packages / -gui   the five corpora,
                        each in a .ps1 and a .sh that run the same goldens.
    coverage.py check-examples.py check-suffix.py check-sandbox.py
    check-seams.py check-codepage.py check-budget.py check-manifests.py
                        the EIGHT gates test-suite runs after the corpora: every
                        built-in tested AND documented, every doc example
                        compiled, every suffix honest, every filesystem call
                        asking the sandbox first, every host answering for every
                        seam, no Char concatenated into a code-page string, and
                        every loop over a script-supplied count consulting the
                        budget, and every .bas in a manifest-driven corpus
                        listed in that manifest. coverage.py counts this many against what
                        test-suite actually runs.
  docs/
    architecture.md     this file.
    decisions.md        frozen language & on-disk-bytecode decisions.
    language-reference.md   the guided tour of the language.
    function-reference.md   the catalogue of every registered built-in. A gate
                          (coverage.py) fails the suite if a name is missing.
    embedding.md        the public API, for a host that links the engine.
    gui-components.md   the LCL palette study and the record of what was built.
    libraries/          one page per library -- 40 of them, engine, host packages
                          and GUI alike; the same gate holds each page to its own
                          library's names.
    roadmap*.md         the dated per-phase records. History, not the present: a
                          roadmap that is wrong about today carries an AMENDMENT
                          rather than being rewritten.
    dev-agent-playbook.md   how this project is worked on, and the retrospective
                          log of what each round cost.
  bin/                    build output (git-ignored).
```

### Why the engine has no I/O of its own

`TPhosphorEngine` exposes `OnOutput: procedure(const AText: String) of object`.
`PRINTLN` puts the trailing LF into the text it emits; `PRINT` does not. The
host writes those bytes wherever it likes and never has to reason about line
endings. Input, when it lands, arrives by the same kind of callback — synchronous
(see [decisions.md](decisions.md), "Input"). This is the seam that let
Plan9Basic's engine run headless in `NoFmxProbe`, and it is the starting point
here rather than a retrofit.

## Build

```powershell
# Authoritative build (fpc), then the smoke test with a byte-exact golden compare:
powershell -File scripts\build.ps1
powershell -File scripts\test.ps1
```

Or open `host/console/phosphor.lpi` in Lazarus and build (Ctrl+F9). Both paths
are kept working; `scripts/build.ps1` is the source of truth.

Two habits the scripts encode, both inherited from how this project is run:

- **Trust the artifact, not the exit code.** After compiling, `build.ps1`
  checks the binary exists and actually runs (`--version`) before reporting
  success — a step can "succeed" having produced nothing.
- **A check is only trusted once seen to fail.** `test.ps1 -ProveFailure`
  corrupts the expectation on purpose so you can watch the comparison report
  FAIL, then a plain run shows PASS.

## UTF-8

UTF-8 everywhere, stated explicitly, resolved on day one rather than discovered
later — FPC's string types (AnsiString / UTF8String / UnicodeString) are a
minefield otherwise.

- Sources are UTF-8. Units carry `{$codepage UTF8}` so Pascal string literals
  are UTF-8 bytes.
- The engine never transcodes source bytes: it slices literals out of the
  source string and hands the raw bytes to the host. What you typed is what
  comes out.
- **And so are the host's own diagnostics**, which until 2026-09-18 was true of
  the program's output and false of everything the host said *about* it. The RTL
  stamps every output text file with the console codepage when it opens it
  (`rtl/inc/text.inc:2644`), so every `Writeln(StdErr, ...)` was transcoded on the
  way out — argv, a path a script named, text sliced from a source file. The same
  binary and the same argument gave `caf c3 a9` under `chcp 65001` and `caf 82`
  under `chcp 850`, and `0x82` alone is not valid UTF-8 at all. `phosphor.lpr`
  now calls `SetTextCodePage` on both streams at startup, so the bytes no longer
  depend on the console the user launched from. This was written down only in
  PhosphorIDE, which reads the stream and relies on it; an invariant recorded
  solely by the program that depends on it is not an invariant of this one.
  Block S of `scripts/test.{ps1,sh}` asserts it in bytes, because no golden can:
  every byte-exact expectation in this tree compares the PROGRAM's stdout, which
  leaves through `FileWrite` on a handle and never touches a `Text` file, so the
  fix and a no-op are indistinguishable to all five suites.
- The console host writes output as raw bytes straight to the OS stdout handle,
  so the golden comparison is byte-exact regardless of the console's codepage. On
  Windows, when that handle is an interactive console it writes through the
  console's native Unicode API (`WriteConsoleW`) instead; it does **not** change the
  console's code page, because switching to 65001 is exactly the unreliable path
  that approach exists to avoid. Redirected to a file or a pipe, it is raw bytes
  either way. A source may be saved with a UTF-8 BOM; the host strips it.

## Phases

1. **Done.** Engine + non-graphical libraries + console host (REPL and file
   execution). The five-kind value model, the `:`-separated registry, the
   record-don't-raise error state and the stack VM replaced the day-1 stub; a
   byte-exact oracle subset passes on Windows and Linux. See
   [roadmap.md](roadmap.md).
2. **Done.** GUI over the LCL — a *second consumer* of the same engine, which
   still never knows it exists. Controls are reached through named helper
   functions plus a generic `TypInfo` bridge for every published property, with
   events bound by name; LCL events are synchronous method pointers on the main
   thread, so the mobile-era marshalling is simply gone. 20 isolated packages
   under `host/gui/libs/`, verified byte-exact headless on both OSes. See
   [roadmap-phase2.md](roadmap-phase2.md) and [gui-components.md](gui-components.md).
3. **Done.** Robust and deployable, all five steps: the catchable language-level
   error model (`ON ERROR` / `resume` / `resume next`, re-entrant across calls),
   execution limits so a host can bound an untrusted script — `MaxSteps`,
   `MaxOutputBytes`, `TimeoutMs` and `MaxMemoryBytes`, each `0` by default
   meaning unlimited and costing nothing, plus a fixed call-depth ceiling, the documented
   embedding API with `phosphorembed` as a third consumer, the on-disk bytecode
   (`.pbc`, validated on load rather than trusted), and the self-extracting
   deployment stub -- `phosphor compile app.bas app.pbc` then `phosphor pack
   app.pbc app.exe` appends the payload to the stub binary, so the same
   binary is the CLI bare and the application packed. See
   [roadmap-phase3.md](roadmap-phase3.md), which carries the per-step record.

   **`pack` puts a file on the output name only when it is finished**, and a build
   script may rely on that: it writes `<output>.packing-<pid>` beside the target
   and moves it over in one filesystem operation, so an interrupted pack leaves
   the previous application in place or nothing at all, never a half-made one.
   That matters because a *bare* stub is the CLI by design -- an interpreter
   prompt that reads EOF and exits 0 -- so a pack that died mid-write used to
   replace an application with something that ran and succeeded having done
   nothing. Measured before the repair at 4 interrupted packs in 80 leaving
   exactly that; `tests/pack_interrupt_probe.py` is the measurement, and it is a
   probe rather than a suite block because the kill it needs is a race. A pack
   that FAILS removes its temporary; one that is KILLED cannot, so an interrupted
   pack may leave that file beside the output -- on Unix it is not executable,
   on Windows it is, so do not glob a directory and run what you find.
   Those limits and `SandboxRoot` are ceilings and not a wall: what they do not
   bound — memory first — is listed in [embedding.md](embedding.md), "What the
   five ceilings do not bound".

## One host, and how it can be both

`phosphor` is the only shipped binary. It links the LCL and decides at startup
whether to use it: with a graphical session reachable it creates the widgetset,
calls `Application.Initialize` and registers the GUI function packages; with none
it does neither, and runs as a console interpreter with the GUI names simply
absent from the registry.

**Why that is possible at all**, since it was once believed not to be: linking the
LCL does not connect to the display. The `Interfaces` unit — the usual way in —
holds a single `CreateWidgetset` call in its *initialization* section, and on gtk2
that call is what opens the X display. Initialization runs before `main`, so a
binary that listed `Interfaces` was dead before its own first line wherever no
session existed. `phosphor` therefore names the widgetset unit directly
(`Gtk2Int` on Unix, `Win32Int` on Windows, with `InterfaceBase`) and makes the
call itself, from `RegisterAllPackages`, after `GuiPossible` has answered.

Measured on both platforms before the design was adopted:

| what the program did | headless | with a display |
| --- | --- | --- |
| `uses Forms` alone | does not link — the LCL needs a widgetset unit present | — |
| `uses Forms, Gtk2Int, InterfaceBase`, never calling `CreateWidgetset` | alive, exit 0 | alive, exit 0 |
| the same, calling `CreateWidgetset` only when `DISPLAY` is set | runs as a console program | widgetset up, `Application.Initialize` passes |

`GuiPossible` answers `True` unconditionally on Windows — the win32 widgetset
draws through USER32 and needs no display server — and on Unix checks `DISPLAY`
and `WAYLAND_DISPLAY`, either being enough. The question is asked *before*
`CreateWidgetset` rather than after, because gtk offers no way to fail politely: a
`DISPLAY` that is set but broken still dies inside gtk, and the check is aimed at
the common confusing case — an ssh session, a service, a container.

What a program sees where there is no session: `form@()` answers *no function
form@*, an ordinary missing-name error it can catch, and every non-GUI library
works. That is the whole degradation.

The engine is untouched by any of this. `engine/` still may not name an LCL unit,
and `scripts/build.{ps1,sh}` still fails the build if one does — the widgetset,
the GUI packages and the decision all live in `host/`.

## macOS

Apple silicon, FPC 3.2.4, the LCL's Cocoa widgetset (2026-12-28). `scripts/build.sh`
is the build, as on Linux; what differs between the two is in
`scripts/lib/platform.sh`. What the system asked of the code:

- **A floating-point trap is an access violation.** ARM reports it as an illegal
  instruction, which the RTL raises as `EAccessViolation`. `IsFpuTrap`
  (`engine/PhosphorValue.pas`) tells it from a real one, and every arm that turns
  an FPU exception into a BASIC error asks it.
- **The processor wants aligned reads**, and TRegExpr reads the limits of `{n,m}`
  at the wrong address there: `engine/libs/PhosphorRegExpr.pas`.
- **`flock` and `fcntl` locks are one thing.** `TFileStream` takes the first even
  to deny nothing and SQLite takes the second, so a program could not read its own
  open database. Files are opened to be read by `engine/PhosphorFiles.pas`.
- **A disk may ignore case.** Whether it does is asked of the disk, by the file's
  identity, never decided by the platform.
- **An executable is signed, and the signature ends the file.** `pack` puts the
  program inside the image, before the signature, and signs again
  (`host/console/PhosphorMacho.pas`); a changed file is killed by the kernel.
- **Being an application is a decision.** The host becomes one, with a Dock icon and
  the keyboard, when its first window or dialog shows, and wakes its event loop after
  a handler, since a Cocoa timer runs inside the wait
  (`host/gui/libs/PhosphorCocoa.pas`).

## Linux

Desktop means Windows **and** Linux, but this machine can build only Windows
today. Concretely, what is installed:

- FPC 3.2.2 with the `x86_64` code generator (`ppcx64.exe`) — the compiler can
  *target* Linux, the CPU is the same.
- RTL/packages compiled **only** for `x86_64-win64` (`units/x86_64-win64`).
- Binutils **only** for `x86_64-win64`.

What a Windows→Linux cross-build additionally needs, and what is missing:

1. FPC RTL + packages built for `x86_64-linux` (`units/x86_64-linux`).
2. Cross binutils targeting Linux (`x86_64-linux-gnu-ld`, `-as`).
3. Target system libraries (libc and friends) to link against.

`scripts/build.ps1 -TargetOS linux` stops with this explanation rather than
emitting a broken command.

Two supported ways to get a Linux binary, in order of preference:

- **Build natively on Linux** (recommended). The ENGINE is plain FPC with no
  external dependencies, and the boundary check enforces that. **The console host
  is not**, and this paragraph claimed otherwise until 2026-09-18: `phosphor` is
  one binary that is also the GUI host, so it links the LCL and the build needs
  **Lazarus with the gtk2 LCL units**, not a native `fpc` alone. On Debian and
  Ubuntu the measured route is the official Lazarus 4.8 `.deb` packages plus
  `libgtk2.0-dev`, step by step in [building.md](building.md); the
  distribution's own `lazarus lcl-gtk2` is unmeasured. `scripts/build.sh`
  searches `$LAZARUSDIR`, `/usr/share/lazarus/*`, `/usr/lib/lazarus/*`,
  `/opt/lazarus` and `~/lazarus` for them and says so if it finds none.

  The host is otherwise portable: it guards the Windows console API with
  `{$IFDEF WINDOWS}` and falls back to raw UTF-8 bytes on Unix. Run, from a
  checkout on the Linux machine:

  ```
  bash scripts/build.sh          # build the console host (links the LCL)
  bash scripts/test.sh           # skeleton smoke test (byte-exact golden)
  bash scripts/test-suite.sh     # the oracle suite + negatives + the ten gates
  bash scripts/test-classic.sh   # the standard-BASIC command set + the REPL
  bash scripts/test-packages.sh  # the opt-in host packages
  bash scripts/test-examples.sh  # every example in examples/manifest.txt
  bash scripts/test-gui.sh       # the GUI host (under its own xvfb-run when installed)
  bash scripts/test-games.sh     # the game package, drawn in memory (needs scripts/get-sdl.sh)
  ```

  **All eight.** The list here was short by two for a while, so a Linux
  reader following it ran less than a Windows one and had no way to tell.
  `scripts/test-suite.sh` runs the ten Python source gates itself, which is why
  `coverage.py` is no longer listed separately.

  These are the Unix counterparts of the `.ps1` scripts (same boundary check,
  same byte-exact goldens; the `.expected` files are marked `-text` so their LF
  bytes are identical on both platforms).

  **Or open it in Lazarus.** `lazbuild host/console/phosphor.lpi` works on Linux
  too. The project has two build modes and they are not interchangeable: `Default`
  carries debug info for stepping through the host in the IDE, and `Release` is
  what `scripts/build.sh` produces: the same flags, measured on both machines --
  identical in size on Windows (4,939,264 bytes) and 72 bytes apart here, which
  is an embedded path and not different code -- against `Default`'s 34.5 MB.
  Both pass `-vewn`, so the warnings and
  notes this project holds itself to are visible in the Messages window; making
  one of them FAIL the build is still the scripts' job, because a `.lpi` cannot
  express it. **`scripts/build.*` stays authoritative** for a second reason as
  well: it runs the engine boundary check, which no project file can carry.

  **Verified 2026-09-18** on Ubuntu 24.04 (x86_64, FPC 3.2.2, Lazarus 4.8), from
  a fresh anonymous clone of the public repository: `scripts/build.sh` clean,
  `SUITE OK` with all ten gates, and `scripts/test.sh` green including the two
  blocks that assert stderr and stdin bytes under two locales. The older note
  here said "Verified 2026-09-01 ... the four suite files", which described a
  suite that has not had that shape for some time.
- **Cross-compile from Windows.** Install the FPC cross bits above
  (`fpcupdeluxe` is the usual way to add the `x86_64-linux` cross target and its
  binutils on Windows). Workable, more moving parts; revisit if a Windows-only
  release workflow ever needs it.

The bytecode format (a later phase) is defined little-endian with a fixed
`Double`, so the same `.pbc` runs under either OS; only the self-extracting stub
is per-platform. See [decisions.md](decisions.md), "On-disk bytecode".
