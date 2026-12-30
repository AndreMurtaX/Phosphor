# sys — the machine around the program: arguments, paths, directories, colours

`engine/libs/PhosphorSysLib.pas` · 40 functions · always available

## What it is for

This is the library that answers questions about **the machine the program
happens to be running on**, rather than about the program's own data: the process
arguments, the platform's path separators, its temp and home directories, names
for a file nobody has used yet, make/remove a directory, does a file exist, remove
it, read an environment variable — plus a small self-contained colour table.

Its unit header states the design stance in one line, and it is worth taking
seriously: *many of these answer differently per platform and a few are empty on
desktop by design*. The tests for this library therefore assert that a call
**returns rather than raising**, and that a value is non-empty — not that it equals
any particular string. Nothing here fails, nothing here throws, and **empty is a
real answer**: `altseparator$()` is `""` on Linux because there is no second
separator there, and the eighteen platform paths below are `""` on every desktop
build because the desktop has no such place.

The second thing to know is **what a number coming back from the filesystem calls
means**. `1` from `mkdir`, `rmdir`, `chdir`, `kill` or `forcedirectories` means the
operation **happened**, and `0` that it did not — and `ioerror()` says which kind of
`0`: `3` when it was tried and failed, `5` when it was refused before it was
attempted, by the sandbox root the host installed or by the rule that a
destructive call is never handed a bare drive root or an empty path. Every one of
them writes that slot whatever it answers, so the code is always this call's.
`fileexists` is a question, not an operation: `1` or `0` is the answer, `ioerror()`
is `0` after it, and only a refusal makes it `5`. Until 2026-10-07 the first four
answered `1` whatever the filesystem did, as Plan9Basic does, and
`forcedirectories` and `fileexists` left the slot as the previous call had it.

The third is the **sandbox**. When a host installs a root (`phosphor --sandbox
<dir>`), the platform's scratch places answer *inside* it: `temppath$()`,
`homepath$()`, `documentspath$()` and `tempfilename$()` all point into the root's
scratch directory instead of the real user profile, so a script that keeps its
working files in the temp directory runs unchanged and contained rather than
failing on its first write. Redirecting beats refusing. `sandboxroot$()` reports
the cage but cannot open it — there is no registered setter, only the host, in
Pascal, can set or clear a root. One consequence surprises people: a **relative**
path is resolved against the *process working directory* before it is checked,
and `--sandbox` does not change that directory, so `mkdir("inside_ok")` is
refused unless the process already runs inside the root. Build working paths from
`temppath$()` and they are inside by construction.

An operator who asks for a cage and does not get one is never handed an
unconfined run instead. When `--sandbox` names a root that will not bind,
`phosphor` prints `cannot establish the sandbox root <dir> -- refusing to run
unconfined` and exits 2, and that covers the empty argument as well as
whitespace: `phosphor --sandbox "$RUNDIR" untrusted.bas` with `RUNDIR` unset used
to run wide open, silently, at exit 0.

## Functions

### Process arguments

| function | what it answers |
| --- | --- |
| `paramcount() → num` | how many arguments **the program** was given. `phosphor report.bas 2026 "two words"` gives it two; a packed executable gets every word of its own command line. A host that embeds the engine decides (`ProgramArgs`, [embedding.md](../embedding.md#the-programs-command-line)) and gives none unless it says so — never its own command line, which belongs to the application and not to the script |
| `paramstr$(i) → str` | argument `i` as text. `0` is **the program's path** — the `.bas` or `.pbc` as it was named on the command line, or the packed executable — and `1`…`paramcount()` its arguments, in UTF-8 on every system: on Windows the command line is split by Microsoft's rules (`CommandLineToArgvW`: `\"` is a quote, 2n backslashes before a quote are n), and bytes that are not well-formed UTF-8 — which Linux can pass — come back as U+FFFD, the rule `environ$` keeps. `""` for any index out of range, negative included — never an error. The one place in this engine where index `0` is meaningful, because that is the convention it reports |

Everything after the file on `phosphor`'s command line is the program's, with
two exceptions that keep a typing mistake from being silent. `phosphor`'s own
run options (`--out`, `--sandbox`, `--no-network`, `--no-clipboard`, `--no-console`, `--gui`) still work there,
and any other word that starts with `-` is **refused** (exit 2) rather than
passed on, because `phosphor job.bas --sandbx cage` is a misspelt `--sandbox`
and must not run the script unconfined. `--` ends `phosphor`'s options: what
follows it is the program's, dashes and all.

```
phosphor report.bas 2026 "two words"      paramcount() = 2
phosphor report.bas -- --verbose -5       paramcount() = 2: "--verbose", "-5"
phosphor report.bas --verbose             refused: unknown option --verbose
```

### Separators

| function | what it answers |
| --- | --- |
| `dirseparator$() → str` | the directory separator: `"\"` on Windows, `"/"` elsewhere |
| `pathseparator$() → str` | the separator *between entries* of a search path such as `PATH`: `";"` on Windows, `":"` elsewhere |
| `altseparator$() → str` | the other separator the platform also accepts: `"/"` on Windows, `""` everywhere else. The empty string is the answer "there is no second one", not a failure — code that appends it blindly still works |

### Known directories

Each answers a path with a trailing separator, and each answers inside the sandbox
root when one is set. Each is UTF-8, as every string in the engine is: on Windows
the temp directory is read from `TEMP` (then `TMP`) through the same reader as
`environ$`, and the home directory from the wide folder path. Until 2026-10-09
(round 3) both came through the ANSI code page, so a temp or profile folder with
a non-ASCII name came back wrong — `tmpé日\` as `tmpÚ?\`.

| function | what it answers |
| --- | --- |
| `temppath$() → str` | the platform's temp directory, **always a full path** with a trailing separator: on Windows `TEMP`, then `TMP`, then `USERPROFILE`, then the Windows directory (`C:\Windows\`) — Windows' own order for `GetTempPathW`, except that `TEMP` is read first, as the RTL reads it; elsewhere `TEMP`, `TMP`, `TMPDIR`, then `/tmp/`. Under a sandbox, the root's `phosphor-scratch` directory, created on demand. **A relative value is made full** against the working directory at the time of the call, as `GetTempPathW` makes its own: `TEMP=foo` answers `<working directory>\foo\`, `TEMP=C:` the current directory on drive `C:` (not the drive's root), on Linux `TMPDIR=rel` answers `<working directory>/rel/` — so a program that changes directory and then asks again gets a different directory; keep the answer if that matters. On Linux the value is used as written, never shell-expanded: `TMPDIR='~/y'` is `<working directory>/~/y/`, a directory named `~`, like `~x` (until round 10 it answered `$HOME/y/`). **A Linux value that cannot be made full is skipped as if unset**, as on Windows: a relative value while the working directory has been deleted (or is outside the process's root) — so `TMPDIR=rel` alone then answers `/tmp/` (until round 10 it answered `/rel/`, and `tempfilename$` a name that began with bytes of uninitialised memory). **A Windows value that cannot name a directory is skipped exactly as if it were not set**: one that holds an unpaired UTF-16 surrogate (read as U+FFFD it names another directory), or one no full path can be made of (`" "`). So `TEMP=x<D800>` with `TMP=y` answers `<full path of y>\`, and with `TMP` unset the profile folder — or, with `USERPROFILE` unset too, the Windows directory — the same answers as with `TEMP` unset. **On Windows the answer is never `""`** — only a host's own temp-directory hook can answer none, and a hook's answer is made full by the same rule — so `temppath$() + name` is always a full path. Until 2026-10-09 (round 4) a Windows process with neither `TEMP` nor `TMP` got `""`; until 2026-10-11 (round 7) a surrogate-bearing `TEMP` answered `x<U+FFFD>\`, and a program wrote into that directory; for the rest of that day (round 8) one unusable `TEMP` or `TMP` answered `""`; and until round 9 a value was used as written — `foo\`, `C:\`, `" \"` — and an unusable value with `USERPROFILE` unset answered `C:\Windows\Temp\` where an unset one answered `C:\Windows\`. (`environ$` still *shows* an unusable value, with U+FFFD: shown is not used.) |
| `homepath$() → str` | the user's home directory. Under a sandbox, the same scratch directory |
| `documentspath$() → str` | the home directory with `Documents` appended. This one is **composed, not asked of the OS**: the directory is never checked, and on a system whose documents folder is named in another language it names a place that does not exist |
| `sandboxroot$() → str` | the filesystem root the host confined this process to — absolute, with no trailing separator — and `""` when there is no sandbox. Read-only by design: nothing a script can call sets or clears it |

### The eighteen platform paths

These exist so a program written against a mobile-shaped platform compiles and
runs unchanged on the desktop. On every build this engine currently ships they all
share one implementation and answer `""`; the test asserts only that all eighteen
return without raising.

```
shareddocumentspath$()  librarypath$()          cachepath$()
publicpath$()           picturespath$()         sharedpicturespath$()
camerapath$()           sharedcamerapath$()     musicpath$()
sharedmusicpath$()      moviespath$()           sharedmoviespath$()
alarmspath$()           sharedalarmspath$()     downloadspath$()
shareddownloadspath$()  ringtonespath$()        sharedringtonespath$()
```

Check the result before using it. An empty string joined to a filename produces a
*relative* path, which will quietly resolve against the working directory.

### Generated names

| function | what it answers |
| --- | --- |
| `tempfilename$() → str` | a full path in the temp directory (`temppath$()`, as answered at the call) for a file that does not exist yet. It **names** the file, it does not create it — so two calls in a row can hand back the same name, and only writing the first one makes the second differ. Under a sandbox: the scratch directory, a 32-character hex name and `.tmp`. Never a relative name: when there is no temp directory at all (only a host's own temp-directory hook can answer none), the answer is `""`. Until 2026-10-09 (round 4) a Windows process with neither `TEMP` nor `TMP` set got the bare `TMP00000.tmp`, which names a file in the working directory; until 2026-10-11 (round 9) a relative `TEMP`, `TMP` or `TMPDIR` gave a relative name such as `foo\TMP00000.tmp` on both systems |
| `randomfilename$() → str` | 32 uppercase hex characters from a fresh GUID — a bare name, with no directory and no extension. Never empty, never repeated |
| `guidfilename$(dashes) → str` | a GUID as text with the braces removed: 36 characters with dashes when `dashes` is non-zero, 32 without when it is `0`. The zero form is exactly `randomfilename$()`'s shape |

### Directories and files

`1` means the operation **happened** and `0` that it did not, and `ioerror()` says
which kind of `0`: `3` when it was tried and failed, `5` when it was refused —
see the third paragraph above. A success sets it back to `0`, so it is always
this call's -- `forcedirectories` included, which until 2026-10-07 left a
refusal's `5` standing after a success and recorded nothing for a failure. Until 2026-10-07 `mkdir`, `rmdir`, `chdir` and `kill` answered `1`
whatever the filesystem said, which is what Plan9Basic does; that told a program
nothing. An empty path, or a bare drive root such as `C:\` or `/`, is refused by
every destructive one of them even with no sandbox in force. A refusal also
records `5` in `ioerror()` (`iostrerror$()` answers `access denied`), so a `0`
here can be told from whatever the previous file call left in that slot.

A path a host's execution budget cannot pay for is neither kind of `0`: it is
the call's catchable limit error, naming it, exactly as at `dir_create` and
`dir_setcurrent` (a path of 4096 bytes or less is never asked about). Until
round 9 these six answered it as a `0` with `ioerror()` `3`, and the loop that
made it ran on. The directory calls price a path at what the OS does with it,
which on Windows is about 55 ns a byte -- see
[embedding](../embedding.md#the-ceilings-reach-inside-a-library-call-too).

| function | what it answers |
| --- | --- |
| `mkdir(path$) → num` | `1` when it created the directory. `0` when the directory already existed, when its parent does not exist, or when refused. One level: `forcedirectories` makes a chain |
| `rmdir(path$) → num` | `1` when it removed the directory. `0` for a directory that is not there, for one that is not empty (it stays), or when refused. Removes one level: it is not recursive |
| `forcedirectories(path$) → num` | the one to prefer: `1` when the whole chain of directories exists afterwards — creating however many levels were missing — and `0` when it could not be made (`ioerror()` `3`) or was refused (`5`) |
| `chdir(path$) → num` | `1` when the process working directory moved. `0` for a directory that does not exist, which moves nothing, and when refused by the sandbox — for this one that means outside the sandbox root, or `""` with or without a sandbox in force (until 2026-10-07 an unsandboxed `chdir("")` answered `1` and moved nothing: the RTL's `ChDir` ignores an empty name); it is a read, so the drive-root rule does not apply |
| `fileexists(path$, followlink) → num` | `1` when the file is there, `0` when it is not. A non-zero `followlink` resolves a symbolic link and asks about its target; `0` asks about the link itself. A refused path also answers `0`, and it can be told from absent by `ioerror()`: `5` for the refusal, `0` after any answer |
| `kill(path$) → num` | `1` when it deleted the file. `0` for a file that is not there, for a directory (`rmdir` removes those), for one the OS would not delete, or when refused |

### Environment

| function | what it answers |
| --- | --- |
| `environ$(name$) → str` | the value of that environment variable, and `""` when it is not set. A variable set to the empty string and one that does not exist give the same answer, so this cannot test for presence. Read-only: there is no setter. A name that is empty or holds `=` or a NUL answers `""` without asking the OS: no program can have set such a variable, and the OS would have answered for a different one — until 2026-10-09 `environ$("")` on Windows answered `C:=C:\...`, the hidden per-drive entry at the head of the environment block. So does a name whose bytes are not well-formed UTF-8, which no variable can have — on Linux too, where the environment is bytes and such a name could be set; the program cannot name it in the engine's text. The name and the value are **UTF-8** on every system: whatever the OS holds that is not a well-formed character — an unpaired surrogate on Windows, bytes that are not UTF-8 on Linux — comes back as U+FFFD, one for each maximal ill-formed subsequence (the Unicode Standard's substitution of maximal subparts, which is also Python's `errors="replace"`), so `a`, byte 255, `b` reads `a` U+FFFD `b`. (Until 2026-10-09, round 4, both rules held on Windows only: Linux asked the OS about any name and handed the value's bytes back as they were.) A name is matched as the OS matches it — on Windows without regard to case, non-ASCII letters included, so `environ$("phx_ção")` reads `PHX_ÇÃO` |

Until 2026-10-09 (round 3) `environ$` on Windows read the environment through the
ANSI code page and tagged the bytes as the OEM one: a variable holding `ação日本€`
came back as `aþÒo??Ç`, and a name with a non-ASCII letter was never found at
all. It reads the wide environment now. The suite cannot show this — a program
cannot set a variable, and the runners give it none with a non-ASCII value — so
it was measured from outside: a child started with `PHX_A=ação日本€` and
`PHX_ÇÃO=ok`, its output compared byte for byte with Python's UTF-8 encoding of
the same text.

### Colours

The engine has no GUI, so this is a **self-contained name↔number table** — the
sixteen HTML colour names, held here and nowhere else. The numbers are in TColor
byte order (`$00BBGGRR`), which is why `Red` is `255` and `Blue` is `16711680`
rather than the other way round. A colour is an **unsigned 32-bit number** — the
top byte is the alpha `alphacolor` sets — so every colour is in
`0`..`4294967295`. (Until 2026-10-09 a literal was read as a *signed* 32-bit
number: `color("4294967295")` was `-1`, `alphacolor("$80FF0000")` was `-65536`,
and `colortostr$` clamped everything from 2^31 up to `"$7FFFFFFF"`.)

| function | what it answers |
| --- | --- |
| `color(name$) → num` | the number for a colour name, matched case-insensitively against the sixteen. Failing that it parses the string as a literal, so `"$00FF00"` and `"65280"` both read, and so does `"$FF0000FF"`, `4278190335`. A literal is an optional sign, then decimal digits or digits after a `$`, `0x`, `&` (octal) or `%` (binary) prefix, at any length; it is read as **sign and magnitude**, the rule `input` reads radix text by, so `"-$FFFFFFFFFFFFFFFF"` is a negative number and `"$"` followed by 300 zeros and `"FF"` is 255. A NUL is no digit: text holding one is no literal. A name it does not know answers `0` — which *is* Black, so an unrecognised name cannot be told apart from a request for black — and so does a literal outside `0`..`4294967295`: `"-1"`, `"4294967296"`, `"$100000000"`, `"-$FFFFFFFF00000001"`. (Until 2026-10-09, round 4, the literal went to FPC's reader, which negates a radix magnitude only after reading it as a signed 64-bit pattern — `"-$FFFFFFFFFFFFFFFF"` was `1` and `"-$FFFFFFFF00000001"` white — refused a literal past 255 bytes, and stopped reading at a NUL) |
| `colortostr$(n) → str` | the name, when `n` is exactly one of the sixteen values. Otherwise a `$` and the whole unsigned 32-bit value in hex, padded to six digits: `colortostr$(12345)` is `"$003039"`, `colortostr$(4294967295)` is `"$FFFFFFFF"`. A negative number is its 32-bit pattern — `colortostr$(-1)` is `"$FFFFFFFF"` too — so the domain is `-2147483648`..`4294967295`; outside it no 32-bit pattern spells the number, and the answer is `""`. `color(colortostr$(n))` is `n` for every colour |
| `alphacolor(name$) → num` | the same lookup with an opaque alpha byte set: `alphacolor("Red")` is `4278190335`, and `alphacolor("$80FF0000")` is `4294901760` — an alpha byte already there is made opaque. Because the alpha byte is always added, an unknown name answers `4278190080` — opaque black — and never `0` |

## A worked example

A scratch working directory under the platform's own temp path: made, used, and
taken away again. It runs identically inside a sandbox, where every path it builds
lands in the root instead.

```basic
' A scratch working directory under the platform's own temp path: made,
' used, and taken away again. Every call below that touches the disk
' answers 1 when it happened and 0 when it did not, and ioerror() says
' why: 3 for a failure, 5 for a refusal.

println "arguments: " + str$(paramcount()) + ", program " + extractfilename$(paramstr$(0))
for i = 1 to paramcount()
  println "  " + str$(i) + ": " + paramstr$(i)
next
println "separators: dir '" + dirseparator$() + "'  path '" + pathseparator$() + "'  alt '" + altseparator$() + "'"
println "sandbox root: '" + sandboxroot$() + "'"

work$ = path_combine$(temppath$(), "phosphor_sys_demo")
logs$ = path_combine$(work$, "logs")
if forcedirectories(logs$) = 0 then
  println "refused: " + logs$
else
  note$ = path_combine$(logs$, randomfilename$() + ".txt")
  file_writealltext(note$, "home is " + homepath$())
  println "wrote " + extractfilename$(note$)
  println "exists: " + str$(fileexists(note$, 0)) + ", absent: " + str$(fileexists(path_combine$(logs$, "nope.txt"), 0))

  ' tempfilename$ picks a name; it does not create the file, which is
  ' why the next line says the file it named is not there.
  pick$ = tempfilename$()
  println "temp name " + extractfilename$(pick$) + ", exists: " + str$(fileexists(pick$, 0))

  kill(note$)
  println "after kill, exists: " + str$(fileexists(note$, 0))
  rmdir(logs$)
  rmdir(work$)
  println "directory still there: " + str$(dir_exists(work$))
end if

' Colours are a table this library carries itself; the numbers are in
' TColor byte order, so Red is 255 and Blue is not.
c = color("Teal")
println "Teal = " + str$(c) + " -> '" + colortostr$(c) + "', opaque " + str$(alphacolor("Teal"))
println "Blue = " + str$(color("Blue")) + ", a literal $00FF00 = " + str$(color("$00FF00"))
println "an unknown name = " + str$(color("chartreuse")) + " (which is " + colortostr$(0) + ")"
println "no such variable: '" + environ$("P9B_NOT_SET") + "', PATH length " + str$(len(environ$("PATH")))
println "an id for a run: " + guidfilename$(1)
```

Real output from a Windows box, run with no sandbox:

```
arguments: 1, program phosphor.exe
separators: dir '\'  path ';'  alt '/'
sandbox root: ''
wrote 060F5FB3F8A1449F923DFDCFAB1CB3D4.txt
exists: 1, absent: 0
temp name TMP00000.tmp, exists: 0
after kill, exists: 0
directory still there: 0
Teal = 8421376 -> 'Teal', opaque 4286611456
Blue = 16711680, a literal $00FF00 = 65280
an unknown name = 0 (which is Black)
no such variable: '', PATH length 3478
an id for a run: 866A1AEE-FED6-4AEC-B4A9-26B76782AE18
```

Two things worth noticing:

- **`temp name TMP00000.tmp, exists: 0`.** `tempfilename$()` reserves nothing.
  Between the name and the write there is a window in which another process — or
  the same program, calling twice — can take it. Use it as a suggestion, not as a
  claim, and write to it immediately; `randomfilename$()` is a better basis when
  the name only has to be unique among files this program makes.
- **`an unknown name = 0 (which is Black)`.** `color` cannot report failure,
  because every possible answer is a valid colour. If the name comes from a user
  or a config file, round-trip it — `colortostr$(color(name$))` gives back a name
  only when the table actually knew it.

## Notes

**Path *strings* are a different library.** Taking a path apart and putting it
back together — `extractfilename$`, `extractfilepath$`, `extractfileext$`,
`changefileext$`, `path_combine$` — is string surgery that never touches the disk,
and lives in the io library along with `dir_exists`, `dir_create`, `dir_delete`,
`file_delete` and the rest of the file API. Note that the io names and the six
here overlap in purpose but not in behaviour: `dir_create` and `file_delete`
report what actually happened, and since 2026-10-07 so do `mkdir` and `kill`; the
difference left is that `dir_create` makes a whole chain and answers `1` for a
directory that already existed, where `mkdir` makes one level and answers `0`.

**The sandbox seen from Pascal.** Everything a script can observe about the cage
is `sandboxroot$()` plus the redirection of the scratch paths. The ceiling itself
is proven from outside, in `tests/probe_sandbox.lpr`, which builds a victim tree
beyond the root and asserts it is still standing afterwards; `tests/suite/58_sandbox.bas`
pins only what a running program can see.
