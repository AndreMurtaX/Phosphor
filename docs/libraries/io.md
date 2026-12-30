# io — files, directories and paths, where a failure is an answer

`engine/libs/PhosphorIoLib.pas` · 60 functions · always available

## What it is for

This is the library a program uses to read and write whole files, walk
directories, and take a path apart. Its founding promise is **byte fidelity**: no
BOM is written and no line ending is translated, so eleven characters written are
eleven read back and a bare LF stays one character. A file written on Windows and
read on Linux is the same file, and a golden over one holds on both.

Nothing here raises. A write that could not happen answers `0`, a read of a file
that is not there answers `""`, a listing of a directory that does not exist
answers `""` — and where the reason is worth knowing, `ioerror()` holds a code and
`iostrerror$()` the English text for it. That is the same house rule the rest of
the engine follows, with one consequence a caller must plan for: **empty is a real
answer**. `""` from `file_readalltext$` is an empty file *or* a missing one;
`file_getsize` answers `0` for a file with nothing in it *and* for a file that was
never there. When the difference matters, ask `file_exists` or read `ioerror()`
immediately after the call — not three calls later, because only some functions
write to that slot and the rest leave whatever the last one left.

**A refusal always says so.** Every function on this page, and the classic
`mkdir`/`rmdir`/`chdir`/`kill`/`fileexists`/`forcedirectories` and the string
list's file calls, records `5` in `ioerror()` — `iostrerror$()` answers
`access denied` — when the [sandbox](../embedding.md#the-filesystem-sandbox)
refuses its path, whatever else the call answers. Until 2026-10-06 one of them
recorded `2`, five recorded `3`, and the rest recorded nothing.

A mutator answers **information**, not "I tried". `dir_delete` answers whether the
directory is gone afterwards, so a non-empty directory without the recursive flag
answers `0` and stays standing; `dir_create` answers whether the directory exists
afterwards, so creating one that is already there answers `1`. Both refuse an empty
path or a bare filesystem root before touching anything — `dir_delete("", 1)` once
resolved the empty string to the root of the current drive and deleted from there,
answering success. Two more shapes are refused the same way, and neither is a
spelling of a root. A path with a NUL byte in it, because the gate reads the whole
string while the OS stops at the first one — that one is refused for a **read** as
well. And a directory the platform will not identify: a symlink or a junction
whose target it declines to name. A link the platform *can* follow is followed and
allowed, so "the path is a link" is not on this list.

The path half is **pure string work**: no file has to exist, nothing is checked
against the disk, and `/` and `\` both separate on every platform, so a path
written with `/` behaves identically on Windows and Linux. Directory listings are
LF-joined, hold **bare names** (never full paths, even from a recursive walk), and
are sorted by **bytes** rather than by the machine's collation — an arbitrary
order, but the same arbitrary order everywhere. Index them with `line$(list$, n)`,
which is base-1 like every other index in Phosphor.

Everything that touches the disk asks the [filesystem
sandbox](../embedding.md#the-filesystem-sandbox) first, at **every level** of a
recursive walk, so a directory symlink cannot carry a listing or a deletion out of
the root. Outside the root, `file_exists` and `dir_exists` answer `0` — a
deliberate lie, because answering truthfully would map a filesystem the script is
not allowed to read.

**A FIFO, a socket or a device is never opened.** Opening a Linux FIFO waits in
the kernel for the other end — a writer for a reader, a reader for a writer — and
no [execution ceiling](../embedding.md#the-ceilings-reach-inside-a-library-call-too)
reaches a call that is waiting there: `MaxSteps` and `TimeoutMs` are asked between
instructions. So every function on this page that reads or writes a file's
contents, the classic `open … as #n` in every mode, the string list's, the
config's and the RAG index's file reads, the GUI's picture loaders, and the
packages' file doors (gzip, base64, zip, sqlite, and the http certificate paths)
first ask what the path leads to, **links followed**, and refuse a FIFO, a socket
or a device — `file_kind$`'s `"fifo"`, `"socket"` and `"device"`. On Windows that
is asked of the OS by a handle opened with no access rights, not of the spelling:
a named pipe is refused by any of its names (`\\.\pipe\x`, `\\localhost\pipe\x`,
`\\?\UNC\…`, `\\?\GLOBALROOT\Device\NamedPipe\x`), and so is `CON`. The refusal is
the door's ordinary failure (`0`, `""`, an empty buffer; a classic `open` raises
`cannot open "…": not a file but a FIFO, a socket or a device`), and `ioerror()` is
`222`, `"not a file: a FIFO, a socket or a device"`. **The null device is the one
device let through** — `/dev/null` (or a link to it) on Linux, `NUL` / `\\.\NUL` on
Windows — because it waits for nothing: writing to it is still how a program
throws output away. A folder walk that meets one — `dir_copy` over a tree
holding a FIFO — copies everything else and leaves it out. Until round 11 only
`file_getsize` knew this, and sixteen doors hung on a FIFO, this page's worked
example among them. What is left: the question and the open are two calls, so
**another process** replacing a file with a FIFO between them still wins — a
script cannot make a FIFO itself.

## Functions

### Whole-file text

| function | what it answers |
| --- | --- |
| `file_readalltext$(path$) → str` | the whole file, byte for byte. `""` when the file is missing, locked or outside the sandbox — and `ioerror()` becomes `2`, or `5` when the sandbox refused the path, or `222` when it is a FIFO, a socket or a device. An empty file answers `""` too |
| `file_writealltext(path$, text$) → num` | `1` when the bytes were written (creating or replacing the file), `0` when the path was refused or could not be opened. Writing `""` makes an empty file |
| `file_appendalltext(path$, text$) → num` | `1` when the text was added to the end; a file that does not exist is created. It reads the file and rewrites it, so the cost is the size of the **file**, not of the addition — for repeated appending, open a channel instead |
| `file_exists(path$) → num` | `1` if the file is there. `0` for a directory, and `0` for anything outside the sandbox root whether it exists or not. A FIFO, a socket or a device is there too and answers `1`, though no door opens it (see *a FIFO, a socket or a device is never opened*, above); `file_kind$` tells them apart |
| `file_delete(path$) → num` | `1` when the file is gone by this call. `0` when it was missing, in use, or refused — `ioerror()` is `3` for a plain failure, `5` for a refusal, and `0` again after a success |
| `file_copy(src$, dst$ [, overwrite]) → num` | `1` when the bytes arrived. `0` when either end was refused, the source could not be read — or the three-argument form was given `0` and the target already exists. **The two-argument form always overwrites**. Under an [execution budget](../embedding.md#the-ceilings-reach-inside-a-library-call-too) a copy costs two units a byte (it reads and writes every byte) and is asked for **whole, before a byte is read**: a file too large for what is left is the call's `peLimit`, nothing is written, and the run goes on — a smaller `file_copy` after it still works. `dir_copy` asks the same of each file it copies |
| `file_move(src$, dst$) → num` | `1` when the rename happened. `0` when refused, when the target already exists — a file, a directory or a symlink, on every platform (until 2026-10-05 Linux replaced an existing file instead) — or when the two paths are on different volumes: it is one rename, with no copy-and-delete fallback. A rename that changes only the case of a name still works. The existence check and the rename are two calls, so a second process creating the target between them can still lose it on Linux |
| `file_createempty(path$) → num` | `1` when a zero-length file exists afterwards — it **truncates** one that was already there. `0` when refused |
| `file_getsize(path$) → num` | the size in bytes of a **regular file as it is now** — through a hard link or a symbolic link (the target's size), and while another handle, this program's or another's, is still writing it. Nothing is read: on Linux it is a `stat`; on Windows a handle opened with **no access rights** asks the file itself, which no sharing mode refuses, so a file another process holds locked is answered too. `0` for a missing or refused path and for anything that is not a regular file: a directory, a FIFO, a device, a link that leads nowhere. Until round 9 it opened the path for reading, and on Linux opening a FIFO with no writer **blocked** in the kernel past every ceiling; round 9 then read the **directory entry**, which on Windows is not current — `0` for a 142000-byte file still being written, the old size through the other name of a hard link, `0` through a symbolic link — while Linux answered right (fixed in round 10). `0` is also what an empty file answers |
| `savetext$(path$, enc$, text$) → str` | `path$` — always, written or not. The encoding argument is accepted and ignored (utf-8 *is* raw bytes here). It cannot report an ordinary failure — it neither answers one nor sets `ioerror()` for it — though a sandbox refusal does set `ioerror()` to `5`. Use `file_writealltext` when you need to know |
| `opentext$(path$, enc$) → str` | the file's text, `""` when it could not be read. Unlike `file_readalltext$` it leaves `ioerror()` untouched for an ordinary failure, so that failure is invisible; a sandbox refusal sets `5` |

### Bytes

| function | what it answers |
| --- | --- |
| `file_readallbytes@(path$) → handle` | a byte buffer holding the file. A missing or refused file still answers a **valid handle** — an empty one, so `buffer_len` of it is `0`. There is no failure handle to check for |
| `file_writeallbytes(path$, bytes@) → num` | `1` when the buffer's bytes reached the file. `0` when the path was refused, or when the handle is not a byte buffer — a fabricated handle writes nothing rather than being obeyed |

The handle is the same one `buffer_new@` works on, so a file can be read, edited in
place and written back without a conversion step.

### Timestamps

Times are **date numbers**, the same values `now` and `strtodate` speak.

| function | what it answers |
| --- | --- |
| `file_getcreationtime(path$) → num`, `file_getlastwritetime(path$) → num`, `file_getlastaccesstime(path$) → num` | the file's timestamp. All three read the **same** underlying value — the modification time the filesystem keeps — so they always agree. Through a symbolic link it is the **target's** time, on both systems (until round 10 Windows answered the link's own). `0` when the file is missing or refused |
| `file_setcreationtime(path$, t) → num`, `file_setlastwritetime(path$, t) → num`, `file_setlastaccesstime(path$, t) → num` | `1` when the sandbox allowed the attempt, `0` when it refused. All three set that same modification time, and none of them checks that the OS accepted it, so `1` means "asked", not "verified" — read it back if it matters |
| `dir_setcreationtime(path$, t) → num`, `dir_setlastwritetime(path$, t) → num`, `dir_setlastaccesstime(path$, t) → num` | always `1`. These do **not touch the filesystem**: the value goes into a table inside the process, in three separate slots, because a directory's date cannot be read back portably |
| `dir_getcreationtime(path$) → num`, `dir_getlastwritetime(path$) → num`, `dir_getlastaccesstime(path$) → num` | the value stored earlier **in this run**, and `0` when nothing was stored — including for a directory that really exists with a real date on disk. The key is the literal string given, so `"a/b"` and `"a/b/"` are different entries, and the table dies with the process |

### Directories

| function | what it answers |
| --- | --- |
| `dir_exists(path$) → num` | `1` if the directory is there; `0` outside the sandbox root, existing or not |
| `dir_create(path$) → num` | `1` when the directory exists afterwards — the whole missing chain is made, and one that already existed also answers `1`. `0` with `ioerror()` `5` when refused, which includes an empty path and a filesystem root, and `3` when the system could not make it |
| `dir_delete(path$ [, recursive]) → num` | `1` when the directory is gone. Without the flag, a **non-empty** directory answers `0` and stays where it is (`ioerror()` `3`); with the flag the tree goes. Two asymmetries worth knowing: a directory that was never there answers `0` non-recursively but `1` recursively, and an empty path, a bare separator or a drive root is refused outright by both |
| `dir_isempty(path$) → num` | `1` when the listing holds neither files nor subdirectories. A directory that does not exist, or that the sandbox refuses, also lists nothing and so also answers `1` |
| `dir_getfiles$(path$ [, pattern$ [, recursive]]) → str` | the file names, LF-separated and byte-sorted. `""` when there are none, when the directory is missing, or when it was refused. The glob (`*`, `?`) is matched **case-insensitively on every platform**, and the recursive form still answers bare names — you lose which subdirectory each came from |
| `dir_getdirectories$(path$ [, pattern$ [, recursive]]) → str` | the same, for subdirectory names |
| `dir_getentries$(path$ [, pattern$]) → str` | files and subdirectories together, one list. There is no recursive form of this one |
| `dir_getparent$(path$) → str` | everything before the last separator, a trailing separator on the input ignored first. `""` when there is no separator — a bare name has no parent to name, and neither does a root |
| `dir_isrelativepath(path$) → num` | `1` when the path has no leading separator and no drive letter. `""` answers `1` |
| `dir_getcurrent$() → str` | the process working directory. Not filtered by the sandbox — it is where relative paths resolve from, whether or not the script may read it |
| `dir_setcurrent(path$) → num` | `1` when the working directory moved. `0` when the directory does not exist (`ioerror()` `3`), or when it is outside the root or is `""` (`5`) — the move is refused rather than the writes that would follow it, and `""` names nothing to move to, with or without a sandbox |
| `dir_copy(src$, dst$) → num` | `1` when the destination root was created and both ends were permitted, having then copied the tree file by file. A single file inside that could not be copied is **not** reported: the answer covers the destination, not every leaf |
| `dir_move(src$, dst$) → num` | `1` when the rename happened. `0` when refused, when the target exists — even an empty directory, which Linux used to replace — or across volumes; like `file_move`, there is no copy fallback |

### What a path is — asked of the operating system

A file has more names than its spelling: on Windows an 8.3 alias
(`TRUNCV~1.DB-` for `truncvictim.db-journal`), a trailing dot it drops, another
case, a symbolic link or junction, a stream (`name:stream`, and `name::$DATA`,
which *is* the file); on Linux a symbolic link. A check that reads the string
judges one spelling and lets the others by — round 10 of the adversarial review
found six such doors in one program. These two ask the OS instead. Both are
sandbox-checked like every other path function: outside the root they answer
`""` with `ioerror()` `5`.

| function | what it answers |
| --- | --- |
| `file_kind$(path$) → str` | what is at `path$` itself: `"file"`, `"dir"`, `"link"` (a symbolic link or a Windows junction — whatever it leads to, and whether it leads anywhere), `"fifo"` (a Linux FIFO; on Windows a pipe, `\\.\pipe\…`), `"device"` (`/dev/null`; on Windows a name the OS maps to a device — the bare `NUL` or `CON`, as GetFullPathNameW decides, which on Windows 10 also covers `C:\x\CON`), `"socket"`, `"stream"` (Windows: any path naming a stream by its syntax), or `"none"` when nothing is there — the empty name included. `""` when it cannot be told, with `ioerror()` `3`; `0` after an answer. **Nothing is opened for reading**: on Linux it is an `lstat`; on Windows a handle with *no* access rights, on the entry itself and never through a link, and never on a name that is a device or a pipe |
| `path_canonical$(path$) → str` | the one full name of the file `path$` leads to: links followed, `.` and `..` resolved, and on Windows 8.3 aliases expanded, a trailing dot or space dropped, the case as the folder holds it (`GetFinalPathNameByHandleW`, without its `\\?\`); on macOS, the case as the disk holds it. A name that is **not there yet** answers its folder's canonical name joined to the name as given — the name a file created there would have. `""` with `ioerror()` `3` when there is no such name: a link that leads to no file (there is something there, and no file to name), a folder that is not there, a stream, a Windows device or pipe. On Linux a device or a FIFO has a name and answers it |

Compare canonical names, not spellings, to ask whether two paths are one file —
and compare them ignoring case on Windows only when one of them is not there yet.
A hard link is still a second name nothing here can see.

```basic
rem Refuse a name that is not a plain file, or is another spelling of a log.
p$ = path_combine$(temppath$(), "orders.db")
k$ = file_kind$(p$)
if k$ <> "file" and k$ <> "none" then
  println "not a file: " + k$
else
  c$ = path_canonical$(p$)
  if c$ = "" then
    println "cannot tell where it leads: " + iostrerror$()
  elseif right$(lcase$(c$), 4) = "-wal" then
    println "that is a log: " + c$
  else
    println "ok: " + c$
  end if
end if
```

### Paths — pure string operations

None of these touch the disk, none is sandbox-checked, and `/` and `\` both count
as separators on every platform.

| function | what it answers |
| --- | --- |
| `path_combine$(a$, b$ [, c$]) → str` | the parts joined with the platform separator, unless the left part already ends in one. A **rooted second part is appended, not obeyed**: `path_combine$("one", "/two")` answers `one\/two`, it does not start over at the root |
| `path_getdirectoryname$(path$) → str` | the directory part **without** a trailing separator; `""` when the path has no separator |
| `extractfilepath$(path$) → str` | the same directory part **with** its trailing separator; `""` when there is no separator |
| `path_getfilename$(path$) → str`, `extractfilename$(path$) → str` | the last component — the whole string when there is no separator. Two spellings of one function |
| `path_getextension$(path$) → str`, `extractfileext$(path$) → str` | the last dot of the **last component** onward, dot included. `""` when that component has no dot, so a dot in a directory name is never mistaken for an extension |
| `path_getfilenamenoext$(path$) → str` | the last component with its extension cut off; the whole name when there is none |
| `path_changeextension$(path$, ext$) → str`, `changefileext$(path$, ext$) → str` | the path with everything from the last dot replaced by `ext$` — **appended** when there was no extension. Pass `ext$` with its dot; nothing is inserted for you |
| `path_hasextension(path$) → num` | `1` when the last component contains a dot, `0` otherwise |
| `path_getfullpath$(path$) → str` | the absolute form, resolved against the current working directory. It does not check that anything exists, and it is not sandbox-checked — an answer here is not permission |
| `path_ispathrooted(path$) → num` | `1` when the path starts with a separator or carries a drive letter; `0` for `""` |
| `path_isrelativepath(path$) → num` | the same question the other way round; identical to `dir_isrelativepath` |
| `path_getpathroot$(path$) → str` | `C:\` for a drive-letter path (with that backslash on every platform), the leading separator for a rooted one, `""` for a relative path |
| `path_matchespattern(name$, pattern$ [, casesensitive]) → num` | `1` when the glob matches. The third argument is case-**sensitive**: `1` is strict, `0` and the two-argument form are lenient. `*` and `?` have no path-segment meaning here — `*` matches separators too |
| `path_hasvalidpathchars(s$) → num` | `0` when the string holds a control character (below 32), `1` otherwise. `""` answers `1` |
| `path_hasvalidfilenamechars(s$) → num` | the same, and also `0` for `/ \ : * ? " < > |` — rejected on every platform, so a name that is legal on Linux and illegal on Windows is refused on both |

### The last I/O error

| function | what it answers |
| --- | --- |
| `ioerror() → num` | `0` clean, `2` a read that found nothing, `3` an operation that failed, `5` a path the sandbox refused (from any function that asks it), `222` a path that leads to a FIFO, a socket or a device, which nothing opens. Only the functions noted above write to it — everything else leaves it alone, so read it **immediately** after the call you care about, not later |
| `iostrerror$() → str` | the text for that code: `"No error"` for `0`, `"file not found"`, `"path not found"`, and named entries for the other codes a BASIC program meets. Always English, on every machine: the operating system's own message came back in the machine's language and its ANSI code page, which is not valid UTF-8 and could not hold a golden across two computers. A code with no entry reads `I/O error <n>` |

## A worked example

A small archiving job: build a work directory under the platform's temp path,
write some logs into it, copy every `.log` into an archive beside them, and clear
up — checking the answer at each step instead of assuming it.

```basic
rem Collect every .log in a work directory into an archive beside it.

work$ = path_combine$(temppath$(), "phosphor_io_demo")
arch$ = path_combine$(work$, "archive")

if dir_exists(work$) <> 0 then dir_delete(work$, 1)

if dir_create(work$) = 0 then
  println "cannot use " + work$ + ": " + iostrerror$()
else
  dir_create(arch$)
  file_writealltext(path_combine$(work$, "monday.log"), "6 passed" + chr$(10))
  file_writealltext(path_combine$(work$, "tuesday.log"), "7 passed, 1 failed" + chr$(10))
  file_writealltext(path_combine$(work$, "notes.txt"), "not a log")

  names$ = dir_getfiles$(work$, "*.log")
  total = 0
  i = 1
  while line$(names$, i) <> ""
    name$ = line$(names$, i)
    src$ = path_combine$(work$, name$)
    total = total + file_getsize(src$)
    rem the 0 says "do not overwrite": an archive copy already there is kept
    ok = file_copy(src$, path_combine$(arch$, name$), 0)
    println name$ + "  " + str$(file_getsize(src$)) + " bytes  copied=" + str$(ok)
    i = i + 1
  end while
  println "archived " + str$(total) + " bytes"

  if dir_delete(work$, 1) = 0 then println "cleanup failed: " + iostrerror$()
end if
```

Three things it relies on:

- **The listing is names, not paths.** `dir_getfiles$` answers `monday.log`, not
  the path to it, so every use of a listed name goes back through `path_combine$`.
  That is also why the loop can end on `""`: `line$` past the end is empty, and an
  empty listing is empty on the first pass.
- **`archive` is not in the listing.** `dir_getfiles$` is files only and
  non-recursive by default, so the directory the loop is writing into cannot turn
  up as one of its own inputs.
- **Every answer is checked, including the cleanup.** `dir_delete` reports whether
  the tree really went. A version that ignored it would leave a full directory
  behind and say nothing — which is exactly the bug the function was changed to
  make impossible.

## Notes

**Streaming, not whole-file.** Everything here reads or writes a file in one go.
For record-at-a-time work — reading a large file line by line, appending without
rewriting, seeking — use the classic channel statements (`open … for input as #1`,
`input #1`, `println #1`, `seek`, `eof`), which are language, not library, and are
described in [language-reference.md](../language-reference.md).

**Binary.** `file_readallbytes@` and `file_writeallbytes` are the ends of the pipe;
the middle is the [buffer](buffer.md) package, which mutates the very same handle,
and the `bytelen`/`byteat`/`bytemid$` primitives in `str`, which read bytes out of
a string.

**Two spellings of four functions.** `extractfilename$`, `extractfileext$` and
`changefileext$` are the traditional BASIC names for `path_getfilename$`,
`path_getextension$` and `path_changeextension$` — the same code registered twice,
so a program written against either spelling runs. `extractfilepath$` is the one
that is genuinely different from its `path_*` neighbour: it keeps the trailing
separator that `path_getdirectoryname$` drops.
