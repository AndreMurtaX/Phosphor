# Getting started with Phosphor BASIC

This page is for someone who downloaded a release and wants to run a program in
the next five minutes. Building from source is in the [README](../README.md);
the language itself is in [language-reference.md](language-reference.md).

## What is in the archive

One binary, `phosphor` (`phosphor.exe` on Windows). It is the interpreter, the
REPL, the compiler to portable bytecode, the packer that makes a standalone
executable, the debugger, and the host for GUI programs -- all in one file. Next
to it: the SDL3 files that games use, `LICENSE`, this documentation, and `examples/`.
[try-it.md](try-it.md) is a tour of what is new, a few minutes long.

### What it needs from the machine

| | Windows | Linux | macOS (Apple silicon, 11 or later) |
| --- | --- | --- | --- |
| the interpreter itself | nothing | `libgtk2.0-0` (the GUI library, linked even for console programs) | nothing |
| the `sqlite_*` functions | `sqlite3.dll` -- **included** in the archive, beside `phosphor.exe` | `libsqlite3-0` | nothing: the system's own |
| games | the SDL3 files -- **included**, beside `phosphor.exe` | the SDL3 files -- **included**, beside `phosphor` | the SDL3 frameworks -- **included**, beside `phosphor` |
| `https` in the `http_*` functions | OpenSSL 3: `libssl-3-x64.dll` and `libcrypto-3-x64.dll` on the `PATH` or beside `phosphor.exe` (not included) | `libssl3` | nothing: the system's own |

A missing library never stops a program that does not use it. A program that
does use it can ask first: `sqlite_available()` answers 0, and an https request
fails with `http_status` 0.

## Your first program

Save this as `hello.bas`:

```basic
println "Hello from Phosphor"
for i = 1 to 3
  println "line " + str$(i)
next
```

and run it:

```
phosphor hello.bas
```

`print` writes without a newline and `println` with one. Indexing is **base 1**
everywhere: the first character of a string, the first element of an array.

## The other things the binary does

```
phosphor                              an interactive REPL; state persists between lines
phosphor --sandbox <dir> <file.bas>   confine every path the program names to <dir>
phosphor --no-network <file.bas>      every request to the network fails
phosphor --no-clipboard <file.bas>    a clipboard of its own; yours is not read or changed
phosphor compile <in.bas> <out.pbc>   compile to portable bytecode
phosphor <file.pbc>                   run compiled bytecode
phosphor pack <in.pbc> <out>          a standalone executable, no Phosphor needed to run it
phosphor pack --assets <dir> ...      ...with a folder of pictures and sounds beside it
phosphor debug <file.bas>             step through a program; see debugging.md
phosphor profile <file.bas>           run it, then list the lines that cost the most
phosphor serve <file.bas>             answer HTTP requests with it; see libraries/web.md
phosphor look <file.bas> --to <dir>   pictures of its window, which nobody sees; see look.md
phosphor <file.bas> one "two words"   give the program arguments: paramstr$(1), (2)
phosphor <file.bas> -- --verbose      ...including ones that start with "-"
phosphor --version | --help
```

Everything after the file is the program's own: `paramcount()` says how many
there are and `paramstr$(i)` reads them, with `paramstr$(0)` the program's path.
`phosphor`'s run options (`--out`, `--sandbox`, `--no-network`, `--no-clipboard`, `--no-console`,
`--gui`) still work after the file, and any other word starting with `-` is refused unless it
follows `--`, so a misspelt `--sandbox` stops the run instead of being handed to
the program; `-` alone is an ordinary word. `phosphor -- -name.bas` runs a file
whose name starts with `-`. An empty file name is refused, and so, on Windows, is
a file name holding a character that is not valid Unicode (an unpaired UTF-16
surrogate): it would name a different file -- at every place the host takes a
word as a path: the file, `--out`, `--sandbox`, `--names`, and compile's, pack's
and debug's files. `compile` and `pack` refuse a misspelt option the same way
(`compile job.bas --chek` used to write its bytecode to a file named `--chek`),
and take a file whose name starts with `-` after `--`:
`phosphor compile -- -name.bas out.pbc`. On Windows the line is
split by Microsoft's own rules (`\"` is a quote inside a quoted argument), which
is what every launcher encodes for, and every argument reaches the program as
UTF-8 -- bytes that are not, on Linux, arrive as U+FFFD. A packed executable's
whole command line is its program's.

The REPL waits for input: start it from a terminal you type into, and leave it
with end-of-file -- Ctrl+Z then Enter on Windows, Ctrl+D on Linux and macOS.

## A program of its own

`pack` puts a compiled program into a copy of the `phosphor` that is running, so what comes
out is for that same system, and there is no option to make one for another:

```
phosphor compile notes.bas notes.pbc       # on any of them
phosphor pack notes.pbc Notes.exe          # on Windows
phosphor pack notes.pbc notes              # on Linux, and on macOS for the terminal
phosphor pack notes.pbc Notes.app          # on macOS, for the Finder
```

The `.pbc` is the same on all three: compile once, and pack it on each. `pack` writes the
program, not an installer.

## On a Mac

**The first run.** The binary is not notarised by Apple, so a copy that a browser
downloaded is refused with a warning. If you trust where it came from, take the
mark off it and off the SDL files beside it, in the folder it was unpacked to:

```bash
xattr -dr com.apple.quarantine .
```

**An application for the Finder.** Give `pack` a name that ends in `.app`:

```bash
phosphor compile notes.bas notes.pbc
phosphor pack notes.pbc Notes.app
```

`Notes.app` opens by a double click, has its own Dock icon while a window is open,
and starts in the folder `/`, so a program should build its file names from
`homepath$()`, not from the current folder. Any other name gives one executable for the terminal.

**To give it to somebody else.** `pack` signs for this machine only, and their Mac
will warn as above. With an Apple developer certificate, sign it again and have it
notarised; the program inside survives it:

```bash
codesign --force --options runtime --sign "Developer ID Application: ..." Notes.app
```

## The icon

Every window shows the icon of the program it belongs to: Phosphor's own under `phosphor
run`, and a light green one for an executable made by `pack`. The file itself keeps
Phosphor's icon in Explorer. For a bundle of your own on macOS, put an `.icns` in its
`Contents/Resources` and name it in `Info.plist`; `pack` never overwrites that file. The
drawings, with those for `.bas` and `.pbc` files, are in
[assets/icons](../assets/icons/README.md).

## A first program with some shape to it

Data that belongs together goes in a `type`; a list of it goes in an array that grows;
`for each` walks the list; a `sub` is a function that answers nothing. A parameter with a
value of its own, `power = 1`, may be left out of the call.

```basic
type enemy
  name$, x = 100, lives = 3
end type

sub hit(e@, power = 1)
  e@.lives -= power
  if e@.lives <= 0 then println e@.name$ + " is gone"
end sub

wave@ = pdim@()
arr_push@(wave@, enemy@("bat", 20, 1))
arr_push@(wave@, enemy@("wolf"))
arr_push@(wave@, enemy@("bear", 300))

for each e@ in wave@
  e@.x += 10
  hit(e@)
next
println ubound(wave@, 1); " enemies, the last at "; wave@[3].x
```

`enemy@("wolf")` gives the first field and leaves the others at what the type says.
A record is a handle, like an array: the `sub` changed the one in the list, not a copy.
A bracket left open carries a call or a list over as many lines as it needs. All of it
is in the [language reference](language-reference.md).

## Errors are values

A library function that fails does not crash the program. It answers a value
that says so (often 0 or `""`) and records why: `ioerror()` after a file
function, `http_error()` after an http one, `sqlite_error()` after an SQLite
one. A script error -- dividing by zero, a wrong type -- can be caught:

```basic
on error goto failed
x = 1 / 0
println "not reached"
end
failed:
println "caught: " + errmsg$()
```

## Running a program you did not write

`--sandbox <dir>` confines the program's file access to one directory,
`--no-network` makes every request it sends fail, and `--no-clipboard` keeps it
from what you copied. They are the only limits the
console host puts on a script: there is no time or memory
ceiling unless a host that embeds Phosphor sets one (see
[embedding.md](embedding.md)). Read the limits listed in the
[changelog](../CHANGELOG.md) before trusting a script you did not write.

## Where to go next

- [language-reference.md](language-reference.md) -- the language, with examples.
- [function-reference.md](function-reference.md) -- every built-in function.
- [libraries/](libraries/) -- one page per library: files, strings, JSON,
  SQLite, HTTP, zip, regex, GUI, and more.
- [embedding.md](embedding.md) -- linking the engine into your own Free Pascal
  program, with the execution ceilings a host can set.
- [try-it.md](try-it.md) -- what is new, tried by hand in a few minutes.
- [game-tutorial.md](game-tutorial.md) -- a small game, step by step.
- [gallery.md](gallery.md) -- every example with its picture, its keys and something to change.
- `examples/` in the archive -- runnable programs, `inventory.bas` for records and lists
  among them, and thirteen windowed ones that wait for you to close them: `gui_demo.bas`;
  `taskbar.bas`; `sales_chart.bas`, a chart that is saved as a PNG too; `stars.bas` and
  `cave.bas`, two small games; `sparks.bas`, fireworks, fire, snow and water; `jewels.bas`, `garden.bas`, `factory.bas`, `swarm.bas`, `island.bas`
  and `stellartide.bas`, six larger ones; and `contact_manager.bas`, a
  whole application -- suppliers, customers, their contacts and the history of
  what was said to them, in SQLite, behind a login. Run it with
  `phosphor examples/contact_manager.bas`; it needs the SQLite runtime
  (`sqlite3.dll` beside `phosphor.exe` on Windows, `libsqlite3` on Linux).
