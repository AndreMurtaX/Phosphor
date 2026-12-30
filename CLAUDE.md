# Phosphor — working rules

Phosphor BASIC is an **embeddable** BASIC interpreter in Free Pascal 3.2.2: an engine
linked as a library, plus hosts that provide the console, the GUI and the opt-in
packages. Windows + Linux + macOS (Apple silicon), MIT. It is a spiritual successor to Plan9Basic, **not a
port** — Plan9Basic is Delphi/FMX, which has no Free Pascal peer.

This file is the short form, loaded every session. The binding document is
[docs/dev-agent-playbook.md](docs/dev-agent-playbook.md) — 1400 lines, every rule with
the defect that produced it, plus a dated retrospective per round. When a rule here is
surprising, its "why" is there. **Read the playbook before a large change.**

---

## Done means proven, on every machine

Nothing is done on a claim. An increment is complete when:

- `fpc -B -vewn` builds with **zero warnings and zero notes**. A note is a defect until
  proven cosmetic. Never suppress; fix the cause.
- Every suite is **byte-exact** green — the goldens compare bytes, not intent.
- **`-ProveFailure` was seen catching a corrupted expectation.** A harness nobody has
  watched fail is not known to be able to fail.
- The **boundary check** passes: `engine/` reaches no host or GUI unit.
- Green on **Linux too**, in the WSL2 Ubuntu on this machine, cloned from the
  Windows working copy (remote `win`): `wsl -d Ubuntu-24.04 -- bash -lc 'cd
  ~/Phosphor && git pull -q win main && bash scripts/test-suite.sh'` -- and in
  **CI** (`.github/workflows/ci.yml`, a clean Ubuntu where a SKIP fails) once
  pushed. Windows-green has shipped Linux-broken defects (SIGPIPE, OpenSSL-3
  soname, cert generation, an AAAA resolver that never read `/etc/hosts`). The
  VirtualBox VM (`192.168.15.14`) runs on Hyper-V's emulated path ("fall back to
  NEM" in its log) and stalls for seconds: **never judge a timed test on it**
  (2026-10-09).
- Green on **macOS** as well, since 2026-12-28: `export LAZARUSDIR=...; bash
  scripts/build.sh`, then every `.sh` runner, on the Mac mini. `.github/workflows/macos.yml` does
  the same on GitHub when asked (`gh workflow run macos`, before a release), which often has no Mac to
  give: cancelled there is not red. It also refuses a SKIP: read the mini's log for one. The GUI runners open windows on that desktop. It has found what the other two
  cannot: every rule about paths, locks, signals, alignment and FPU traps differs
  there (docs/architecture.md, "macOS").
- Committed **and pushed** as `--author="AndreMurtaX <11147122+AndreMurtaX@users.noreply.github.com>"`
  (his personal account; the committer too, by `git config --local`), docs
  and the playbook updated. A green uncommitted increment is not shipped.

If one of these cannot be met you are **blocked** — say so precisely; do not lower the
bar.

```powershell
powershell -NoProfile -File scripts\build.ps1        # clean build + boundary check
powershell -NoProfile -File scripts\test-suite.ps1   # suite + probes + 10 gates
powershell -NoProfile -File scripts\test-classic.ps1 # classic file I/O, PRINT USING
powershell -NoProfile -File scripts\test-examples.ps1  # and -packages, -gui, -games: SEPARATE scripts
powershell -NoProfile -File scripts\test.ps1
```

Same names with `.sh` on Linux.

---

## Architecture invariants

- **The engine is host-agnostic and dependency-free.** No `crt`, `lcl`, `forms`,
  `windows`, `unix`, sockets, `Data.DB`. Output leaves through one seam: `OnOutput`.
  Terminal, GUI and network are host concerns.
- **Libraries register through the `:`-signature registry** — `Reg.Add('name:sig', @fn)`,
  or `AddHost` for VM-aware ones. Codes: `n` numeric (a Double, or an `int%` widened
  into one), `%` an exact `int%` that does not widen, `$` string, `@` handle, `?`
  bool. `#` is never a code. Repeat for arity; a zero-arg function is `'name:'`.
- **The suffix on a name IS its return type** (none=Double, `$`, `%`=Int64, `@`=handle,
  `?`=bool) — and the registry never checked it against the body. Fifteen names lied
  before `scripts/check-suffix.py` existed. The suffix on the *function's own name*
  decides; a `%` argument does not make the result an Int64.
- **Errors are values, not exceptions,** inside the engine.
- **A mutator returns information, not a success flag.** A container setter answers the
  container so calls chain. A bare `1` is a defect.
- **Test-only stand-ins belong to `tests/PhosphorTestLib.pas`**, never to `engine/libs/*`
  — the shipped binaries must not carry a test artifact. `Reg.Add` **overwrites by
  signature**, so a duplicate name silently shadows.
- **External integrations are opt-in host packages** under `host/packages/`, each with a
  byte-exact test, a manifest line, and a deterministic library gate.
- **`print` emits no newline; `println` does.** Load-bearing for exact output.
- **An undeclared variable inside a function resolves to a GLOBAL.** Only the parameters and
  the names in the `local` list are frame slots. Do not "fix" this.
- **A routine's header is parameters, `local`, `const`, in that order**, on its line or right
  below it, and it ends at the first statement. The grammar is written once, in
  `docs/language-reference.md` ("The header of a routine"); the PhosphorIDE follows it.

## Writing a `.bas` test

BASE-1 indexing. A number is not a condition (`if x <> 0 then`, not `if x then`); a boolean is (`if ok? then`). A
`case` label takes its own line. `on error goto LABEL` + `resume next`; `err()` and
`errmsg$()` describe it.

- **Every assert has a message overload** -- `assert_int:%%$` was the last, added
  2026-10-06 (d57). Use it for an `int%` check: `assert_eq` compares as Doubles. Two
  INTEGRAL values compare exactly there; a fraction gets four ULPs, or 1e-12 near
  zero. Until that date `assert_eq` forgave 1e-12 of the magnitude, ±9007 at 2^53, so
  a big-integer assertion written before it may have been a range check.
- **No assertion runs under a live error trap** -- arm `on error goto` around the
  statement expected to fail, `on error goto 0`, THEN assert. Armed over an
  assertion, an argument that raised was skipped by `resume next`: neither pass nor
  fail, and only the golden's `passed:` count noticed -- the number a new test
  writes down from its own run. Since 2026-10-08 the test library fails such an
  assertion (`TrapGuard`, reading the VM's `ErrTrapLive`), and the suite runners
  pin that both ways. A trap a FUNCTION installs outlives the call: take its
  answer, disarm, then assert. Inside a handler no trap is live. **One false
  refusal, kept on purpose:** in the GUI runner an assertion inside an EVENT
  handler fails if the click that fired it ran under a top-level trap -- yet that
  trap cannot reach the handler (a GUI callback swallows the fault, and the
  runner's ledger counts it). Through `callfunc` the same trap DOES catch the
  fault, so the guard cannot tell the doors apart; don't arm a trap around a click.
- **A negative needs a REASON, not just a failure.** `tests/negative/manifest.txt`
  holds `name|reason` for every file there; the runner demands exit 2 (a rejection
  -- a failed assert is 1) and the diagnostic containing that reason. Derive the
  reason from the file's own `rem` header, never off a run. Until 2026-10-06 any
  non-zero exit passed, and one file was being rejected by a different rule than
  its header named (d53).
- **A backslash in a string literal is an escape.** `"\2"` is a rejected unknown escape;
  `"\\"` collapses to one. Keep paths and cited expressions out of `msg$`, or double them.
- **`resume next` continues in CONTROL-FLOW order, and did not until 2026-09-10.**
  It used to leave the block: a loop whose failing call was the last line of its
  body ran ONE pass, stopped, and reported success, and a fault on the last line
  of a `then` block ran the `else` arm. Fixed -- each statement's boundary now
  records where that statement's code ends -- but the old behaviour is worth
  knowing, because it cost two wrong readings of a leak probe that were BOTH
  green, and because a test written before that date may still encode it.

## Traps that have already cost real time

- **`bin\phosphortest.exe` is built by the TEST RUNNERS, not by `build.ps1`.** Running it
  after an engine edit runs old code. This fired four times in one session and produced a
  wrong conclusion every time. Run the suite, not the binary.
- **Never start `phosphor.exe` with no arguments and no piped stdin** — it opens a REPL
  that never exits and locks its own executable. Always redirect; always use a timeout on
  anything that might loop.
- **A program that calls `app_run()` never returns** — it is a message loop waiting for a
  person. `examples/gui_demo.bas` is one, and `examples/manifest.txt` marks it `compile`
  for that reason: the runner compiles it and does not execute it. Same class as the REPL
  trap and it has the same tell — you are waiting on something with no console output.
- **`Remove-Item` on a NON-EMPTY directory does not fail -- it PROMPTS**, and a
  runner started without a console blocks there forever. This hung a suite run for an
  hour on 2026-09-11, in a three-line cleanup, and it is the same tell as the REPL and
  `app_run` traps above: you are waiting on something with no console output. PowerShell
  itself names it if you ever see the error -- *"Deadlock detected: one or more jobs are
  blocked waiting for user interaction"*. `[System.IO.Directory]::Delete(p)` is the
  primitive that behaves the way `Remove-Item` is usually assumed to: real `rmdir`, which
  throws on a non-empty directory and never asks. The near-miss is worth naming too --
  had that prompt been answered "yes" by any path, it would have been a RECURSIVE removal
  of a directory built from `GetTempPath()`. Three cleanups were written that day: one
  sat after `exit` and was dead code, one hung, and the correct one removed nothing,
  because the directory always had files in it. The scripts now leave it and say why.
- **A JUNCTION TO THIS REPOSITORY CAN BE SITTING INSIDE `.claude/worktrees/`, and a
  recursive delete FOLLOWS IT.** Cleaning up 61 stale agent worktrees on 2026-10-04
  left one entry that looked like an empty directory. `rmdir` refused it with *"Not
  a directory"* -- **that refusal is the tell, and it is the only one you get**.
  `Get-Item -Force` named it: `Attributes: Directory, ReparsePoint`, `LinkType:
  Junction`, `Target: C:\Dev\Phosphor`. A sibling-checkout stub, created by a tool
  and not by anyone here, so that a worktree's `../Phosphor` citations would
  resolve.
  `Remove-Item -Recurse` on that path would have walked the reparse point into the
  whole repository. This is the fourteenth-working-copy scenario with a different
  door, and the door is *inside a gitignored directory a cleanup is most likely to
  treat as disposable*.
  `[System.IO.Directory]::Delete(p)` is the right primitive here for a second
  reason beyond the entry above: on a reparse point it removes THE LINK and does
  not follow it. **And prove the target survived** -- count the entries in it
  before and after; it was 18 and 18. A junction is also why anything that scans
  `.claude/` recursively can double every count it makes, which
  `PhosphorIDE/tools/gen-keywords.py` already records from the other side.
  **The same cleanup taught one more thing about worktrees.** Judging them by
  `git status` alone is not enough: all 61 were dirty but none was ahead of `main`,
  and the files they held had landed -- some renumbered, with their `rem` comments
  reworked, so `main` carried the LATER version. The gap was that a worktree's HEAD
  can still be a commit `main` does not contain, which a file-by-file audit cannot
  see. Three were: two on a commit that had been CHERRY-PICKED (so its content
  landed under a new sha) and one on a superseded draft. Ask
  `git merge-base --is-ancestor <its HEAD> main` for every worktree before removing
  any, and tag what is not contained -- a tag costs nothing and `git worktree
  remove` takes the last reference with it.
- **`{$codepage UTF8}` corrupts binary string LITERALS.** Every unit sets it, so `#$8B`
  in source becomes two bytes. Build exact bytes at runtime with `Chr()`; runtime calls,
  stream writes and pointer casts are unaffected. Applies to gzip headers, `.pbc` magic,
  protocol framing.
- **A destructive defect is confirmed by READING**, or by running the repro only against a
  rebuilt binary in a disposable VM. On 2026-09-05 a scratch directory did not help: the
  defect was drive-root-relative and walked `C:\`. **Never call recursive directory
  removal on any filesystem root.** Test a destructive guard through its non-destructive
  path — the guard runs before the recursive branch.
- **A golden `.expected` records a COUNT.** If it changes, read the run and confirm every
  assertion passed before touching it. Never regenerate from a failing run.
- **An exit code answers the question the tool asked, not the one you meant.** Three
  spellings of the same trap, each of which has produced a false report here:
  - **`$?` after a pipeline measures the pipe.** Capture the exit code on its own line.
  - **`wsl -- bash -lc '...; echo rc=$?'` prints the LOGIN shell's `$?`**: `wsl --`
    hands the line to a shell to parse first, so `$?`, `$var` and `~` expand before
    `bash -lc` runs. It printed `rc=0` under `SUITE FAILED` on 2026-10-10. Use
    `wsl ... --exec bash -lc '...'` whenever the command names a `$`.
  - **`cmd | grep -q` is not a gate**: `grep -q` exits at the first match and SIGPIPEs
    upstream, so it reads non-zero *even when it matched* — an intermittent false SKIP.
  - **Windows `ping` exits 0 when a ROUTER answers** "destination host unreachable", so
    `ping host && echo up` says up for a machine that is off. Ask the port instead:
    `Test-NetConnection -ComputerName h -Port 22` (or just try the `ssh`). On 2026-09-08
    this reported a powered-off VM as online, one message after I had correctly said it
    was down.
  - **`pgrep -f PATTERN` MATCHES ITS OWN COMMAND LINE**, so it always finds something
    and always exits 0. `until ! ssh vm 'pgrep -f "scripts/test-suite.sh" >/dev/null';
    do sleep 15; done` therefore never ends: the remote `bash -c pgrep -f
    scripts/test-suite.sh` contains the pattern and matches itself. Five of these ran
    for three hours on 2026-09-15, one ssh every fifteen seconds, and were found only
    because the user asked what the five background tasks in his sidebar were. Use
    `pgrep -f "[s]cripts/test-suite.sh"` (the bracket makes the pattern not match its
    own text), or `pgrep -x`, or ask for something that is not a process at all -- a
    sentinel file the runner touches when it finishes. **Prefer the sentinel**: on
    2026-10-08 `pgrep -f "[c]lockwatch"` still never ended, because the `bash -c`
    running the loop had also STARTED `python3 /tmp/clockwatch.py` -- the bracket
    stops a pattern matching itself, not matching the command line of its parent.
    **And every wait needs a deadline of its own.** On 2026-10-09 a fixer agent
    left four `until [ -s n1.json ]; do sleep 15; done` loops waiting for a file
    its sweep never wrote (the sweep had hit its own time limit); they ran for
    nine hours, one bash pair each, until the owner asked what the long-running
    tasks were. A sentinel that may never appear is the same trap as a pattern
    that always matches: bound the loop (`for i in $(seq 240)`, or `timeout`).
    The evidence was on screen hours earlier: a `pgrep -af` run that day printed
    `bash -c pgrep -af "test-suite.sh|phosphortest|fpc"` as one of its own hits, and
    it was read past. **A process listing that includes the listing is telling you
    something about your pattern.**
  - **And "is anything still running?" is TWO machines here.** Answering it with a
    `pgrep` on the Linux VM and reporting "nothing in progress" leaves every local
    background shell out of the answer, which on 2026-09-15 was exactly where the
    five runaway loops were. Ask both, or say which one you asked.
- **A check can be written so that it cannot fail, and then it reports the thing it
  guards as broken.** The suite back-dated `bin/phosphortest` by a flat two hours and
  demanded exit 3 from `RefuseIfStale`. But a `git pull` that changes no `.pas` leaves
  every source stamped at the previous checkout, so on 2026-09-11 the Linux tree's
  newest source was SIXTEEN hours old, a two-hour-old binary was still newer than all
  of them, the guard correctly said nothing, and the harness declared the guard broken.
  It had never once fired on Linux. Windows passed the same morning by a ONE-MINUTE
  margin. **Derive a check's parameters from the thing it measures** -- the back-date
  target is now computed from the newest source the guard actually reads -- and assert
  BOTH directions, because a guard that refused everything would have passed too.
- **Shipping files between the two machines can stamp a source in the FUTURE, and
  then every staleness gate refuses.** `scripts/check-examples.py` recuses itself when
  the newest source is newer than `bin/phosphor` -- correct, and the trap is that the
  premise can be false. `tar` preserves the *Windows* mtime, and on 2026-09-18 the two
  clocks were **15 seconds apart**, Windows ahead. So a file edited on Windows landed
  on the VM stamped ahead of the VM's own "now", the binary built immediately
  after was older than its own source, and the suite reported SUITE FAILED. An
  identical run fifteen seconds later reported SUITE OK with the tree untouched. The
  tell was in the transfer, one screen earlier and read past: *"tar: scripts/test.sh:
  time stamp 2026-09-18 17:38:57 is 8.98 s in the future"*. **A failure that does not
  reproduce, on the second machine, right after a file transfer, is a clock before it
  is a defect** -- measure it (`date +%s` on both) before reading the code. And do not
  "fix" it by relaxing the gate: the gate is right, and a gate that tolerates a source
  newer than its binary is the stale-binary trap this file opens with. Extract with
  `tar -xm` instead -- it stamps every file at the RECEIVING machine's now -- and then
  BUILD before running anything, because `-m` makes the whole tree look freshly edited,
  which is true, and the gate is measuring the right thing again. **The documented route
  never hits this**: `git pull` stamps at checkout, so the window is exactly the case
  where a `tar` is carrying work that is not committed yet.
  **And a `tar` that carries a NEW file wedges the later `git pull`**: the file
  arrives untracked, so git refuses with *"untracked working tree files would be
  overwritten by merge"* and the pull ABORTS -- after which the build and the suite
  run against the old tree and the whole thing reads as the commit being broken.
  It happened twice on 2026-10-04 alone, with `tests/suite/70_*.bas` and then
  `tests/pack_interrupt_probe.py`. Remove that one file BY NAME and pull again;
  never reach for anything recursive to tidy it.
- **And a filter can hide the answer as easily as an exit code can.** Piping a run
  through `grep` for the line you expect shows nothing when the tool instead printed an
  error you did not expect — which reads like a silent pass. `scripts/test-suite.sh`
  refuses an argument it does not know for exactly this reason, and says so in a comment
  that begins "it already cost a false report once"; minutes later a `grep` of mine hid
  that refusal. When a command prints nothing, look at its exit code before believing it.
- **`fpSignal` answers nil for the old handler whenever errno was already set.** A
  save-and-restore written with it put back "die" where "ignore" had been, on Linux,
  one run in three (2026-12-28). `fpSigaction` answers the truth.
- **bash 3.2 (macOS) exits 0 when `set -u` kills a script that has an EXIT trap.** A
  runner that died at its fourth check was green. Each sets `runner_done=1` before it
  means to exit 0, and `runner_ended` fails any other (`scripts/lib/runner.sh`).
- **A `wsl` call that times out leaves its script RUNNING in the distro.** The next
  package run then fought it for the fixed ports, and read as a broken HTTPS. Look
  with `wsl ... pgrep -af "[s]cripts/test"` before believing a failure after one.
- **Pascal is case-insensitive:** a local `b` shadows a parameter `B`, a local `d1`
  shadows a function `D1`. Rename the local.
- **A `{` inside a `{ }` comment NESTS it** -- `Comment level 2 found`, a warning,
  and this project's bar is zero warnings, so it fails the build. Writing about
  JSON or about a Pascal block in a comment is how you hit it. Describe the shape
  in words, or use `(* *)` for that comment.
- **A default parameter whose default is the UNSAFE value hides an omission.**
  `RegJson(..., ALevel: Integer = 1)` -- 1 is what a ROOT has, so a borrow site
  that forgot the argument silently claimed to be at the top of its tree. A review
  measured that the omission passed every runner on both OSes at one door and was
  caught at another, which is worse than uncovered because it reads as covered.
  Make it required and the omission is a compile error.
- **Two runs of a PowerShell runner at once clobber each other.** The three `.ps1`
  runners wrote their scratch files into the shared user `TEMP` under fixed names, so
  two worktrees running suites at the same moment died on a file lock -- which reads
  exactly like a test failure. Three reviewers lost a run to it on 2026-09-11 before
  anyone named it. `$tmp` is now a per-process directory; the bash twins always used
  `mktemp`. **`test-packages.ps1` was missed** and kept fixed names until
  2026-10-09, when three parallel fixers lost runs to it -- and its HTTP test servers
  still listen on FIXED PORTS, so two package runs on one machine still collide:
  before reading a 21/22/24/25 failure as a defect, ask whether another worktree's
  `phosphorhttptest` was running. Its cleanup is a plain `rmdir` that can only succeed on an EMPTY directory,
  deliberately, because this tree has lost thirteen working copies to a recursive one.
- **A `.gitignore` pattern with no leading slash matches at EVERY depth.** `lib/` sits
  in the compiled-artifacts block, and it also swallowed `scripts/lib/` -- a source
  directory. The helper the twelve runners source would have been committed by nobody
  and absent on every other clone, where all twelve die at line 1. `check-crossrefs.py`
  caught it by reading a citation to a path `git ls-files` did not list, which is a
  second job that rule turned out to do. And a directory must be re-included before
  anything in it can be: `!/scripts/lib/runner.sh` alone does nothing, because git
  never looks inside an excluded directory.
- **A cleanup `trap` that names a variable which is sometimes the real file.**
  `scripts/test.sh` compares against `$cmpto`, which is a corrupted temporary under
  `-ProveFailure` and **the golden itself** otherwise. Adding it to the EXIT trap --
  the obvious edit -- makes every ordinary run `rm -f tests/skeleton/hello.expected`.
  The variable a trap removes must be one that is empty when there is nothing to
  remove; `rm -f ""` is a no-op, and that is what makes the pattern safe. Same file
  already warns that a second `trap ... EXIT` REPLACES the first.
- **`fpc` will reuse a `.ppu` written in the same filesystem tick as the `.pas`.**
  This is the stale-binary trap one level down, and it makes a MUTATION TEST report
  false survivors: a reviewer saw five, and `-B` turned one of them straight back
  into CAUGHT. Always pass `-B` when you rebuild to test a deliberate break.
- **Mutating an engine source without rebuilding `bin/phosphor.exe` makes
  `check-examples.py` refuse for staleness** -- and in a runner summary that reads
  exactly like the gate catching your mutation. Rebuild both binaries, then read
  the failure.
- **objfpc mode has no `case`-of-string.** Use an `if`/`else if` chain.
- **Read the RTL instead of guessing about it.** `C:\lazarus\fpc\3.2.2\source`. A patch
  was lost to an assumption about `intpower` (it reciprocates the *base*, not the result)
  that one grep would have settled; `Math.Floor` returns a 32-bit Integer behind a 64-bit
  guard; `IsSameDay` is wrong for negative TDateTime.
- **NEVER write a patch script through a bash heredoc. Use the Write tool.** Not
  "prefer" -- never. A quoted heredoc still ate a backslash on 2026-09-10, in a
  script patching a Pascal string that contained one, and the failure surfaced as
  an anchor that did not match rather than as anything mentioning quoting. If a
  literal backslash has to appear in a patch script, spell it `chr(92)`.

## The gates, and why they exist

`scripts/test-suite.ps1` runs ten Python gates. Each exists because a rule stated in prose
turned out to be false and nothing could tell:

| gate | the rule it enforces |
|---|---|
| `coverage.py` | every registered name -- the 460 GUI names included -- is CALLED by an executed test (a `rem`, a string or a compile-only example does not count), or sits on its dated GUI worklist, which can only shrink; **and** is listed in the reference — both directions |
| `check-codepage.py` | no `Char` is concatenated into a code-page string (bytes ≥ 128) |
| `check-sandbox.py` | every routine reachable from a script that touches the filesystem asks the gate |
| `check-seams.py` | every host answers for every engine seam, in writing — a nil seam fails silently. A host is DERIVED: any file git knows that constructs an engine, classified by where it lives; one in an unclassified place fails |
| `check-examples.py` | every ```basic block in the docs compiles; **and** no doc block nor any `.bas` git knows reads a function of no arguments as a variable it never assigns (`p$ = date$`, ledger r1) -- asked of `phosphor compile --check --names`, with the TEST hosts' signatures read from their sources, since 128 of the programs run under one; exemptions carry a reason and a stale one fails; **and** `docs/gallery.md` is true of every program in `examples/` (command, picture, output, first change), and a part of `examples/sparks.bas` needs nothing from the rest of it, keeps nothing in a variable that is not local, and stays whole or says how when a camera moves; false pages are shown to it on every run and must be refused |
| `check-suffix.py` | a registered name's suffix is the kind its body returns |
| `check-budget.py` | a loop or an allocation over a script-supplied count consults the budget, or is exempt with a reason |
| `check-manifests.py` | every `.bas` in a manifest-driven corpus is listed, and every listing has a file — a test nothing runs is not a test. Every directory holding a `.bas` is classified (manifest, directory-driven, or a FIXED list its runner names), derived from git, not from a table -- and each FIXED file must be NAMED, outside a comment, by every runner said to run it: deleting the case that runs `tests/gui/ledger/forgot.bas` used to leave this green |
| `check-crossrefs.py` | a repo path named in prose exists (renumbering a test file breaks every comment citing it, and no other gate reads a sentence); a place in it is cited as `path#Name` -- a heading slug or a routine, which the gate looks up -- never as `path:LINE`, which drifts in silence (only the two dated records keep line numbers, bounded by the file); both suite runners build the same probes from the same sources — a probe registered in one runs on one OS; both bound each test by the same timeout (30 s, measured against a slowest test of 0.36 s), so a hang is a FAIL line and not a silent run on either OS; and **every runner refuses an argument it does not know**, asked by running it, because `-ProveFailure` was a silent full run on five of six bash runners; **and** the three archives of `release.yml` hold every page and picture that the pages for their readers lead to |
| `check-boundary.py` | the two halves of the engine boundary check are right, **and agree** — asked by RUNNING each over `tests/boundary`, whose eleven expected answers are derived from Pascal and not from any implementation. The first time anyone asked, the bash halves scored 8/11 and the PowerShell halves 10/11: the bash ones never stripped `(* *)` at all, and all four stripped `//` before the block forms, which lets a brace comment lose its terminator to a `//` on the same line and then swallow a real `uses` clause |

**Before you sweep anything, read [docs/proof-axes.md](docs/proof-axes.md)** -- the axes a
sweep must cross, each one there because it hid a real defect once. Every adversarial
round in this project has ended with a builder who swept well and swept the wrong axis;
the list exists so nobody invents it again. Answer it with a GRID: cells crossed, cells
left empty, why.

**If reordering, renaming or deleting something would break an invariant *silently*, the
check belongs in a script.** A completeness claim in prose is a promise; a gate is the
proof. `function-reference.md` called itself complete while drifting 14 functions behind.

## How this project gets things wrong

The failure modes are known, named, and keep recurring. Watch for them in your own work:

- **Fixing the instance instead of the class.** A recursion ceiling added to the one
  function where the overflow was noticed; a path rule left textual so one more spelling
  walked through; a sandbox guard put on one of a function's two path arguments. When a
  class recurs, write the check — `check-codepage.py` found eleven sites where a manual
  hunt had reported five.
- **Checking a different copy of the value than the one that acts.** The sandbox gate
  read the whole path where the kernel stops at the first `#0`; its splitter counted
  `a\b` as two components where Linux counts one; `SafeEntryName` judged the name a zip
  entry ADVERTISES while extraction wrote under the name it CARRIES. Every suite and all
  eight gates stayed green through all three. Find the read that DECIDES and judge that
  one — and when a library re-reads the value inside the call you are guarding, measure
  which hook fires where instead of picking the one that sounds late enough.
- **A guard that refuses something legitimate,** or worse, silently answers something
  wrong. A finiteness patch turned an entire band of correct subnormal results into `0`
  and passed its own byte-identical diff, because every pinned value sat outside the
  broken band. **Sweep a range against the pristine build; never a list you chose.**
- **A test that fails for the wrong reason is not a confirmation.** Read the failure
  message, not the exit code. When a test's whole value is that it broke something, assert
  that it broke. **And a test written with the fix already in hand can pass because it
  never reached the defect** -- on 2026-09-10 the assertion pinning "an outer loop whose
  body defines a function still breaks" passed on both sides of a live hang, because the
  function it defined had no loop of its own. Remove the fix, watch the new test fail,
  put it back. Every time.
- **A test written after a defect records the defect.** Four expectations in this tree
  asserted a wrong answer as correct: `tests/suite/51_arith_faults.bas` and two places in
  `tests/probe_value.lpr` pinned the float-`mod` bug, block K of `test.{ps1,sh}` pinned a
  truncated packed application opening a REPL at exit 0, and `54_onerror_reentrancy`
  pinned a loop cut short after one pass. None was careless: each was written by reading
  a run and recording what it printed, which is how a defect becomes a golden and then
  guards itself for months. **Derive the expected value independently of the
  implementation** — from an external definition (IEEE, POSIX, the RTL's own docs), from
  arithmetic written out beside the assertion, or from a second path through the engine
  that reaches the answer another way. Never off the run.
- **Saving a scope counter is not saving the scope.** The BREAK fix saved `FLoopDepth`
  around a function body and left `FLoopBreaks`/`FLoopConts` -- which are INDEXED BY that
  depth -- shared with the enclosing loop, which turned one hang into a worse one. When
  you save a variable to scope something, ask what else is keyed by it.
- **Green suites prove the absence of regression, not the presence of correctness.** With
  every golden byte-exact on both OSes, an adversarial sweep still found defects that
  killed the process. When a subsystem looks finished, attack it rather than extend it.
- **A verification stage that never rejects is measuring nothing.** Refuters that killed
  0 of 45 findings were too soft, exactly like a test that passes with the fix removed.
- **Measure the library; do not reason about it.** Two rounds of reasoning about where
  fcl-json loses bytes were wrong; a twenty-line probe answered it in one run.
- **When agents work in parallel, partition by dependency, not by directory** — and
  `isolation: worktree` is not a sandbox: an agent given a path in its prompt will use it.

## Conventions

- **BASIC: the descriptive form, in whole words with a space** (the owner's rule, 2026-12-29):
  `end while`, `end if`, `end function`, `end sub`, `end type`, `end select` -- not `endwhile`,
  `wend`, `endif` and the like. Only `for` is closed by `next`, which is preferred over an `end for`.
  The short forms stay in the language, and in the tests that are about them.
- **BASIC: a comment begins with an apostrophe**, preferred over `rem` (the owner's rule, 2026-12-29).
- **Pascal: empty parens mark a CALL.** `a := Pop();` at the call site; no parens on the
  declaration, on a `property`, or after `@` (`@Foo()` is a compile error).
- **Adapt the comments with the code.** When importing or reworking an oracle test, the
  explaining `rem` lines are part of the change.
- **Improve on the reference confidently** where Plan9Basic has an artifact or a wart.
- Commit messages end with `Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>`.
