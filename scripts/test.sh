#!/usr/bin/env bash
# Builds Phosphor and runs the skeleton smoke test on Unix, byte-comparing the
# output against the golden through both non-console output paths (--out file and
# redirected stdout). The Unix counterpart of scripts/test.ps1.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"

# FIRST, before the build. This script never read $1 at all, while test.ps1 has
# had a -ProveFailure since it was written -- so the skeleton golden was proved
# able to fail on Windows and never on Linux, and `bash scripts/test.sh
# -ProveFailure` printed the ordinary all-PASS run.
. "$here/lib/runner.sh"
. "$here/lib/platform.sh"
runner_args "test.sh" prove "$@"

bash "$here/build.sh"

exe="$root/bin/phosphor"
bas="$root/tests/skeleton/hello.bas"
expected="$root/tests/skeleton/hello.expected"
outA="$(mktemp)"; outB="$(mktemp)"; outC="$(mktemp)"; outD="$(mktemp)"
pbc="$(mktemp -u).pbc"; packed="$(mktemp -u).run"; packedD="$(mktemp -u).nc.run"
trap 'code=$?; rm -f "$outA" "$outB" "$outC" "$outD" "$pbc" "$packed" "$packedD"; runner_ended $code' EXIT

echo
"$exe" run "$bas" --out "$outA"                 # A: --out file path
"$exe" run "$bas" > "$outB"                      # B: redirected stdout (raw bytes)
# C: pack takes COMPILED bytecode, so the pipeline is compile-then-pack.
"$exe" compile "$bas" "$pbc"
"$exe" pack "$pbc" "$packed"
"$packed" > "$outC"                              #    and run it with no arguments
# D: the same, packed --no-console. On Unix the flag is a NO-OP -- the terminal is
# the user's, never the program's -- and it must still be accepted and still
# produce the same bytes, because a flag that is refused on one platform makes a
# build script platform-specific for no reason.
"$exe" pack --no-console "$pbc" "$packedD"
"$packedD" > "$outD"

fail=0

# ProveFailure: flip one bit of the FIRST byte of a private copy of the golden and
# compare against that, so every byte comparison below must report a mismatch. The
# same corruption test.ps1 applies (`-bxor 0x20`), on a copy -- the golden itself is
# never touched, because a corrupted golden left behind by an interrupted run is a
# defect recorded as an expectation.
# provetmp is EMPTY unless proving, and it is the only thing the traps remove.
# `cmpto` must never reach an `rm`: in the ordinary run it IS the golden, and the
# trap below at the $hidir block replaces this one wholesale, so a trap written
# against `cmpto` would delete tests/skeleton/hello.expected on every clean run.
# `rm -f ""` is a no-op, which is what makes the empty case safe.
provetmp=""
cmpto="$expected"
if [ "$runner_prove" -eq 1 ]; then
  provetmp="$(mktemp)"; cmpto="$provetmp"
  trap 'code=$?; rm -f "$outA" "$outB" "$outC" "$outD" "$pbc" "$packed" "$packedD" "$provetmp"; runner_ended $code' EXIT
  cp "$expected" "$cmpto"
  b0="$(od -An -tu1 -N1 "$expected" | tr -d ' ')"
  printf "$(printf '\\%03o' "$((b0 ^ 0x20))")" | dd of="$cmpto" bs=1 seek=0 count=1 conv=notrunc 2>/dev/null
  echo "ProveFailure: expectation corrupted on purpose"
fi

if cmp -s "$outA" "$cmpto"; then echo "PASS  A:--out        ($(wc -c <"$outA") bytes match golden)"
else echo "FAIL  A:--out"; fail=1; fi
if cmp -s "$outB" "$cmpto"; then echo "PASS  B:stdout-redir ($(wc -c <"$outB") bytes match golden)"
else echo "FAIL  B:stdout-redir"; fail=1; fi
if cmp -s "$outC" "$cmpto"; then echo "PASS  C:packed       ($(wc -c <"$outC") bytes match golden)"
else echo "FAIL  C:packed"; fail=1; fi
if cmp -s "$outD" "$cmpto"; then echo "PASS  D:packed-noconsole ($(wc -c <"$outD") bytes match golden)"
else echo "FAIL  D:packed-noconsole"; fail=1; fi

# The trailer has to be the VERSIONED one, or there is nowhere for a flag to live.
#
# ON macOS THE TRAILER IS NOT THE LAST THING IN THE FILE: the signature is, and the
# kernel kills a binary whose signature does not match. So a file is read, and
# damaged, with the signature taken off, and signed again before it is run: what
# a damaged file meets there is this host's check, as elsewhere, not the kernel's.
unsigned() {  # from to
  cp "$1" "$2"
  if [ "$(uname -s)" = Darwin ]; then codesign --remove-signature "$2"; fi
}
sign_again() {  # files...
  if [ "$(uname -s)" = Darwin ]; then codesign --force --sign - "$@" 2>/dev/null; fi
}
okE=0
for f in "$packed" "$packedD"; do
  unsigned "$f" "$f.plain"
  m="$(tail -c 8 "$f.plain")"
  rm -f "$f.plain"
  if [ "$m" != "PHOSPBC2" ]; then
    echo "FAIL  trailer: $(basename "$f") ends with '$m', wanted 'PHOSPBC2'"; okE=1; fail=1
  fi
done
[ "$okE" -eq 0 ] && echo "PASS  E:trailer        (both packed files carry a v2 trailer)"

# F: pack REFUSES source. The rule is only real if something fails when broken.
# The `if` form is not optional: this script runs under `set -e`, and a plain
# assignment from a command that exits non-zero ABORTS the script -- which is
# exactly what happened here, silently, after E had already printed PASS. A
# condition is exempt from set -e; an assignment is not.
if refuse="$("$exe" pack "$bas" "$(mktemp -u).never" 2>&1)"; then refusecode=0; else refusecode=$?; fi
if [ "$refusecode" -eq 2 ] && echo "$refuse" | grep -q "not a .pbc" && echo "$refuse" | grep -q "phosphor compile"; then
  echo "PASS  F:pack refuses source (exit 2, and says how to compile)"
else
  echo "FAIL  F:pack refuses source (exit $refusecode)"; echo "$refuse" | sed 's/^/        /'; fail=1
fi

# G: a name no host built from this binary can provide. The COMPILER cannot judge
# that -- it has no registry, which is what lets one .pbc run on hosts with
# different packages -- but PACK can, because it carries this binary as its stub.
badbas="$(mktemp -u).bas"; badpbc="$(mktemp -u).pbc"; neverexe="$(mktemp -u).never"
printf '%s\n' 'println "before"' 'x = no_such_function_anywhere(1)' > "$badbas"

# compile alone must not complain: late binding is the point.
if out1="$("$exe" compile "$badbas" "$badpbc" 2>&1)"; then c1=0; else c1=$?; fi
okG1=0; { [ "$c1" -eq 0 ] && [ -z "$out1" ]; } || okG1=1

# compile --check must warn, still succeed, and still write the file.
if out2="$("$exe" compile --check "$badbas" "$badpbc" 2>&1)"; then c2=0; else c2=$?; fi
okG2=0
{ [ "$c2" -eq 0 ] && [ -f "$badpbc" ] && echo "$out2" | grep -q warning \
  && echo "$out2" | grep -q no_such_function_anywhere; } || okG2=1

# pack must refuse it and name it.
if out3="$("$exe" pack "$badpbc" "$neverexe" 2>&1)"; then c3=0; else c3=$?; fi
okG3=0
{ [ "$c3" -eq 1 ] && echo "$out3" | grep -q no_such_function_anywhere; } || okG3=1

if [ "$okG1" -eq 0 ] && [ "$okG2" -eq 0 ] && [ "$okG3" -eq 0 ]; then
  echo "PASS  G:name check     (compile is silent, --check warns, pack refuses)"
else
  echo "FAIL  G:name check     (silent=$okG1 warned=$okG2 refused=$okG3)"
  echo "$out3" | sed 's/^/        /'; fail=1
fi
rm -f "$badbas" "$badpbc" "$neverexe"

# G2: A CALL WITH ITS PARENTHESES LEFT OFF, USED AS A VALUE (ledger r1). The twin
# of test.ps1's block G2, which counts the fixture's lines. `grep -F >/dev/null`
# and not `grep -q`: -q exits at the first match and can SIGPIPE the producer,
# which this file's own history records as a false SKIP.
r1bas="$(mktemp -u).bas"; r1pbc="$(mktemp -u).pbc"
printf '%s\n' 'rem r1: a call with its parentheses left off, used as a value' \
  'p$ = date$' 'd$ = date$()' 'now = 3' 'println now' 'g$ = greet$' 'q = nobodyset + 1' \
  'function greet$()' '  return "hi"' 'endfunction' > "$r1bas"
if r1a="$("$exe" compile "$r1bas" "$r1pbc" 2>&1)"; then r1c1=0; else r1c1=$?; fi
if r1b="$("$exe" compile --check "$r1bas" "$r1pbc" 2>&1)"; then r1c2=0; else r1c2=$?; fi
okR1=0
{ [ "$r1c1" -eq 0 ] && [ -z "$r1a" ] && [ "$r1c2" -eq 0 ] && [ -f "$r1pbc" ] \
  && printf '%s\n' "$r1b" | grep -F '2 name(s) read as a variable that nothing assigns' >/dev/null \
  && printf '%s\n' "$r1b" | grep -F '    date$   (first read at line 2) -- did you mean date$()?' >/dev/null \
  && printf '%s\n' "$r1b" | grep -F '    greet$   (first read at line 6) -- did you mean greet$()?' >/dev/null \
  && ! printf '%s\n' "$r1b" | grep -F '    now   (first read' >/dev/null \
  && ! printf '%s\n' "$r1b" | grep -F 'nobodyset' >/dev/null; } || okR1=1
if [ "$okR1" -eq 0 ]; then
  echo "PASS  G2:a bare call used as a value (compile is silent, --check names it and its line)"
else
  echo "FAIL  G2:bare call  (compile exit $r1c1, --check exit $r1c2)"
  printf '%s\n' "$r1a" "$r1b" | sed 's/^/        /'; fail=1
fi
rm -f "$r1bas" "$r1pbc"

# H/I: A COMMAND THAT CANNOT WRITE ITS OUTPUT MUST SAY SO. `compile` and `pack`
#      used to exit 0 with zero bytes on both streams and no file produced, so a
#      build script that checked the exit code was told the artifact existed and
#      the next step packed or ran a stale one. Two shapes that fail for two
#      different reasons, because one of them passing is not the rule.
hidir="$(mktemp -d)"; mkdir -p "$hidir/adir"
# Re-declare the trap rather than adding one: a second `trap ... EXIT` REPLACES
# the first, and silently leaking every file the earlier one was cleaning up is
# not a trade this script should make for a temp directory.
trap 'code=$?; rm -f "$outA" "$outB" "$outC" "$outD" "$pbc" "$packed" "$packedD" "$provetmp"; rm -rf "$hidir"; runner_ended $code' EXIT

check_unwritable() {  # verb infile shape target
  local verb="$1" infile="$2" shape="$3" target="$4" out code
  if out="$("$exe" "$verb" "$infile" "$target" 2>&1)"; then code=0; else code=$?; fi
  if [ "$code" -ne 0 ] && echo "$out" | grep -q "cannot write to" && [ ! -f "$target" ]; then
    return 0
  fi
  echo "        $verb / $shape: exit $code, said '$out'"
  return 1
}

okH=0
check_unwritable compile "$bas" "missing directory"    "$hidir/nodir/x.pbc" || okH=1
check_unwritable compile "$bas" "output is a directory" "$hidir/adir"       || okH=1
if [ "$okH" -eq 0 ]; then echo "PASS  H:compile unwritable (exit<>0, names the path, writes nothing)"
else echo "FAIL  H:compile unwritable output is silent"; fail=1; fi

okI=0
check_unwritable pack "$pbc" "missing directory"    "$hidir/nodir/app" || okI=1
check_unwritable pack "$pbc" "output is a directory" "$hidir/adir"     || okI=1
if [ "$okI" -eq 0 ]; then echo "PASS  I:pack unwritable    (exit<>0, names the path, writes nothing)"
else echo "FAIL  I:pack unwritable output is silent"; fail=1; fi

# J: A PACKED EXECUTABLE WHOSE PAYLOAD WILL NOT VERIFY MUST REFUSE, NOT PROMPT.
#    It used to fall through to the CLI, and the CLI with no arguments is an
#    interactive BASIC prompt that runs whatever is typed and never ends by
#    itself: a corrupted or tampered app handed a user a shell, and every script
#    that shipped it saw exit 0.
#
#    The damaged files are built by SPLICING two genuinely packed executables, so
#    no byte pattern has to be guessed: both carry an intact PHOSPBC2 magic --
#    the file still says "I am a packed application" -- and only the trailer's
#    description of the payload is wrong.
basB="$hidir/second.bas"; pbcB="$hidir/second.pbc"; exeB="$hidir/second.run"
printf '%s\n' 'println "a second program, with different bytes and a different length"' > "$basB"
"$exe" compile "$basB" "$pbcB"
"$exe" pack "$pbcB" "$exeB"

plainA="$hidir/plainA"; plainB="$hidir/plainB"
unsigned "$packed" "$plainA"
unsigned "$exeB" "$plainB"
sizeA="$(wc -c < "$plainA")"
dmg1="$hidir/damaged_trailer";  dmg2="$hidir/damaged_cksum";  dmg3="$hidir/damaged_flags"
# B's whole trailer on A's body: a different offset, size and checksum.
head -c $((sizeA - 32)) "$plainA" > "$dmg1"
tail -c 32 "$plainB"               >> "$dmg1"
# Only B's checksum word, so nothing but the checksum is wrong. `tail | head`
# would SIGPIPE tail the moment head had its four bytes, and under `pipefail`
# that aborts this whole script -- so the slice goes through a file.
head -c $((sizeA - 16)) "$plainA" > "$dmg2"
tail -c 16 "$plainB"                > "$hidir/tail16"
head -c 4 "$hidir/tail16"        >> "$dmg2"
tail -c 12 "$plainA"             >> "$dmg2"
# Flag bits this build has never defined: it cannot honour what the file asks
# for, and running it anyway while ignoring the request is the same silence.
head -c $((sizeA - 12)) "$plainA" > "$dmg3"
printf '\377\377\377\377'        >> "$dmg3"
tail -c 8 "$plainA"              >> "$dmg3"
# AN OFFSET AND A SIZE WHOSE SUM OVERFLOWS (round 2, 2026-10-09) -- the twin of
# test.ps1's dmg4/dmg5, whose comment has the arithmetic. Little-endian Int64s:
# 2^63-1 is ff x7 then 7f; 1 is 01 then seven zero bytes. A's own checksum,
# flags and magic follow, so only the two fields under test are wrong.
dmg4="$hidir/damaged_offwrap";  dmg5="$hidir/damaged_sizwrap"
head -c $((sizeA - 32)) "$plainA" > "$dmg4"
printf '\377\377\377\377\377\377\377\177\001\000\000\000\000\000\000\000' >> "$dmg4"
tail -c 16 "$plainA"             >> "$dmg4"
head -c $((sizeA - 32)) "$plainA" > "$dmg5"
printf '\001\000\000\000\000\000\000\000\377\377\377\377\377\377\377\177' >> "$dmg5"
tail -c 16 "$plainA"             >> "$dmg5"
chmod +x "$dmg1" "$dmg2" "$dmg3" "$dmg4" "$dmg5"
sign_again "$dmg1" "$dmg2" "$dmg3" "$dmg4" "$dmg5"

okJ=0
check_refused() {  # path what
  local out code
  if out="$("$1" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  # exit 2 is this host's "I will not run: what I was given is wrong", the same
  # code a missing file, an unwritable --out and an unbindable sandbox answer.
  if [ "$code" -eq 2 ] && echo "$out" | grep -q corrupt && ! echo "$out" | grep -q REPL; then
    return 0
  fi
  echo "        damaged $2: exit $code, said '$out'"
  return 1
}
check_refused "$dmg1" "trailer"       || okJ=1
check_refused "$dmg2" "checksum"      || okJ=1
check_refused "$dmg3" "unknown flags" || okJ=1
check_refused "$dmg4" "offset+size overflows (offset 2^63-1)" || okJ=1
check_refused "$dmg5" "offset+size overflows (size 2^63-1)"   || okJ=1
if [ "$okJ" -eq 0 ]; then echo "PASS  J:corrupt payload    (exit 2, says so, never opens a prompt)"
else echo "FAIL  J:corrupt payload falls through to the CLI"; fail=1; fi

# K: THE MIRROR, and it matters as much as J. A file that carries NO evidence of
#    being packed -- no mark in its middle and no magic in its tail -- is a bare
#    stub, and being the CLI is then exactly right: that is the whole reason one
#    binary can be both. A refusal that swallowed this case would have broken
#    `phosphor` itself.
#
#    THE SECOND SHAPE USED TO BE "a packed file truncated past its magic", AND
#    THAT EXPECTATION WAS THE DEFECT. A truncated application is a damaged
#    application, not a bare stub; it is refused in L below, and this letter now
#    holds two files that genuinely carry no program: the stub as built, and the
#    stub with trailing bytes that are not a trailer -- the shape a resource
#    appender or an installer footer leaves behind.
stubjunk="$hidir/stub_plus_junk"
cat "$exe" > "$stubjunk"
printf 'not a trailer, just some bytes riding along' >> "$stubjunk"
chmod +x "$stubjunk"

okK=0
check_is_cli() {  # path what
  local out code
  if out="$("$1" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  if [ "$code" -eq 0 ] && echo "$out" | grep -q REPL; then return 0; fi
  echo "        $2: exit $code, said '$out'"
  return 1
}
check_is_cli "$exe"      "the stub itself"                             || okK=1
check_is_cli "$stubjunk" "the stub with non-trailer bytes appended"    || okK=1
if [ "$okK" -eq 0 ]; then echo "PASS  K:no magic is the CLI (a bare stub still opens the REPL)"
else echo "FAIL  K:a file with no trailer magic no longer behaves as the CLI"; fail=1; fi

# L: A TRUNCATED PACKED APPLICATION IS A DAMAGED APPLICATION, NOT A BARE STUB.
#    J covers every corruption that leaves the TAIL intact, because the tail was
#    the only place a file said "I am a packed application". Truncation -- an
#    interrupted copy or download, a partial write, an antivirus that cuts a file
#    short, and the commonest corruption there is -- removes exactly those bytes,
#    so the reader found no magic, answered "bare stub" and RunCommandLine opened
#    the REPL with exit 0: a damaged application handing a user a BASIC prompt
#    that runs whatever is typed into it, which is word for word what J exists to
#    refuse. The stub now carries a compiled-in mark in its MIDDLE, where
#    truncation cannot reach, holding the length the packer finished with.
#
#    Each shape asserts its own REASON, not just "corrupt": a refusal that fired
#    for the wrong branch would pass a message-blind check while proving nothing.
trunc4="$hidir/trunc4"; trunc1="$hidir/trunc1"; nomagic="$hidir/nomagic"
head -c $((sizeA - 4)) "$plainA" > "$trunc4"
head -c $((sizeA - 1)) "$plainA" > "$trunc1"
# The magic overwritten IN PLACE: the same length, so only the mark can tell.
head -c $((sizeA - 8)) "$plainA" > "$nomagic"; printf 'XXXXXXXX' >> "$nomagic"
chmod +x "$trunc4" "$trunc1" "$nomagic"
sign_again "$nomagic"      # a truncated Mach-O cannot be signed

okL=0
check_refused_because() {  # path what needle
  local out code
  if out="$("$1" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  # [[ ]] rather than `echo | grep -q`: grep -q exits at its first match and
  # SIGPIPEs what feeds it, which under `pipefail` reads non-zero even when it
  # matched -- a trap this project has already paid for twice.
  if [ "$code" -eq 2 ] && [[ "$out" == *corrupt* ]] && [[ "$out" == *"$3"* ]] \
     && [[ "$out" != *REPL* ]]; then
    return 0
  fi
  echo "        $2: exit $code, said '$out'"
  return 1
}
check_truncated() {  # path what
  local out code
  if [ "$(uname -s)" != Darwin ]; then check_refused_because "$1" "$2" truncated; return; fi
  # macOS never starts it: SIGKILL (137), and no prompt either.
  if out="$("$1" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  if [ "$code" -eq 137 ] && [[ "$out" != *REPL* ]]; then return 0; fi
  echo "        $2: exit $code, said '$out'"
  return 1
}
check_truncated "$trunc4"  "truncated by 4" || okL=1
check_truncated "$trunc1"  "truncated by 1" || okL=1
check_refused_because "$nomagic" "magic overwritten in place" overwritten || okL=1

# AND THE MIRROR OF L, or the length check would be free to refuse everything: an
# intact packed application must still run after being copied somewhere else,
# byte-exact against the same golden as A-D.
movedapp="$hidir/moved_app"; outL="$hidir/L.actual"
cp "$packed" "$movedapp"; chmod +x "$movedapp"
if "$movedapp" < /dev/null > "$outL"; then mcode=0; else mcode=$?; fi
if [ "$mcode" -eq 0 ] && cmp -s "$outL" "$cmpto"; then
  echo "PASS  L:packed, moved  ($(wc -c <"$outL") bytes match golden)"
else
  echo "        an intact packed app, copied elsewhere: exit $mcode"; okL=1
fi
if [ "$okL" -eq 0 ]; then echo "PASS  L:truncated payload  (exit 2, says truncated, never opens a prompt)"
else echo "FAIL  L:a truncated packed application falls through to the CLI"; fail=1; fi

# M: `--sandbox ""` MUST REFUSE, exactly as `--sandbox "   "` already did.
#    '' is the encoding for "no sandbox was asked for" AND what an operator hands
#    over when they write `phosphor --sandbox "$RUNDIR" untrusted.bas` with RUNDIR
#    unset. BindSandbox used the VALUE to decide whether the flag had been given,
#    so the empty argument ran the script COMPLETELY UNCONFINED, silently, exit 0
#    -- the outcome that routine's own comment says it exists to prevent -- while
#    the whitespace spelling of the same intent was correctly refused.
sbxdir="$hidir/sandbox_arg"
mkdir -p "$sbxdir/cage"
# No backslash anywhere in this heredoc, and none possible: a backslash in a .bas
# literal is an escape, and a heredoc would mangle it on the way in besides.
cat > "$sbxdir/escape.bas" <<'EOF'
println "sandboxroot=[" + sandboxroot$() + "]"
n = file_writealltext("escaped_outside.txt", "ESCAPED")
println "write outside -> " + str$(n)
EOF
sbxescaped="$sbxdir/escaped_outside.txt"

# The answers come back in GLOBALS, and the call is never wrapped in a command
# substitution: `m=$(sbx_run ...)` would run the function in a SUBSHELL, so the
# exit code it recorded would be thrown away with that subshell and `set -u`
# would abort on the next read. Measured on the Linux VM, where it did.
sbxout=''; sbxcode=0
sbx_run() {  # args... -> $sbxout and $sbxcode
  if sbxout="$(cd "$sbxdir" && "$exe" "$@" < /dev/null 2>&1)"; then sbxcode=0; else sbxcode=$?; fi
}

okM=0
rm -f "$sbxescaped"
sbx_run --sandbox "" escape.bas
# TWO SPACES before the dash: the root printed back is the empty string, which is
# the case under test. A shell that dropped the empty argument would leave the
# .bas name there instead, and the refusal would be right for the wrong reason.
if [ "$sbxcode" -eq 2 ] && [[ "$sbxout" == *"cannot establish the sandbox root  --"* ]] \
   && [[ "$sbxout" != *sandboxroot=* ]] && [ ! -e "$sbxescaped" ]; then :; else
  echo "        --sandbox \"\": exit $sbxcode, said '$sbxout'"; okM=1
fi

# The whitespace spelling, which was right all along and must stay right.
rm -f "$sbxescaped"
sbx_run --sandbox "   " escape.bas
if [ "$sbxcode" -eq 2 ] && [[ "$sbxout" == *"cannot establish the sandbox root"* ]] \
   && [ ! -e "$sbxescaped" ]; then :; else
  echo "        --sandbox \"   \": exit $sbxcode, said '$sbxout'"; okM=1
fi

# AND THE DOCUMENTED DEFAULT MUST NOT MOVE. No --sandbox is no sandbox: the
# script runs unconfined and the write succeeds. A guard that refused this would
# have broken `phosphor` itself, exactly as a refusal in K would have.
rm -f "$sbxescaped"
sbx_run escape.bas
if [ "$sbxcode" -eq 0 ] && [[ "$sbxout" == *"sandboxroot=[]"* ]] \
   && [[ "$sbxout" == *"write outside -> 1"* ]] && [ -e "$sbxescaped" ]; then :; else
  echo "        no --sandbox: exit $sbxcode, said '$sbxout'"; okM=1
fi

# And a real root still confines rather than refuses: the run succeeds, the write
# outside it does not.
rm -f "$sbxescaped"
sbx_run --sandbox cage escape.bas
if [ "$sbxcode" -eq 0 ] && [[ "$sbxout" == *cage* ]] \
   && [[ "$sbxout" == *"write outside -> 0"* ]] && [ ! -e "$sbxescaped" ]; then :; else
  echo "        --sandbox cage: exit $sbxcode, said '$sbxout'"; okM=1
fi

if [ "$okM" -eq 0 ]; then echo 'PASS  M:--sandbox "" refused (empty argument never runs unconfined)'
else echo 'FAIL  M:--sandbox argument handling'; fail=1; fi

# N. `--out ""` MUST REFUSE, for the same reason M does and one `else if` down
#    the same argument loop. TConsoleHost.Create guards with `if AOutPath <> ''`,
#    so '' encodes "no --out was asked for" as well as what `--out "$LOG"` hands
#    over with LOG unset: the flag VANISHED and the program's output went to the
#    terminal at exit 0 with nothing said -- while `--out "   "` was refused on
#    Windows and honoured on Linux. Three answers to one intent.
outdir="$hidir/out_arg"
mkdir -p "$outdir/cage"
cat > "$outdir/job.bas" <<'EOF'
println "SECRET-OUTPUT"
EOF
outreal="$outdir/real.txt"

# Globals again, and never a command substitution around the call -- see sbx_run
# above for the subshell that ate an exit code on the Linux VM.
outout=''; outcode=0
out_run() {  # args... -> $outout and $outcode
  if outout="$(cd "$outdir" && "$exe" "$@" < /dev/null 2>&1)"; then outcode=0; else outcode=$?; fi
}

okN=0
rm -f "$outreal"
out_run --out "" job.bas
if [ "$outcode" -eq 2 ] && [[ "$outout" == *"--out needs a path"* ]] \
   && [[ "$outout" != *SECRET-OUTPUT* ]] && [ ! -e "$outreal" ]; then :; else
  echo "        --out \"\": exit $outcode, said '$outout'"; okN=1
fi

# ...and with a sandbox bound too, which is where it was worst: the operator had
# asked for confinement AND for a log, and got a wide-open terminal instead.
out_run --sandbox cage --out "" job.bas
if [ "$outcode" -eq 2 ] && [[ "$outout" == *"--out needs a path"* ]] \
   && [[ "$outout" != *SECRET-OUTPUT* ]]; then :; else
  echo "        --sandbox cage --out \"\": exit $outcode, said '$outout'"; okN=1
fi

# AND THE DOCUMENTED DEFAULT MUST NOT MOVE. No --out is stdout.
out_run job.bas
if [ "$outcode" -eq 0 ] && [[ "$outout" == *SECRET-OUTPUT* ]]; then :; else
  echo "        no --out: exit $outcode, said '$outout'"; okN=1
fi

# And a real path still redirects rather than being refused: the file is written
# and nothing reaches the terminal. A guard that refused this would have broken
# block A, which is what block A is there to catch.
rm -f "$outreal"
out_run --out real.txt job.bas
# Read the file rather than `... | grep -q`: CLAUDE.md records grep -q SIGPIPEing
# its upstream and reading non-zero even when it matched.
if [ "$outcode" -eq 0 ] && [[ "$outout" != *SECRET-OUTPUT* ]] && [ -e "$outreal" ] \
   && [[ "$(cat "$outreal")" == *SECRET-OUTPUT* ]]; then :; else
  echo "        --out real.txt: exit $outcode, said '$outout'"; okN=1
fi

# The sentence the empty case now gives is the one --out-with-nothing-after-it
# already gave. Pinned so the two cannot drift apart.
out_run --out
if [ "$outcode" -eq 2 ] && [[ "$outout" == *"--out needs a path"* ]]; then :; else
  echo "        --out with no value: exit $outcode, said '$outout'"; okN=1
fi

if [ "$okN" -eq 0 ]; then echo 'PASS  N:--out "" refused    (empty argument never silently unredirects)'
else echo 'FAIL  N:--out argument handling'; fail=1; fi

# O: A SOURCE FILE IS NOT BYTECODE BECAUSE ITS FIRST THREE LETTERS ARE PBC.
#    IsBytecode read three bytes and answered on 'P','B','C' alone, so every .bas
#    whose first line begins with an uppercase identifier starting PBC -- PBCount,
#    PBCmax, PBC$ -- was handed to the bytecode reader and refused with
#    "unsupported .pbc format version 111": the code point of the fourth SOURCE
#    character reported as a format version, which says nothing about what is
#    wrong. `pack` lost its own helpful refusal at the same door, and
#    phosphortest, which never sniffs, ran the very same file -- two shipped
#    hosts disagreeing about one file.
#
#    The real header is the magic PLUS a version byte, and no text file carries a
#    control character there. "A control character" alone is not the whole rule
#    either: TAB, LF and CR are 9, 10 and 13, and `PBC<TAB>= 3` and a line that is
#    just `PBC` are both SOURCE TEXT the sniffer must not claim. Shapes 3 and 4
#    are those two, and here shape 4's fourth byte is LF where on Windows it is
#    CR -- the same file asks a different half of the rule on each OS, which is
#    the honest thing about it.
#
#    Shape 4 stopped being a valid PROGRAM on 2026-09-11: a name on a line of its
#    own is a call with the parentheses left off, and the compiler refuses it
#    instead of reading a variable and discarding it. That takes nothing away
#    from the shape -- its fourth byte is still the newline, which is the whole
#    question here -- so what it asserts changed rather than what it is. A
#    diagnostic naming the line is something only the COMPILER can produce, so it
#    is proof the file went to the compiler and not to the bytecode reader,
#    exactly as `count is 3` was for shape 1.
#
#    Shapes 5 to 7 are the MIRROR and matter as much: a genuine .pbc must still be
#    recognised as one, or a sniff that answered "source" to everything would pass
#    1 to 4 and break running and packing bytecode entirely.
sniffdir="$hidir/sniff"
mkdir -p "$sniffdir"
okO=0

printf '%s\n' 'PBCount = 3' 'println "count is " + str$(PBCount)' > "$sniffdir/pbcount.bas"
printf '%s\n' 'PBC$ = "hello there"' 'println PBC$'               > "$sniffdir/pbcdollar.bas"
printf 'PBC\t= 3\n%s\n' 'println "tabbed is " + str$(PBC)'        > "$sniffdir/pbctab.bas"
printf '%s\n' 'PBC' 'println "a bare pbc line"'                   > "$sniffdir/pbcbare.bas"

check_sniff_runs() {  # shape path want
  local out code
  if out="$("$exe" "$2" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  # 'format version' is the tell of the old defect, so it is asserted ABSENT: a
  # refusal for the right reason and one for this reason are not the same. [[ ]]
  # rather than `echo | grep -q`, which SIGPIPEs its upstream under pipefail.
  if [ "$code" -eq 0 ] && [[ "$out" == *"$3"* ]] && [[ "$out" != *"format version"* ]]; then
    return 0
  fi
  echo "        $1: exit $code, said '$out'"
  return 1
}

check_sniff_compiled() {  # shape path want -- the same question for a file the
  # COMPILER refuses: the refusal has to be the compiler's, naming the source
  # line, and never a format version.
  local out code
  if out="$("$exe" "$2" < /dev/null 2>&1)"; then code=0; else code=$?; fi
  if [ "$code" -ne 0 ] && [[ "$out" == *"$3"* ]] && [[ "$out" != *"format version"* ]]; then
    return 0
  fi
  echo "        $1: exit $code, said '$out'"
  return 1
}
check_sniff_runs 'PBCount = 3'      "$sniffdir/pbcount.bas"   'count is 3'      || okO=1
check_sniff_runs 'PBC$ = "..."'     "$sniffdir/pbcdollar.bas" 'hello there'     || okO=1
check_sniff_runs 'PBC<TAB>= 3'      "$sniffdir/pbctab.bas"    'tabbed is 3'     || okO=1
check_sniff_compiled 'a bare PBC line' "$sniffdir/pbcbare.bas" \
                     "'pbc' on its own does nothing" || okO=1

# 5: `pack` must give its OWN refusal for source, the one F already pins, and not
#    a version number -- IsBytecode answering True took that branch away.
if o5="$("$exe" pack "$sniffdir/pbcount.bas" "$sniffdir/never" 2>&1)"; then o5code=0; else o5code=$?; fi
if [ "$o5code" -eq 2 ] && [[ "$o5" == *"not a .pbc"* ]] && [[ "$o5" != *"format version"* ]]; then :; else
  echo "        pack of PBC-prefixed source: exit $o5code, said '$o5'"; okO=1
fi

# 6/7: THE MIRROR. The same program COMPILED is bytecode, and must still be read
#      as bytecode -- run directly, and packed into a standalone executable.
"$exe" compile "$sniffdir/pbcount.bas" "$sniffdir/pbcount.pbc"
check_sniff_runs 'the .pbc compiled from it' "$sniffdir/pbcount.pbc" 'count is 3' || okO=1

"$exe" pack "$sniffdir/pbcount.pbc" "$sniffdir/pbcount_packed"
chmod +x "$sniffdir/pbcount_packed"
if o7="$("$sniffdir/pbcount_packed" < /dev/null 2>&1)"; then o7code=0; else o7code=$?; fi
if [ "$o7code" -eq 0 ] && [[ "$o7" == *"count is 3"* ]]; then :; else
  echo "        the packed .pbc: exit $o7code, said '$o7'"; okO=1
fi

if [ "$okO" -eq 0 ]; then echo 'PASS  O:PBC-prefixed source (read as the source it is, and a real .pbc still as bytecode)'
else echo 'FAIL  O:a source file whose first line starts PBC is taken for bytecode'; fail=1; fi

# P: A BREAKPOINT REPORTS, AT EVERY DOOR, AND NEVER ONTO STDOUT.
#    `breakpoint` is the only debugging statement this language has, and the
#    engine has always offered a seam for it that this host left nil. The
#    documented "reports a frame to the host debugger" reported to nobody: the
#    program below printed `bp-stdout-marker` and not one further byte, on stdout
#    or anywhere else. It now writes one line per fired breakpoint to STDERR.
#
#    THREE DOORS, BECAUSE THE HOST BUILDS AN ENGINE AT THREE OF THEM -- RunFile,
#    RunEmbedded (a packed application) and Repl -- and scripts/check-seams.py
#    asks its question once per FILE. A single assignment anywhere in phosphor.lpr
#    turns that gate green while two doors stay silent, so the gate cannot be the
#    proof that the seam is wired; this block is. They are checked separately
#    because their reports differ on purpose: a file run names the file, and a
#    packed application has no source path to name, exactly as their two error
#    diagnostics already differ.
#
#    STDERR AND NOT STDOUT IS THE LOAD-BEARING HALF. Every byte-exact golden in
#    this tree is a comparison of stdout, so a debugger that wrote there would
#    corrupt all of them at once -- which is why stdout is compared EXACTLY here
#    rather than searched, and why `--out` is asked as its own shape: it redirects
#    the PROGRAM's output to a file, and a host that reported a frame through the
#    output seam instead of stderr would put the frame in that file and still look
#    right on a terminal.
#
#    The frame ends in a bare LF on BOTH systems. The host writes the handle
#    directly instead of using Writeln, which would end the line CRLF on Windows
#    and LF here -- one stream, one spelling, so this block and its PowerShell
#    twin can ask for the same bytes.
bpdir="$hidir/breakpoint"
mkdir -p "$bpdir"
okP=0
printf '%s\n' 'trace 1' 'x = 5' 'breakpoint "checkpoint", x, "five"' 'trace 0' \
              'breakpoint "after trace off", x' 'println "bp-stdout-marker"' > "$bpdir/bp.bas"
printf '%s\n' 'trace 1' 'breakpoint "repl frame", 7' 'println "repl-done"' > "$bpdir/repl.in"
printf 'bp-stdout-marker\n' > "$bpdir/want.out"

# The operand list is the assertion that matters: `[1]=5` is the NUMBER five and
# `[2]="five"` is the TEXT, which is the one thing ValToStr alone cannot say -- it
# renders a vkString as bare text, so an unquoted renderer prints 5 for both
# `breakpoint "m", 5` and `breakpoint "m", "5"`. The pattern is QUOTED inside
# [[ ]], which makes its brackets literal rather than a bracket expression.
bpframe='breakpoint: checkpoint [1]=5 [2]="five"'

# P1: the FILE door. The frame names the file and the LINE the breakpoint is on,
# and `trace 0` still silences the one below it -- the seam fires only while
# tracing is on, and wiring it must not have changed that.
if "$exe" "$bpdir/bp.bas" < /dev/null > "$bpdir/p1.out" 2> "$bpdir/p1.err"; then p1code=0; else p1code=$?; fi
p1err="$(cat "$bpdir/p1.err")"
if [ "$p1code" -eq 0 ] && [[ "$p1err" == *"$bpframe"* ]] && [[ "$p1err" == *"bp.bas:3:"* ]] \
   && [[ "$p1err" != *"after trace off"* ]] && cmp -s "$bpdir/p1.out" "$bpdir/want.out"; then :; else
  echo "        file door: exit $p1code, stderr '$p1err'"; okP=1
fi

# P2: the PACKED door. A packed application has no source path, so the frame
# carries a bare line number -- the same shape its error diagnostic uses.
"$exe" compile "$bpdir/bp.bas" "$bpdir/bp.pbc"
"$exe" pack "$bpdir/bp.pbc" "$bpdir/bp_packed"
chmod +x "$bpdir/bp_packed"
if "$bpdir/bp_packed" < /dev/null > "$bpdir/p2.out" 2> "$bpdir/p2.err"; then p2code=0; else p2code=$?; fi
p2err="$(cat "$bpdir/p2.err")"
if [ "$p2code" -eq 0 ] && [[ "$p2err" == *"phosphor: 3: $bpframe"* ]] \
   && [[ "$p2err" != *"bp.bas"* ]] && cmp -s "$bpdir/p2.out" "$bpdir/want.out"; then :; else
  echo "        packed door: exit $p2code, stderr '$p2err'"; okP=1
fi

# P3: the REPL door. Also the one place `trace 1` PERSISTS: the VM resets FTrace
# in Run and not in RunFrom, which is what a typed line goes through -- so tracing
# switched on at one prompt is still on at the next, and the frame from line 2
# proves both the seam and that carry-over.
if "$exe" < "$bpdir/repl.in" > "$bpdir/p3.out" 2> "$bpdir/p3.err"; then p3code=0; else p3code=$?; fi
p3err="$(cat "$bpdir/p3.err")"
if [ "$p3code" -eq 0 ] && [[ "$p3err" == *'phosphor: 2: breakpoint: repl frame [1]=7'* ]] \
   && [[ "$(cat "$bpdir/p3.out")" == *"repl-done"* ]]; then :; else
  echo "        repl door: exit $p3code, stderr '$p3err'"; okP=1
fi

# P4: --out. The program's output goes to the file; the frame does NOT. A host
# that reported through the OUTPUT seam rather than stderr would pass P1 on a
# terminal and fail here, which is the whole reason this shape is asked.
if "$exe" run "$bpdir/bp.bas" --out "$bpdir/p4.out" < /dev/null 2> "$bpdir/p4.err"; then p4code=0; else p4code=$?; fi
p4err="$(cat "$bpdir/p4.err")"
if [ "$p4code" -eq 0 ] && [[ "$p4err" == *"$bpframe"* ]] \
   && cmp -s "$bpdir/p4.out" "$bpdir/want.out"; then :; else
  echo "        --out door: exit $p4code, stderr '$p4err'"; okP=1
fi

# P5: THE CEILINGS. The operand COUNT and every operand's LENGTH come from the
# program being debugged, and the seam fires inside one VM instruction -- so none
# of MaxSteps, TimeoutMs or MaxOutputBytes is tested while this line is being
# built. Unbounded, one `breakpoint` with 8000 operands of a 10 000-byte string
# cost 65 011 ms and wrote 80 079 047 bytes of stderr from a 32 KB source; the
# host now caps the message, each operand and the whole line. Asserted here and
# not left to check-budget.py's exemption, because an exemption is a sentence and
# this is a measurement: delete a ceiling and this block fails.
#
# DERIVED, NOT READ OFF A RUN: an operand of exactly BP_MAX_OPERAND_BYTES (256)
# is AT the ceiling and must come through untouched -- a guard that refuses
# something legitimate is the failure mode this half exists for -- 5000 bytes
# must be cut AND declare its true length, and however many operands the line
# shows, shown + dropped must be exactly what the program passed.
# Five frames. Nothing in the fixture is a literal backslash or a literal
# non-ASCII byte: both are built at RUNTIME with string$, so the lexer never sees
# them and the .bas escape rules cannot change what is being tested.
# BASH ONLY -- NO awk, NO seq. This file used no external text tool before this
# block and must not gain one: how an awk handles \ooo and a lone backslash
# differs between gawk, mawk and busybox, and this block's whole job is to
# compare exact bytes on two machines that have to agree.
bprep() {   # bprep <count> <string> -> that string repeated <count> times
  local n="$1" c="$2" s='' i
  for ((i = 0; i < n; i++)); do s="$s$c"; done
  printf '%s' "$s"
}
manyops="c\$$(bprep 299 ', c$')"
printf '%s\n' 'trace 1' 'a$ = string$(5000, 65)' 'b$ = string$(256, 66)' \
              'breakpoint "cap", a$, b$' 'm$ = string$(5000, 68)' \
              'breakpoint m$, 1' 'u$ = "x" + string$(128, 233)' \
              'breakpoint "utf", u$' 's$ = string$(300, 92)' \
              'breakpoint "esc", s$' 'c$ = string$(256, 67)' \
              "breakpoint \"many\", $manyops" 'println "bp-cap-marker"' > "$bpdir/bpcap.bas"
printf 'bp-cap-marker\n' > "$bpdir/want-cap.out"
if "$exe" "$bpdir/bpcap.bas" < /dev/null > "$bpdir/p5.out" 2> "$bpdir/p5.err"; then p5code=0; else p5code=$?; fi
p5frames=$(wc -l < "$bpdir/p5.err")
p5cap=$(sed -n '1p' "$bpdir/p5.err")
p5msg=$(sed -n '2p' "$bpdir/p5.err")
p5utf=$(sed -n '3p' "$bpdir/p5.err")
p5esc=$(sed -n '4p' "$bpdir/p5.err")
p5many=$(sed -n '5p' "$bpdir/p5.err")
# GREP'S "NO MATCH" IS AN EXIT CODE, AND THIS FILE RUNS UNDER set -e -o pipefail.
# An empty stderr -- exactly what the defect being guarded looks like -- gives
# grep nothing to match, which failed the pipeline and killed the script between
# P4 and the verdict: no "ceilings:" line, no FAIL, no exit "$fail". Measured,
# not feared: it happened on the first run of the mutation that deletes the seam.
p5shown=$( { printf '%s' "$p5many" | grep -o ' \[[0-9][0-9]*\]=' || true; } | wc -l )
p5drop=$(printf '%s' "$p5many" | sed -n 's/.*\.\.\.(\([0-9][0-9]*\) more)$/\1/p')
# THE THREE TAILS, DERIVED AND COMPARED WHOLE rather than counted, because the
# fixture's own path carries backslashes and capital Ds of its own.
#   u$ is 'x' plus 128 two-byte characters = 257 bytes, so the cut at 256 falls
#   BETWEEN the two bytes of the 128th: that character goes whole and 'x' plus
#   127 of them, 255 bytes, survives. A byte-blind cut would end on a lone lead
#   byte, which no length check would notice.
#   s$ is 300 backslashes, capped to 256 BEFORE escaping, each escaping to two:
#   512. Capping AFTER escaping would leave 256, and is the shape that can also
#   split a backslash from the character it escapes.
p5e2=$(printf '\303\251')   # the two bytes of one two-byte character
p5wantutf="breakpoint: utf [1]=\"x$(bprep 127 "$p5e2")\"...(257 bytes)"
p5wantesc="breakpoint: esc [1]=\"$(bprep 512 '\')\"...(300 bytes)"
p5wantmsg="breakpoint: $(bprep 1024 'D')...(5000 bytes) [1]=1"
p5why=''
p5err="$(cat "$bpdir/p5.err")"
if   [ "$p5code" -ne 0 ];                        then p5why="exit $p5code"
elif [ "$p5frames" -ne 5 ];                      then p5why="$p5frames frames, wanted 5 (a cut must not split a line)"
elif [[ "$p5cap" != *'...(5000 bytes)'* ]];      then p5why='a 5000-byte operand did not declare its true length'
elif [[ "$p5err" == *'...(256 bytes)'* ]];       then p5why='an operand AT the ceiling was cut; the guard refuses something legitimate'
elif [ "$(printf '%s' "$p5cap" | wc -c)" -gt 1200 ]; then p5why="the 5000-byte operand still cost $(printf '%s' "$p5cap" | wc -c) bytes of line"
elif [[ "$p5msg" != *"$p5wantmsg" ]];            then p5why='a 5000-byte MESSAGE was not capped to 1024 and declared'
elif [[ "$p5utf" != *"$p5wantutf" ]];            then p5why='the operand cut did not land on a character boundary'
elif [[ "$p5esc" != *"$p5wantesc" ]];            then p5why='the operand cut landed after escaping, not before (or did not declare its length)'
elif [ "$(printf '%s' "$p5many" | wc -c)" -gt 9500 ]; then p5why="300 operands cost $(printf '%s' "$p5many" | wc -c) bytes of line"
elif [ -z "$p5drop" ];                           then p5why='the operands left out of the line were not declared'
elif [ $((p5shown + p5drop)) -ne 300 ];          then p5why="shown $p5shown + dropped $p5drop is not the 300 passed"
elif ! cmp -s "$bpdir/p5.out" "$bpdir/want-cap.out"; then p5why='stdout is not byte-exact'
fi
if [ -n "$p5why" ]; then echo "        ceilings: $p5why"; okP=1; fi

if [ "$okP" -eq 0 ]; then echo 'PASS  P:breakpoint reports (all three doors, on stderr, stdout byte-exact, bounded)'
else echo 'FAIL  P:a breakpoint reports to nobody, reports onto stdout, or reports without a ceiling'; fail=1; fi

# --- Q: `phosphor debug` -------------------------------------------------------
# A debugger is a seam that MAY BLOCK, and blocking on a read means blocking on
# somebody typing. Three things are asserted here and the third is the point:
#   1. with no terminal it must not wait -- the REPL trap wearing another hat
#   2. a scripted session steps, names the frame, and names the variables
#   3. THE PROGRAM'S OWN STDOUT IS BYTE-IDENTICAL WITH THE DEBUGGER ATTACHED.
#      That is what "the debugger must be invisible to the program" means where a
#      person can see it, and it is the assertion that breaks first if it stops
#      being true.
okQ=0
dbgdir="$(mktemp -d)"
trap 'code=$?; rm -rf "$dbgdir"; runner_ended $code' EXIT
printf '%s\n' 'total = 0' 'function dobro(n) local r' '  r = n * 2' '  return r' 'endfunction' 'for i = 1 to 3' '  total = total + dobro(i)' 'next' 'println "total="; total' > "$dbgdir/q.bas"

# 1. no terminal: runs to completion, says why once, exit 0
# stdout to a FILE, not a variable: `$(...)` strips trailing newlines, so a
# variable compared against a file differs by exactly the last byte -- which is
# what the first version of this did, and Linux caught it while the PowerShell
# twin (which reads both sides as bytes) did not.
if "$exe" debug "$dbgdir/q.bas" < /dev/null > "$dbgdir/q1.out" 2>"$dbgdir/q1.err"; then qcode=0; else qcode=$?; fi
q1err="$(cat "$dbgdir/q1.err")"
if [ "$qcode" -ne 0 ]; then echo "        no-terminal: exit $qcode"; okQ=1; fi
if [[ "$q1err" != *'not a terminal'* ]]; then echo '        no-terminal: did not say why it continued'; okQ=1; fi

# 2. a scripted session: step twice into the function, ask where and what
printf 's\ns\ns\ns\ns\nw\nv\nc\n' > "$dbgdir/cmds"
"$exe" debug "$dbgdir/q.bas" < "$dbgdir/cmds" > "$dbgdir/q2.out" 2>"$dbgdir/q2.err"
q2err="$(cat "$dbgdir/q2.err")"
if [[ "$q2err" != *'dobro()'* ]];  then echo '        session: the call stack never named the function'; okQ=1; fi
if [[ "$q2err" != *'depth 1'* ]];  then echo '        session: never stepped into the call'; okQ=1; fi
if [[ "$q2err" != *'n  '* ]];      then echo '        session: locals were not listed by name'; okQ=1; fi

# 3. THE DEBUGGER IS INVISIBLE TO THE PROGRAM: same stdout, attached or not.
"$exe" "$dbgdir/q.bas" < /dev/null > "$dbgdir/plain.out" 2>/dev/null
if ! cmp -s "$dbgdir/q2.out" "$dbgdir/plain.out"; then
  echo '        invisible: stdout differs with the debugger attached'; okQ=1; fi
if ! cmp -s "$dbgdir/q1.out" "$dbgdir/plain.out"; then
  echo '        invisible: stdout differs with the debugger attached but silent'; okQ=1; fi

# 4. --break stops where it was asked and nowhere else. Line 9 is outside the
#    loop, so once; line 7 is inside it, so once per iteration -- which is what a
#    breakpoint in a loop is for, and the first version of this asserted 1 for it.
printf 'w\nc\n' > "$dbgdir/cmds2"
"$exe" debug --break 9 "$dbgdir/q.bas" < "$dbgdir/cmds2" > /dev/null 2>"$dbgdir/q4.err"
q4="$(grep -c -- '-- breakpoint at' "$dbgdir/q4.err" || true)"
if [ "$q4" -ne 1 ]; then echo "        --break 9: stopped $q4 times, wanted 1"; okQ=1; fi
if grep -q -- '-- entry at' "$dbgdir/q4.err"; then
  echo '        --break: still stopped at entry, which the flag replaces'; okQ=1; fi
printf 'c\nc\nc\n' > "$dbgdir/cmds3"
"$exe" debug --break 7 "$dbgdir/q.bas" < "$dbgdir/cmds3" > /dev/null 2>"$dbgdir/q4b.err"
q4b="$(grep -c -- '-- breakpoint at' "$dbgdir/q4b.err" || true)"
if [ "$q4b" -ne 3 ]; then echo "        --break 7: stopped $q4b times in a 3-pass loop, wanted 3"; okQ=1; fi

# 5. bytecode is refused with the reason, not run half-blind
"$exe" compile "$dbgdir/q.bas" "$dbgdir/q.pbc" > /dev/null 2>&1
if "$exe" debug "$dbgdir/q.pbc" < /dev/null > /dev/null 2>"$dbgdir/q5.err"; then
  echo '        pbc: accepted a file that carries no names'; okQ=1; fi
if [[ "$(cat "$dbgdir/q5.err")" != *'no source and no variable names'* ]]; then
  echo '        pbc: refused without saying why'; okQ=1; fi

# 6. NAMES ARE SHOWN AS THE SCRIPT SPELLED THEM (ledger r3). The same program
#    written in mixed case, the same session. Every check is CASE-SENSITIVE and
#    anchored at a line start: the source echo repeats `Dobro(I)` and an indented
#    `  Total =`, so only the frame label can say `Dobro()` and only the variable
#    list can begin a line with three spaces and a name.
printf '%s\n' 'Total = 0' 'function Dobro(N) local R' '  R = N * 2' '  return R' 'endfunction' 'for I = 1 to 3' '  Total = Total + Dobro(I)' 'next' 'println "total="; Total' > "$dbgdir/q6.bas"
"$exe" debug "$dbgdir/q6.bas" < "$dbgdir/cmds" > /dev/null 2>"$dbgdir/q6.err"
if ! grep -q -F 'locals of Dobro()' "$dbgdir/q6.err"; then echo '        spelling: the frame was not named Dobro()'; okQ=1; fi
if grep -q -F 'dobro()' "$dbgdir/q6.err"; then echo '        spelling: a frame was named by the fold, dobro()'; okQ=1; fi
if ! grep -q -E '^   N +[^ ]' "$dbgdir/q6.err"; then echo '        spelling: the parameter was not listed as N'; okQ=1; fi
if ! grep -q -E '^   Total +[^ ]' "$dbgdir/q6.err"; then echo '        spelling: the global was not listed as Total'; okQ=1; fi
if grep -q -E '^   (n|total) +[^ ]' "$dbgdir/q6.err"; then echo '        spelling: a variable was listed by the fold'; okQ=1; fi

# 7. REPEATED FLAGS (round 2 of the adversarial loop, 2026-10-09). A second
#    --break used to REPLACE the first list; lists now accumulate, so line 9 once
#    plus line 7 three times is 1 + 3 = 4 stops. A second --port is refused. And
#    --stop-at-entry is honoured wherever it stands -- it used to lose to a
#    --break written after it -- while both entry flags together contradict
#    each other and are refused.
printf 'c\nc\nc\nc\nc\nc\n' > "$dbgdir/cmds7"
"$exe" debug --break 9 --break 7 "$dbgdir/q.bas" < "$dbgdir/cmds7" > /dev/null 2>"$dbgdir/q7.err"
q7="$(grep -c -- '-- breakpoint at' "$dbgdir/q7.err" || true)"
if [ "$q7" -ne 4 ]; then echo "        --break 9 --break 7: stopped $q7 times, wanted 1 + 3 = 4"; okQ=1; fi
if "$exe" debug --port 1 --port 2 "$dbgdir/q.bas" < /dev/null > /dev/null 2>"$dbgdir/q7b.err"; then q7b=0; else q7b=$?; fi
if [ "$q7b" -ne 2 ] || [[ "$(cat "$dbgdir/q7b.err")" != *'--port is given twice'* ]]; then
  echo "        --port twice: exit $q7b, said '$(cat "$dbgdir/q7b.err")'"; okQ=1; fi
"$exe" debug --stop-at-entry --break 9 "$dbgdir/q.bas" < "$dbgdir/cmds7" > /dev/null 2>"$dbgdir/q7c.err"
q7c="$(grep -c -- '-- breakpoint at' "$dbgdir/q7c.err" || true)"
if ! grep -q -- '-- entry at' "$dbgdir/q7c.err" || [ "$q7c" -ne 1 ]; then
  echo '        --stop-at-entry --break 9: did not stop at entry and once at 9'; okQ=1; fi
if "$exe" debug --stop-at-entry --no-stop-at-entry "$dbgdir/q.bas" < /dev/null > /dev/null 2>"$dbgdir/q7d.err"; then q7d=0; else q7d=$?; fi
if [ "$q7d" -ne 2 ] || [[ "$(cat "$dbgdir/q7d.err")" != *contradict* ]]; then
  echo "        both entry flags: exit $q7d, said '$(cat "$dbgdir/q7d.err")'"; okQ=1; fi

if [ "$okQ" -eq 0 ]; then echo 'PASS  Q:phosphor debug (steps, names frames and variables, invisible to the program)'
else echo 'FAIL  Q:the debugger waits with no terminal, cannot name what it stopped in, or moves the program'; fail=1; fi

tmpdir="$(mktemp -d)"
trap 'code=$?; rm -rf "$tmpdir"; runner_ended $code' EXIT

# --- R: the debug protocol -----------------------------------------------------
# `phosphor debug --port N` speaks docs/debug-protocol.md (PhosphorIDE) over
# loopback. The EDITOR listens and the debuggee connects, which is the direction a
# host implementer gets wrong first, so the test stands in for the editor and
# drives one whole session: initialize, setBreakpoints before launch, a command
# refused in the wrong state, launch, the stop, stackTrace, variables, evaluate
# refused to match its own capability, continue once per loop pass, exited -- and
# that the program's own stdout is untouched by any of it.
okR=0
if ! python3 "$root/tests/debug_protocol_test.py" "$exe" > "$tmpdir/r.out" 2>&1; then
  okR=1
  sed 's/^/        /' "$tmpdir/r.out" | tail -12
fi

# READ FROM THE RUN, NOT WRITTEN DOWN -- see the twin in test.ps1 for why.
tallyR=$(grep -E '^PASS [0-9]+' "$tmpdir/r.out" | tail -1)
[ -n "$tallyR" ] || tallyR='no tally printed'
if [ "$okR" -eq 0 ]; then echo "PASS  R:debug protocol ($tallyR, stdout untouched)"
else echo 'FAIL  R:the debug protocol session did not complete'; fail=1; fi

# S: A DIAGNOSTIC IS UTF-8, WHATEVER THE CONSOLE IS.
#
# The RTL stamps every output text file with the console codepage when it opens
# it (rtl/inc/text.inc:2644), so before 2026-09-18 every Writeln(StdErr, ...) was
# transcoded on the way out -- argv, a path a script named, text sliced from a
# source file, not merely a localised RTL message. On Windows under `chcp 850`
# the e-acute of a missing file left as the single byte 0x82, which is not valid
# UTF-8 at all, and an editor reading the stream and expecting UTF-8 rendered
# whatever its widgetset made of it.
#
# THIS ASSERTS BYTES, because nothing else can. Every byte-exact golden in this
# tree compares the PROGRAM's stdout, which leaves through FileWrite on a handle
# and never touches a Text file -- so the fix and a no-op are indistinguishable
# to all five suites. That is why this block exists and why it hexdumps.
#
# TWO LOCALES, AND THE SECOND IS THE LOAD-BEARING ONE. This block used to run
# once, in whatever locale the invoker happened to have, with a comment saying
# that on Unix it passes before and after the repair because the locale is UTF-8
# on any modern system. That was true of the ambient locale and false of the
# property: the standard text files are LOCALE-stamped here exactly as they are
# codepage-stamped on Windows, so under LC_ALL=C the defect was live on Linux
# too, and the block as written could not fail. A check that cannot fail reports
# nothing about the thing it guards.
#
# LC_ALL=C is this platform's `chcp 850`.
badname="$tmpdir/nao_existe_café.bas"
# THE `if` FORM, for the reason block F states twelve blocks above and which this
# line got wrong anyway: under `set -e` a plain assignment from a command that
# exits non-zero ABORTS THE SCRIPT. `phosphor run <missing>` exits 2, so the first
# Linux run of this block died right here -- silently, after R had printed PASS,
# with no S line at all and an exit code that looked like the block failing.
okS=0
for sloc in "${LANG:-C.UTF-8}" C; do
  # THE `if` FORM, for the reason block F states twelve blocks above and which
  # this line got wrong anyway: under `set -e` a plain assignment from a command
  # that exits non-zero ABORTS THE SCRIPT. `phosphor run <missing>` exits 2, so
  # the first Linux run of this block died right here -- silently, after R had
  # printed PASS, with no S line at all and an exit code that looked like the
  # block failing.
  if LC_ALL="$sloc" "$exe" run "$badname" > "$tmpdir/s.out" 2> "$tmpdir/s.err"
  then scode=0; else scode=$?; fi
  [ "$scode" -eq 2 ] || { echo "        S: under LC_ALL=$sloc expected exit 2, got $scode"; okS=1; }
  # c3 a9 is e-acute in UTF-8. Anything else -- a lone 0x82, a 0xef 0xbf 0xbd
  # replacement, a bare '?' -- means the byte was transcoded or lost.
  if ! grep -q "$(printf 'caf\303\251')" "$tmpdir/s.err"; then
    echo "        S: under LC_ALL=$sloc the accented path did not come back as UTF-8:"
    od -An -tx1 "$tmpdir/s.err" | tail -2 | sed 's/^/        /'
    okS=1
  fi
done
if [ "$okS" -eq 0 ]; then echo 'PASS  S:diagnostics are UTF-8 (an accented path survives stderr in two locales)'
else echo 'FAIL  S:a diagnostic lost or transcoded a byte'; fi

# --- T: THE PROGRAM'S OWN OUTPUT DOES NOT DEPEND ON THE CONSOLE ----------------
#
# The sibling of S, and the half that block was written believing was impossible.
# S fixed the WRITE; this is the READ. Input was not pinned until 2026-09-18, so
# the RTL stamped it with the locale too and a redirected stdin was transcoded
# FROM whatever that locale happened to be, before the program saw a byte of it.
# Measured on Windows, same file in, same binary, stdout to a file:
#
#   chcp 65001 -> 63 61 66 c3 a9               cafe-acute, correct
#   chcp 850   -> 63 61 66 e2 94 9c c2 ae      U+251C U+00AE
#   chcp 437   -> 63 61 66 e2 94 9c e2 8c 90   U+251C U+2310
#
# Two locales here for the same reason block S runs two: C is this platform's
# `chcp 850`, and without it the block cannot fail.
#
# NO GOLDEN CAN SEE THIS. When this was written every byte-exact expectation in the
# tree was ASCII, which is the corpus gap that let the read half sit unnoticed behind
# the write half. examples/hello has an accent since 2026-12-31, in what it writes: it
# reads nothing.
printf 'input a$\nprintln a$\nend\n' > "$tmpdir/cpin.bas"
printf 'caf\303\251\n' > "$tmpdir/cpin.in"
okT=0
seenT=''
for tloc in "${LANG:-C.UTF-8}" C; do
  if LC_ALL="$tloc" "$exe" run "$tmpdir/cpin.bas" < "$tmpdir/cpin.in" \
       > "$tmpdir/t.out" 2> "$tmpdir/t.err"
  then tcode=0; else tcode=$?; fi
  [ "$tcode" -eq 0 ] || { echo "        T: under LC_ALL=$tloc phosphor exited $tcode, not 0"; okT=1; }
  thex=$(od -An -tx1 "$tmpdir/t.out" | tr -s ' ' | tr -d '\n')
  case "$thex" in
    *" c3 a9"*) ;;
    *) echo "        T: under LC_ALL=$tloc the accented input came back as:"
       echo "        $thex"
       okT=1 ;;
  esac
  # AND BOTH LOCALES MUST GIVE THE SAME STREAM, not merely two streams that each
  # contain the pair. That is the property: the program's output is a function of
  # its input and nothing else.
  if [ -z "$seenT" ]; then seenT="$thex"
  elif [ "$seenT" != "$thex" ]; then
    echo "        T: the same program gave different bytes under different locales"
    echo "        $seenT"
    echo "        $thex"
    okT=1
  fi
done
if [ "$okT" -eq 0 ]; then echo "PASS  T:a program's own output is its input, not its locale (two locales)"
else echo 'FAIL  T:the locale reached the program'; fi

# --- U: THE FINAL NAME GETS A FILE ONLY WHEN THE PACK IS FINISHED --------------
#
# See the twin in scripts/test.ps1 for the whole account. In short: `pack` used to
# write the stub, the payload, the trailer and the mark straight into the output
# name, the mark last -- so between the stub landing and the trailer being written
# the file at the user's chosen name was a BARE STUB, which is the CLI by design
# (block K pins that, correctly): a prompt that reads EOF and exits 0. An
# interrupted pack therefore replaced an application with something that runs and
# succeeds having done nothing asked of it. Measured 2026-10-04: 4 of 80 kills
# before the repair, 0 of 80 after on Windows and 0 of 60 here.
#
# THIS BLOCK DOES NOT PIN THAT, and it was measured not to: with the repair
# reverted, all three checks below still pass. They guard what the repair must not
# break. tests/pack_interrupt_probe.py is what distinguishes the builds -- it
# caught the reverted one at 3 of 60 -- and it is deliberately not run from here,
# because killing a 30 ms process at a random offset is a race and a racing
# assertion in a runner is a flake waiting to be switched off.
#
# ONE PLATFORM NOTE. The read-only case below needs the explicit writability check
# in PackFile to hold HERE: rename(2) needs write permission on the DIRECTORY and
# never looks at the target's mode, so without it a chmod-444 application would be
# silently replaced on Linux while Windows refused -- the same command answering
# two different ways.
okU=0
udir="$(mktemp -d)"

# 1. the ordinary rebuild, over a name that already holds an application
cp "$packed" "$udir/rebuild.run"
if "$exe" pack "$pbc" "$udir/rebuild.run" > "$udir/u1.err" 2>&1; then ucode=0; else ucode=$?; fi
if [ "$ucode" -ne 0 ]; then
  echo "        U: a rebuild over an existing application exited $ucode"
  sed 's/^/        /' "$udir/u1.err"
  okU=1
elif ! "$udir/rebuild.run" > "$udir/u1.out" 2>/dev/null; then
  echo "        U: the rebuilt application did not run"
  okU=1
elif ! cmp -s "$udir/u1.out" "$expected"; then
  echo "        U: the rebuilt application is not byte-exact against the golden"
  okU=1
fi

# 2. a target its owner marked read-only is refused, and survives
printf PRECIOUS > "$udir/ro.run"
chmod 444 "$udir/ro.run"
if "$exe" pack "$pbc" "$udir/ro.run" > "$udir/u2.err" 2>&1; then rocode=0; else rocode=$?; fi
rokept=$(cat "$udir/ro.run" 2>/dev/null || true)
chmod 644 "$udir/ro.run" 2>/dev/null || true
if [ "$rocode" -eq 0 ] || [ "$rokept" != 'PRECIOUS' ]; then
  echo "        U: a read-only target: pack exited $rocode, content now '$rokept'"
  sed 's/^/        /' "$udir/u2.err"
  okU=1
fi

# 3. nothing left beside a finished output
ulitter=$(ls "$udir" 2>/dev/null | grep -c 'packing-' || true)
if [ "$ulitter" -ne 0 ]; then
  echo "        U: $ulitter temporary file(s) left beside a finished pack:"
  ls "$udir" | grep 'packing-' | sed 's/^/        /'
  okU=1
fi

# A plain rmdir: it can only succeed on an EMPTY directory, which is deliberate --
# this tree has lost thirteen working copies to a recursive one. It will refuse
# while the files above are there, and that is fine; the directory is a mktemp -d.
rm -f "$udir"/* 2>/dev/null || true
rmdir "$udir" 2>/dev/null || true

if [ "$okU" -eq 0 ]; then echo 'PASS  U:pack writes the final name only when finished (rebuild, read-only, no litter)'
else echo 'FAIL  U:pack left the final name or a temporary in the wrong state'; fi

if [ "$okS" -ne 0 ] || [ "$okT" -ne 0 ] || [ "$okU" -ne 0 ]; then fail=1; fi

# --- V: A CONSOLE MADE AGAIN GETS WHAT THE PROGRAM AND THE HOST WRITE ------------
# Windows only, and said here rather than left out, so the two runners still list
# the same blocks: crt_hideconsole() and crt_showconsole() answer 0 on Linux,
# where there is no console of its own to let go of. scripts/test.ps1 runs
# tests/console_reshow_test.py, whose header records the defect it pins.
echo 'SKIP  V:a re-shown console (Windows only: nothing to detach on this platform)'

# --- W: A SECOND THREAD'S STDERR IS THE ONE THE MAIN THREAD SET UP ---------------
# The twin of block W in scripts/test.ps1, whose comment carries the mechanism.
# The standard text files are threadvars and the RTL re-opens them per thread;
# LC_ALL=C is this platform's `chcp 850`, as block S says.
okW=0
for wloc in "${LANG:-C.UTF-8}" C; do
  if LC_ALL="$wloc" "$exe" --diag < /dev/null > /dev/null 2> "$tmpdir/w.err"
  then wcode=0; else wcode=$?; fi
  [ "$wcode" -eq 0 ] || { echo "        W: under LC_ALL=$wloc --diag exited $wcode"; okW=1; }
  for who in 'the main thread' 'a thread'; do
    # ONE grep on the file, never `grep | grep -q` -- CLAUDE.md names that pipe.
    if ! grep -q "stderr from $who: $(printf 'caf\303\251')" "$tmpdir/w.err"; then
      echo "        W: under LC_ALL=$wloc stderr from $who was not UTF-8:"
      grep "stderr from $who" "$tmpdir/w.err" | od -An -tx1 | tail -2 | sed 's/^/        /'
      okW=1
    fi
  done
done
if [ "$okW" -eq 0 ]; then echo "PASS  W:a second thread's stderr is UTF-8 like the main thread's (two locales)"
else echo "FAIL  W:a thread's standard files are not the main thread's"; fail=1; fi

# --- X: A PACKED GUI APPLICATION, END TO END ------------------------------------
# The twin of block X in scripts/test.ps1, whose comment carries the reason.
# UNDER xvfb-run, never the live desktop: a display of its own makes the run the
# same on a headless box and on one with somebody logged in. Without xvfb-run
# the block says SKIP and why -- it does not pass. Three cases here; closing a
# window from outside needs a tool this machine does not have.
if platform_display; then
  if "${guirun[@]}" python3 "$root/tests/gui_pack_test.py" "$exe" > "$tmpdir/x.out" 2>&1
  then xcode=0; else xcode=$?; fi
  xtally=$(grep -o 'PASS [0-9]* *FAIL [0-9]*' "$tmpdir/x.out" | tail -1)
  if [ "$xcode" -eq 0 ]; then
    echo "PASS  X:a packed GUI application opens its window and exits clean ($xtally)"
  else
    echo "FAIL  X:a packed GUI application (exit $xcode)"
    grep -E 'FAIL|SETUP' "$tmpdir/x.out" | sed 's/^/        /'
    fail=1
  fi
else
  echo 'SKIP  X:a packed GUI application (no display to give it: see scripts/lib/platform.sh)'
fi

# --- Y: chdir("") WITH NO SANDBOX IN FORCE --------------------------------------
# The twin of block Y in scripts/test.ps1, whose comment carries the reason.
printf '%s\n' 'here$ = dir_getcurrent$()' \
  'println str$(chdir("")) + " " + str$(ioerror())' \
  'println str$(dir_setcurrent("")) + " " + str$(ioerror())' \
  'if dir_getcurrent$() = here$ then println "same" else println "moved"' > "$tmpdir/y.bas"
if "$exe" "$tmpdir/y.bas" < /dev/null > "$tmpdir/y.out" 2>&1; then ycode=0; else ycode=$?; fi
ytext=$(tr -d '\r' < "$tmpdir/y.out")
if [ "$ycode" -eq 0 ] && [ "$ytext" = "$(printf '0 5\n0 5\nsame')" ]; then
  echo 'PASS  Y:chdir("") with no sandbox is refused (0, ioerror 5) and moves nothing'
else
  echo 'FAIL  Y:chdir("") with no sandbox answered something other than a refusal'
  sed 's/^/        said: /' "$tmpdir/y.out"
  fail=1
fi

# --- Z: ONE VALUE PER FLAG, AND NO OUTPUT THAT NAMES AN INPUT -------------------
# The twin of block Z in scripts/test.ps1, whose comment carries the two findings
# and the class. Every expectation is "refused, exit 2, and the file that would
# have been destroyed is byte-identical afterwards".
#
# THE SPELLINGS DIFFER BY PLATFORM, ON PURPOSE. Windows asks JOB.BAS, because NTFS
# folds case and JOB.BAS IS job.bas there; here it is a different file and the
# run must SUCCEED, which is asked below as its own case. Here a SYMLINK is asked
# as well as a hard link -- SameSourceFile's stat() follows it to the file that
# would be truncated.
okZ=0
zdir="$tmpdir/z"
mkdir -p "$zdir/cage"
printf '%s\n' 'println "SECRET-OUTPUT"' 'n = file_writealltext("escaped_outside.txt", "ESCAPED")' > "$zdir/job.bas"
cp "$zdir/job.bas" "$zdir/job.bas.orig"
zout=''; zcode=0
z_run() {  # args... -> $zout and $zcode; never a substitution around the exit code
  if zout="$(cd "$zdir" && "$exe" "$@" < /dev/null 2>&1)"; then zcode=0; else zcode=$?; fi
}
z_fail() {  # what
  echo "        $1: exit $zcode, said '$zout'"; okZ=1
}

# Z1. --sandbox twice: refused, and the wider root never takes effect.
rm -f "$zdir/escaped_outside.txt"
z_run --sandbox cage --sandbox . job.bas
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'--sandbox is given twice'* ]] || [[ "$zout" == *SECRET-OUTPUT* ]] \
   || [ -e "$zdir/escaped_outside.txt" ]; then z_fail '--sandbox cage --sandbox .'; fi

# Z2. --out twice: refused, and neither file is created.
z_run --out a.txt --out b.txt job.bas
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'--out is given twice'* ]] || [ -e "$zdir/a.txt" ] \
   || [ -e "$zdir/b.txt" ]; then z_fail '--out a.txt --out b.txt'; fi

# Z3. --out naming the program: five spellings of one file.
ln "$zdir/job.bas" "$zdir/hard.bas"
ln -s "$zdir/job.bas" "$zdir/soft.bas"
# (JOB.BAS is one more where the disk folds case, as macOS's does.)
folded=''; [ -e "$zdir/JOB.BAS" ] && folded=JOB.BAS
for sp in job.bas ./cage/../job.bas "$zdir/job.bas" hard.bas soft.bas $folded; do
  z_run --out "$sp" job.bas
  if [ "$zcode" -ne 2 ] || [[ "$zout" != *'names the program'* ]] || ! cmp -s "$zdir/job.bas" "$zdir/job.bas.orig"; then
    z_fail "--out $sp job.bas"
    cat "$zdir/job.bas.orig" > "$zdir/job.bas"   # restore IN PLACE: the links must keep pointing at it
  fi
done
# ...and the documented cases still work: another file is written -- JOB.BAS
# among them, where the disk says that is another file.
other=JOB.BAS; [ -n "$folded" ] && other=''
for sp in real.txt $other; do
  rm -f "$zdir/$sp"
  z_run --out "$sp" job.bas
  if [ "$zcode" -ne 0 ] || [ ! -e "$zdir/$sp" ] || [[ "$(cat "$zdir/$sp")" != *SECRET-OUTPUT* ]] \
     || ! cmp -s "$zdir/job.bas" "$zdir/job.bas.orig"; then z_fail "--out $sp job.bas (must still work)"; fi
done

# Z4. compile: the .pbc naming the source, and naming the --names file.
z_run compile job.bas ./job.bas
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'names the'* ]] || ! cmp -s "$zdir/job.bas" "$zdir/job.bas.orig"; then
  z_fail 'compile job.bas ./job.bas'; cat "$zdir/job.bas.orig" > "$zdir/job.bas"; fi
printf '%s\n' 'nosuchname:n' > "$zdir/names.txt"
cp "$zdir/names.txt" "$zdir/names.txt.orig"
z_run compile --check --names names.txt job.bas names.txt
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'names the'* ]] || ! cmp -s "$zdir/names.txt" "$zdir/names.txt.orig"; then
  z_fail 'compile --check --names names.txt job.bas names.txt'; fi

# Z5. pack: the executable naming the .pbc, and naming the binary it copies
#     itself from. The second runs a COPY of the interpreter, so a refusal that
#     failed could only ever replace the copy -- which on this platform it DID:
#     rename(2) replaces a running binary without complaint.
z_run compile job.bas job.pbc
cp "$zdir/job.pbc" "$zdir/job.pbc.orig"
z_run pack job.pbc ./job.pbc
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'names the'* ]] || ! cmp -s "$zdir/job.pbc" "$zdir/job.pbc.orig"; then
  z_fail 'pack job.pbc ./job.pbc'; fi
z_run compile job.bas stubjob.pbc
cp "$exe" "$zdir/stubcopy"; chmod +x "$zdir/stubcopy"
cp "$zdir/stubcopy" "$zdir/stubcopy.orig"
if zout="$(cd "$zdir" && ./stubcopy pack stubjob.pbc stubcopy < /dev/null 2>&1)"; then zcode=0; else zcode=$?; fi
if [ "$zcode" -ne 2 ] || [[ "$zout" != *'names this binary'* ]] || ! cmp -s "$zdir/stubcopy" "$zdir/stubcopy.orig"; then
  z_fail './stubcopy pack stubjob.pbc stubcopy'; fi

if [ "$okZ" -eq 0 ]; then echo 'PASS  Z:a repeated flag is refused, and no output may name an input (run, compile, pack)'
else echo 'FAIL  Z:a repeated flag took the last value, or an output overwrote an input'; fail=1; fi

# --- AA: THE ENVIRONMENT IS READ AS UTF-8 -----------------------------------------
# The twin of block AA in scripts/test.ps1, whose comment carries the reason (on
# Windows environ$ went through the ANSI code page). On Linux the environment is
# bytes, so this is the control that the same text comes back the same here.
# The name and value are written as UTF-8 byte escapes, and the expected hex is
# made by od from the same bytes -- not by anything Phosphor printed.
aaname=$'PHOSPHOR_T\xc3\x89ST'
aavalue=$'caf\xc3\xa9 \xe2\x88\x91 \xe6\x97\xa5\xe6\x9c\xac'
printf 'println hex_encode$(environ$("%s"))\n' "$aaname" > "$tmpdir/env.bas"
aawant="$(printf '%s' "$aavalue" | od -An -tx1 | tr -d ' \n')"
if aagot="$(env "$aaname=$aavalue" "$exe" "$tmpdir/env.bas" < /dev/null 2>&1)"; then aacode=0; else aacode=$?; fi
aagot="$(printf '%s' "$aagot" | tr -d '\r\n' | tr 'A-F' 'a-f')"
if [ "$aacode" -eq 0 ] && [ "$aagot" = "$aawant" ]; then echo 'PASS  AA:environ$ reads a non-ASCII name and value as UTF-8'
else echo "FAIL  AA:environ\$ of a non-ASCII name: exit $aacode, want $aawant, got $aagot"; fail=1; fi

# --- AB: WITH NEITHER TEMP NOR TMP SET, THE TEMP DIRECTORY IS STILL A DIRECTORY ----
# The twin of block AB in scripts/test.ps1, whose comment carries the reason (on
# Windows temppath$ answered "" and tempfilename$ a relative name). Here the
# RTL's GetTempDir reads TEMP, TMP, TMPDIR and falls back to /tmp/
# (rtl/unix/sysutils.pp), so with all three unset the answer is /tmp/ -- a
# control that the rule holds on this system too.
printf '%s\n' 'println temppath$()' 'println tempfilename$()' > "$tmpdir/tmp.bas"
if abgot="$(env -u TEMP -u TMP -u TMPDIR "$exe" "$tmpdir/tmp.bas" < /dev/null 2>&1)"; then abcode=0; else abcode=$?; fi
abgot="$(printf '%s' "$abgot" | tr -d '\r')"
ab1="$(printf '%s\n' "$abgot" | sed -n 1p)"
ab2="$(printf '%s\n' "$abgot" | sed -n 2p)"
if [ "$abcode" -eq 0 ] && [ "$ab1" = "/tmp/" ] && [[ "$ab2" =~ ^/tmp/TMP[0-9]{5}\.tmp$ ]]; then
  echo 'PASS  AB:with TEMP and TMP unset, temppath$ and tempfilename$ answer full paths'
else echo "FAIL  AB:TEMP, TMP and TMPDIR unset: exit $abcode, want /tmp/ and a TMP#####.tmp in it, got '$ab1' / '$ab2'"; fail=1; fi

# --- AC: A NAME OR A VALUE THAT IS NOT UTF-8 ---------------------------------
# sys.md: a name "whose bytes are not well-formed UTF-8" answers "" without
# asking the OS, and "the name and the value are UTF-8". On Linux the name went
# straight to getenv and the value came back as raw bytes, so both held on
# Windows only (round 4, 2026-10-09). Now an ill-formed name answers "" and in
# a value every maximal ill-formed subsequence is one U+FFFD (the Unicode
# Standard's substitution of maximal subparts; Python's errors='replace').
# Expected for a FF b E2 88 c: 61, EF BF BD for the lone FF, 62, ONE EF BF BD
# for E2 88 -- the start of a three-byte sequence cut short is one maximal
# subpart -- then 63. Written out here, not taken from a run.
printf '%s\n' 'println "[" + environ$("PHOSPHOR_T_" + bytestr$(255)) + "]"' \
  'println hex_encode$(environ$("PHOSPHOR_T_BYTES"))' > "$tmpdir/acenv.bas"
if acgot="$(env $'PHOSPHOR_T_\xff=1' $'PHOSPHOR_T_BYTES=a\xffb\xe2\x88c' "$exe" "$tmpdir/acenv.bas" < /dev/null 2>&1)"; then accode=0; else accode=$?; fi
acgot="$(printf '%s' "$acgot" | tr -d '\r' | tr 'A-F' 'a-f')"
ac1="$(printf '%s\n' "$acgot" | sed -n 1p)"
ac2="$(printf '%s\n' "$acgot" | sed -n 2p)"
if [ "$accode" -eq 0 ] && [ "$ac1" = "[]" ] && [ "$ac2" = "61efbfbd62efbfbd63" ]; then
  echo 'PASS  AC:environ$ answers U+FFFD for what is not a character'
else echo "FAIL  AC:environ\$ of bytes that are not UTF-8: exit $accode, want [] and 61efbfbd62efbfbd63, got '$ac1' / '$ac2'"; fail=1; fi
# ROUND 9 (2026-10-11): A RELATIVE VALUE IS MADE FULL. sys.md promises
# tempfilename$ is "never a relative name", and TEMP=foo or TMPDIR=rel answered
# foo/ and rel/TMP00000.tmp -- names in whatever directory the program was in
# when it used them. The value is now made full against the working directory
# at the call, as Windows' GetTempPathW makes its own. Expected: the run's
# directory (pwd -P, as getcwd spells it) plus the value and a slash, written
# out here; and tempfilename$ a name inside it.
printf '%s\n' 't$ = temppath$()' 'f$ = tempfilename$()' 'println t$' 'ok = 0' \
  'if len(f$) > len(t$) then' '  if left$(f$, len(t$)) = t$ then' '    ok = 1' '  end if' 'end if' \
  'println str$(ok)' > "$tmpdir/acrel.bas"
acdir="$(cd "$tmpdir" && pwd -P)"
# ROUND 10 (2026-10-11): A '~' IS A NAME. The environment is not shell-expanded
# (POSIX), so TMPDIR='~/y' names <working directory>/~/y/ exactly as '~x'
# already did -- it answered $HOME/y/, through ExpandFileName's tilde
# expansion. The quotes below keep this shell from expanding it either.
for acv in 'TEMP=foo' 'TMP=bar' 'TMPDIR=rel' 'TMPDIR=~/y' 'TMPDIR=~'; do
  acwant="$acdir/${acv#*=}/"
  if acgot="$(cd "$tmpdir" && env -u TEMP -u TMP -u TMPDIR "$acv" "$exe" "$tmpdir/acrel.bas" < /dev/null 2>&1)"; then accode=0; else accode=$?; fi
  acgot="$(printf '%s' "$acgot" | tr -d '\r')"
  ac1="$(printf '%s\n' "$acgot" | sed -n 1p)"
  ac2="$(printf '%s\n' "$acgot" | sed -n 2p)"
  if [ "$accode" -eq 0 ] && [ "$ac1" = "$acwant" ] && [ "$ac2" = "1" ]; then
    echo "PASS  AC:$acv answers the full path $acwant, and tempfilename\$ a name in it"
  else echo "FAIL  AC:$acv: exit $accode, want '$acwant' and 1, got '$ac1' / '$ac2'"; fail=1; fi
done
# ROUND 10: A WORKING DIRECTORY THAT IS GONE. A relative value is made full
# against the working directory -- and with that directory deleted there is
# none to ask: FPC 3.2.2's getcwd answers -1 as a pointer and the RTL copied
# its untouched buffer, so TMPDIR=rel gave temppath$ '/rel/' and tempfilename$
# six bytes of a stack address and '/rel/TMP00000.tmp'. Expected (sys.md):
# such a value is skipped as if unset -- TEMP=rel with TMP set answers TMP's
# directory, and TMPDIR=rel alone /tmp/. The directory is one this block makes
# and removes with a plain rmdir; stderr is kept apart (the GUI-linked host's
# fontconfig complains under a deleted directory) and not judged.
for acv in "TMP=$acdir" 'TMPDIR=rel'; do
  if [ "${acv%%=*}" = TMP ]; then acwant="$acdir/"; acset="TEMP=rel"; else acwant='/tmp/'; acset="TMPDIR=rel"; fi
  acgone="$(mktemp -d "$tmpdir/gone.XXXXXX")"
  if acgot="$(cd "$acgone" && rmdir "$acgone" && env -u TEMP -u TMP -u TMPDIR "$acset" "$acv" "$exe" "$tmpdir/acrel.bas" < /dev/null 2> "$tmpdir/acgone.err")"; then accode=0; else accode=$?; fi
  acgot="$(printf '%s' "$acgot" | tr -d '\r')"
  ac1="$(printf '%s\n' "$acgot" | sed -n 1p)"
  ac2="$(printf '%s\n' "$acgot" | sed -n 2p)"
  if [ "$accode" -eq 0 ] && [ "$ac1" = "$acwant" ] && [ "$ac2" = "1" ]; then
    echo "PASS  AC:$acset (and $acv) under a deleted working directory skips the relative value: $acwant"
  else echo "FAIL  AC:$acset (and $acv) under a deleted working directory: exit $accode, want '$acwant' and 1, got '$(printf '%s' "$ac1" | od -An -c | tr -s ' ' | head -c 160)' / '$ac2'"; fail=1; fi
done

# --- AD: A PROGRAM'S OWN COMMAND LINE -------------------------------------------
# Until 2026-10-10 a program could be given no arguments: the console host
# refused anything after the file ("unexpected argument"), paramstr$ read the
# interpreter's own argv, and a packed application ignored its command line.
# Now everything after the file is the program's, paramstr$(0) is the file,
# and a token starting with "-" that is not this host's own option is refused
# unless it follows "--" -- a misspelt --sandbox must not run the script
# unconfined. Expected values are written out here: the arguments this block
# passes, in order, and cafe-acute's UTF-8 (63 61 66 c3 a9), not a run.
okAD=0
ad_fail() { echo "FAIL  AD:$1"; okAD=1; }
printf '%s\n' 'println str$(paramcount())' 'for i = 0 to paramcount()' '  println paramstr$(i)' 'next' \
  'println hex_encode$(paramstr$(paramcount()))' > "$tmpdir/args.bas"
adp="$tmpdir/args.bas"
if adgot="$("$exe" "$adp" one "two words" $'caf\xc3\xa9' < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
adwant="$(printf '%s\n' 3 "$adp" one 'two words' $'caf\xc3\xa9' 636166c3a9)"
[ "$adcode" -eq 0 ] && [ "$adgot" = "$adwant" ] || ad_fail "three arguments: exit $adcode, got '$adgot'"
# a word after the file that is also a verb is the program's
if adgot="$("$exe" run "$adp" run < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ "$adgot" = "$(printf '%s\n' 1 "$adp" run 72756e)" ] || ad_fail "'run' after the file: got '$adgot'"
# this host's own option still works after the file, beside the program's words
rm -f "$tmpdir/ad.out"
if adgot="$("$exe" "$adp" a --out "$tmpdir/ad.out" b < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ -z "$adgot" ] && [ "$(cat "$tmpdir/ad.out" 2>/dev/null)" = "$(printf '%s\n' 2 "$adp" a b 62)" ] || ad_fail "--out after the file: exit $adcode, stdout '$adgot'"
# "--" hands over the rest, dashes and all
if adgot="$("$exe" "$adp" -- --sandbox -5 < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ "$adgot" = "$(printf '%s\n' 2 "$adp" --sandbox -5 2d35)" ] || ad_fail "after --: got '$adgot'"
# an unknown option is refused, says how to pass it, and runs nothing
if adgot="$("$exe" "$adp" --sandbx cage < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'unknown option --sandbx'* ]] && [[ "$adgot" == *'goes after --'* ]] && [[ "$adgot" != [0-9]* ]] || ad_fail "a misspelt option: exit $adcode, got '$adgot'"
# a packed application's whole command line is the program's
if "$exe" compile "$adp" "$tmpdir/args.pbc" > /dev/null 2>&1 && "$exe" pack "$tmpdir/args.pbc" "$tmpdir/argsapp" > /dev/null 2>&1; then
  if adgot="$("$tmpdir/argsapp" --sandbox x < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
  [ "$adcode" -eq 0 ] && [ "$adgot" = "$(printf '%s\n' 2 "$(cd "$tmpdir" && pwd -P)/argsapp" --sandbox x 78)" ] || ad_fail "a packed application: exit $adcode, got '$adgot'"
else ad_fail "could not compile and pack args.bas"; fi
# the debugger passes them on too
if adgot="$(printf 'c\n' | "$exe" debug "$adp" d1 -- --d2 2>/dev/null)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ "$adgot" = "$(printf '%s\n' 2 "$adp" d1 --d2 2d2d6432)" ] || ad_fail "under the debugger: exit $adcode, got '$adgot'"
# ROUND 5 (2026-10-10): bytes the OS passes that are not UTF-8 reach the program
# as U+FFFD, one per maximal ill-formed subpart -- the rule environ$ keeps
# (block AC). Expected: FF FE -> EF BF BD EF BF BD; 'a', C3 (cut short) ->
# 61 EF BF BD. They used to arrive raw.
if adgot="$("$exe" "$adp" $'\xff\xfe' $'a\xc3' < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ "$(printf '%s' "$adgot" | sed -n 5p | tr -d '\r' | tr 'A-F' 'a-f')" = "61efbfbd" ] && \
  [ "$(printf '%s' "$adgot" | sed -n 3p | tr -d '\r\n' | od -An -tx1 | tr -d ' \n')" = "efbfbdefbfbd" ] || ad_fail "bytes that are not UTF-8: exit $adcode, got '$adgot'"
# an empty file name is refused, not skipped
if adgot="$("$exe" "" "$adp" < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'file name is empty'* ]] || ad_fail "an empty file name: exit $adcode, got '$adgot'"
# "--" before the file; "-" alone after it is a word
if adgot="$("$exe" -- "$adp" - --x < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ "$adgot" = "$(printf '%s\n' 2 "$adp" - --x 2d2d78)" ] || ad_fail "-- before the file, - after it: got '$adgot'"
# ROUND 6: an empty name after "--" and under debug is refused -- both were
# already, and these pin it -- and debug's refusal names debug's own options.
# "debug --" before the file is round 6's own: without it, "-dash.bas" is an
# unknown option; with it, the file is named and the refusal is for --bogus.
if adgot="$("$exe" -- "" "$adp" < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'file name is empty'* ]] || ad_fail "-- followed by an empty name: exit $adcode, got '$adgot'"
if adgot="$("$exe" debug "" "$adp" < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'file name is empty'* ]] || ad_fail "debug with an empty name: exit $adcode, got '$adgot'"
if adgot="$("$exe" debug "$adp" --out x < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'--break'* ]] && [[ "$adgot" != *'reads only --out'* ]] || ad_fail "debug's refusal: got '$adgot'"
if adgot="$("$exe" debug -- -dash.bas --bogus < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'unknown option --bogus after -dash.bas'* ]] || ad_fail "debug -- names a file like an option: exit $adcode, got '$adgot'"
if adgot="$("$exe" debug -- "" < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'file name is empty'* ]] || ad_fail "debug -- followed by an empty name: exit $adcode, got '$adgot'"
# ROUND 7 (2026-10-11): compile and pack took a misspelt option for the OUTPUT
# name and wrote it at exit 0 -- `pack x.pbc --no-consol` an application named
# "--no-consol" without the --no-console asked for. Expected: exit 2, the
# misspelt word named, no such file written; with three words the option is
# blamed, not the real file after it; and "--" still names a file like an
# option. Each runs in $tmpdir/adopt, so a wrong answer writes nowhere else.
mkdir -p "$tmpdir/adopt"
rm -f -- "$tmpdir/adopt/--chek" "$tmpdir/adopt/--no-consol" "$tmpdir/adopt/b.pbc" "$tmpdir/adopt/dash.pbc"
if adgot="$(cd "$tmpdir/adopt" && "$exe" compile "$adp" --chek < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'compile: unknown option --chek'* ]] && [ ! -e "$tmpdir/adopt/--chek" ] || ad_fail "compile with a misspelt option: exit $adcode, got '$adgot'"
if [ -f "$tmpdir/args.pbc" ]; then
  if adgot="$(cd "$tmpdir/adopt" && "$exe" pack "$tmpdir/args.pbc" --no-consol < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
  [ "$adcode" -eq 2 ] && [[ "$adgot" == *'pack: unknown option --no-consol'* ]] && [ ! -e "$tmpdir/adopt/--no-consol" ] || ad_fail "pack with a misspelt option: exit $adcode, got '$adgot'"
else ad_fail "no args.pbc to pack"; fi
if adgot="$(cd "$tmpdir/adopt" && "$exe" compile --chek "$adp" b.pbc < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 2 ] && [[ "$adgot" == *'unknown option --chek'* ]] && [[ "$adgot" != *'b.pbc'* ]] && [ ! -e "$tmpdir/adopt/b.pbc" ] || ad_fail "compile blames the misspelt option: exit $adcode, got '$adgot'"
printf '%s\n' 'println "DASH"' > "$tmpdir/adopt/-dash.bas"
if adgot="$(cd "$tmpdir/adopt" && "$exe" compile -- -dash.bas dash.pbc < /dev/null 2>&1)"; then adcode=0; else adcode=$?; fi
[ "$adcode" -eq 0 ] && [ -f "$tmpdir/adopt/dash.pbc" ] || ad_fail "compile -- names a file like an option: exit $adcode, got '$adgot'"
if [ "$okAD" -eq 0 ]; then echo 'PASS  AD:a program gets its own command line (run, --, a packed app, the debugger) and an unknown option is refused'
else fail=1; fi

# --- AE: A REAL MODAL FORM ------------------------------------------------------
# tests/gui/31_modal_form.bas drives modal forms through the runner's hook, which
# never shows one. This is the other half: phosphor's own ShowModal, a real
# window and a real nested message loop, answered from INSIDE that loop by a
# timer -- the only hand a run with nobody at it has. Expected, from the LCL:
# OK's button_modalresult@ of 1 answers 1; form_close@ on a modal form sets
# mrCancel, 2 (TCustomForm.Close, include/customform.inc); what the handler
# typed is still in the form; and it is not left shown (0). Under xvfb-run, never
# the live desktop, for the reason block X gives.
printf '%s\n' 'dlg@ = form@("Modal probe", 260, 120)' >> "$tmpdir/modal.bas"
printf '%s\n' 'nm@ = edit@(dlg@)' >> "$tmpdir/modal.bas"
printf '%s\n' 'ok@ = button@(dlg@)' >> "$tmpdir/modal.bas"
printf '%s\n' 'button_modalresult@(ok@, 1)' >> "$tmpdir/modal.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/modal.bas"
printf '%s\n' 'timer_interval@(t@, 200)' >> "$tmpdir/modal.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_tick")' >> "$tmpdir/modal.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/modal.bas"
printf '%s\n' 'mode = 1' >> "$tmpdir/modal.bas"
printf '%s\n' 'r1 = form_showmodal(dlg@)' >> "$tmpdir/modal.bas"
printf '%s\n' 'mode = 2' >> "$tmpdir/modal.bas"
printf '%s\n' 'r2 = form_showmodal(dlg@)' >> "$tmpdir/modal.bas"
printf '%s\n' 'timer_enabled@(t@, 0)' >> "$tmpdir/modal.bas"
printf '%s\n' 'println str$(r1) + " " + str$(r2) + " " + edit_text$(nm@) + " " + str$(form_visible(dlg@))' >> "$tmpdir/modal.bas"
printf '%s\n' 'end' >> "$tmpdir/modal.bas"
printf '%s\n' 'function on_tick(s@)' >> "$tmpdir/modal.bas"
printf '%s\n' '  if mode = 1 then' >> "$tmpdir/modal.bas"
printf '%s\n' '    edit_text@(nm@, "typed")' >> "$tmpdir/modal.bas"
printf '%s\n' '    button_click@(ok@)' >> "$tmpdir/modal.bas"
printf '%s\n' '  else' >> "$tmpdir/modal.bas"
printf '%s\n' '    form_close@(dlg@)' >> "$tmpdir/modal.bas"
printf '%s\n' '  endif' >> "$tmpdir/modal.bas"
printf '%s\n' '  return 0' >> "$tmpdir/modal.bas"
printf '%s\n' 'endfunction' >> "$tmpdir/modal.bas"
if platform_display; then
  if aegot="$(timeout 60 "${guirun[@]}" "$exe" "$tmpdir/modal.bas" < /dev/null 2>&1)"; then aecode=0; else aecode=$?; fi
  if [ "$aecode" -eq 0 ] && [ "$(printf '%s' "$aegot" | tr -d '\r')" = "1 2 typed 0" ]; then
    echo 'PASS  AE:a real modal form waits, runs its handlers inside, and answers 1 for OK and 2 for a close'
  else echo "FAIL  AE:a real modal form: exit $aecode, want '1 2 typed 0', got '$aegot'"; fail=1; fi
else
  echo 'SKIP  AE:a real modal form (no display to give it: see scripts/lib/platform.sh)'
fi

# --- AF: A MODAL SESSION INSIDE A REAL MESSAGE LOOP ----------------------------
# Three round-5 fixes (2026-10-10) that only a running loop can show:
#  - a timer does not re-enter its own handler while that handler waits in
#    form_showmodal (Windows dispatched WM_TIMER inside the modal loop and ran
#    it again; GTK never did) -- expected 0 re-entries;
#  - answering a modal is not closing the last window: with an onclose bound
#    (so the closer is installed) and no other window shown, OK used to end
#    app_run -- expected the loop to run on until t2 quits it ("full");
#    expected 1 (OK) and onclose run once;
#  - END in a handler while a modal is up ends the program: it used to leave
#    the modal waiting for a person, forever. Expected "before" and an exit.
printf '%s\n' 'dlg@ = form@("AF", 200, 100)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'ok@ = button@(dlg@)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'button_modalresult@(ok@, 1)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'form_onclose@(dlg@, "on_close")' >> "$tmpdir/afloop.bas"
printf '%s\n' 'closes = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'opened = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'reentered = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'inmodal = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'r = -1' >> "$tmpdir/afloop.bas"
printf '%s\n' 'ticks2 = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 't1@ = timer@()' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_interval@(t1@, 50)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_ontimer@(t1@, "on_t1")' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_enabled@(t1@, 1)' >> "$tmpdir/afloop.bas"
printf '%s\n' 't3@ = timer@()' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_interval@(t3@, 400)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_ontimer@(t3@, "on_t3")' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_enabled@(t3@, 1)' >> "$tmpdir/afloop.bas"
printf '%s\n' 't2@ = timer@()' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_interval@(t2@, 50)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_ontimer@(t2@, "on_t2")' >> "$tmpdir/afloop.bas"
printf '%s\n' 'timer_enabled@(t2@, 1)' >> "$tmpdir/afloop.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/afloop.bas"
printf '%s\n' 'full$ = "cut"' >> "$tmpdir/afloop.bas"
printf '%s\n' 'if ticks2 >= 40 then full$ = "full"' >> "$tmpdir/afloop.bas"
printf '%s\n' 'println str$(r) + " " + str$(reentered) + " " + str$(closes) + " " + full$' >> "$tmpdir/afloop.bas"
printf '%s\n' 'end' >> "$tmpdir/afloop.bas"
printf '%s\n' 'function on_t1(s@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '  if inmodal = 1 then' >> "$tmpdir/afloop.bas"
printf '%s\n' '    reentered = reentered + 1' >> "$tmpdir/afloop.bas"
printf '%s\n' '    return 0' >> "$tmpdir/afloop.bas"
printf '%s\n' '  end if' >> "$tmpdir/afloop.bas"
printf '%s\n' '  if opened = 0 then' >> "$tmpdir/afloop.bas"
printf '%s\n' '    opened = 1' >> "$tmpdir/afloop.bas"
printf '%s\n' '    inmodal = 1' >> "$tmpdir/afloop.bas"
printf '%s\n' '    r = form_showmodal(dlg@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '    inmodal = 0' >> "$tmpdir/afloop.bas"
printf '%s\n' '  end if' >> "$tmpdir/afloop.bas"
printf '%s\n' '  return 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'end function' >> "$tmpdir/afloop.bas"
printf '%s\n' 'function on_t3(s@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '  if inmodal = 1 then button_click@(ok@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '  return 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'end function' >> "$tmpdir/afloop.bas"
printf '%s\n' 'function on_t2(s@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '  ticks2 = ticks2 + 1' >> "$tmpdir/afloop.bas"
printf '%s\n' '  if ticks2 >= 40 and inmodal = 0 and opened = 1 then app_quit()' >> "$tmpdir/afloop.bas"
printf '%s\n' '  return 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'end function' >> "$tmpdir/afloop.bas"
printf '%s\n' 'function on_close(s@)' >> "$tmpdir/afloop.bas"
printf '%s\n' '  closes = closes + 1' >> "$tmpdir/afloop.bas"
printf '%s\n' '  return 0' >> "$tmpdir/afloop.bas"
printf '%s\n' 'end function' >> "$tmpdir/afloop.bas"
printf '%s\n' 'dlg@ = form@("AF end", 200, 100)' >> "$tmpdir/afend.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/afend.bas"
printf '%s\n' 'timer_interval@(t@, 200)' >> "$tmpdir/afend.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/afend.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/afend.bas"
printf '%s\n' 'println "before"' >> "$tmpdir/afend.bas"
printf '%s\n' 'r = form_showmodal(dlg@)' >> "$tmpdir/afend.bas"
printf '%s\n' 'println "not reached"' >> "$tmpdir/afend.bas"
printf '%s\n' 'end' >> "$tmpdir/afend.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/afend.bas"
printf '%s\n' '  end' >> "$tmpdir/afend.bas"
printf '%s\n' '  return 0' >> "$tmpdir/afend.bas"
printf '%s\n' 'end function' >> "$tmpdir/afend.bas"
if platform_display; then
  okAF=0
  if afgot="$(timeout 60 "${guirun[@]}" "$exe" "$tmpdir/afloop.bas" < /dev/null 2>&1)"; then afcode=0; else afcode=$?; fi
  [ "$afcode" -eq 0 ] && [ "$(printf '%s' "$afgot" | tr -d '\r')" = "1 0 1 full" ] || { echo "FAIL  AF:the modal in a loop: exit $afcode, want '1 0 1 full', got '$afgot'"; okAF=1; }
  if afgot="$(timeout 60 "${guirun[@]}" "$exe" "$tmpdir/afend.bas" < /dev/null 2>&1)"; then afcode=0; else afcode=$?; fi
  [ "$afcode" -eq 0 ] && [ "$(printf '%s' "$afgot" | tr -d '\r' | head -1)" = "before" ] && [[ "$afgot" != *'not reached'* ]] || { echo "FAIL  AF:END inside a modal: exit $afcode, got '$afgot'"; okAF=1; }
  if [ "$okAF" -eq 0 ]; then echo 'PASS  AF:a modal in a real loop: no timer re-entry, OK does not end app_run, END ends the program'
  else fail=1; fi
else
  echo 'SKIP  AF:a modal in a real loop (no display to give it: see scripts/lib/platform.sh)'
fi

# --- AG: ROUND 6, THE MODAL SESSION AGAIN, IN A REAL LOOP ---------------------
#  - a timer whose tick opened a modal is freed from INSIDE it, and the main
#    window is closed from inside it too; then the dialog is answered. The
#    in-modal flush used to free the timer under its own handler's frames (heap
#    corruption; the fault report read the handler's name from freed memory),
#    and a modal dialog counted as a window keeping app_run alive. Expected: the
#    handler's fault after the modal names on_t, app_run ends ("ended"), and no
#    watchdog line;
#  - END inside a modal whose form has onclosequery and onclose: the close
#    asked both on the halted session and reported each refusal as a handler
#    fault. Expected: "before", exit 0, and no "carries on" in the output;
#  - "the last window was closed" is asked again when the loop reads it, not
#    decided while a handler runs (round-6 diff review): a handler that closes
#    window A and shows window B (a wizard), and a window closed inside a modal
#    with main shown once the dialog is answered, both used to leave app_run
#    ended with a window still on screen. Expected: each loop ends only when
#    its last window closes, at the tick the program says.
#  - ROUND 7 (2026-10-11), the same question asked right. A window leaving the
#    screen -- closed or freed -- asks app_run, which ends only if, once every
#    handler has returned, no TOP-LEVEL window is shown. Expected, from that
#    rule as gui-core.md states it: a form embedded in the closed main window
#    is not a window (agembed: ends at tick 2, though the inner form is still
#    Visible); "close A, then hide B" ends as "hide B, then close A" always did
#    (agorder: tick 2; it ran on to the watchdog); freeing the only window ends
#    it (agfree: tick 2); hiding is not closing, so a program that hides its
#    window to the tray keeps its loop (agtray: until its own app_quit at tick
#    10); and closing a form that was never shown closes no window (aghidden:
#    until tick 10; it ended at tick 3);
#  - and the in-modal flush frees only what was BORN inside the session
#    (agradio): checking r1 runs the LCL's walk of r1's siblings, which
#    unchecks r2, whose onchange opens a modal; inside it a timer frees r1 and
#    its sibling r3. Round 6 freed both under the walk -- an access violation,
#    or "list index out of bounds" -- and the program died at radio_checked@.
#    Expected: the walk finishes (r2 unchecked) and the modal answered 1.
#  - ROUND 8 (2026-10-11): EVERY DOOR that makes a form a window, or stops it
#    being one, asks app_run the same question. Expected, from the same rule
#    and from LCL's TWinControl.Destroy (wincontrol.inc: the host's window is
#    destroyed, its children only unparented -- a form owns itself and
#    survives): a form embedded in a main window that is FREED has no window
#    left, so nothing is on screen and the loop ends at the free, the form
#    hidden (agembfree: tick 2, inner visible 0; it ran to the watchdog with
#    inner visible 1); the same through a freed PANEL, the main window closed
#    two ticks later (agembpanel: tick 4, inner visible 0); the only window
#    moved with control_parent@ into a form never shown leaves the screen
#    (agembhidden: tick 2); and a window shown without form_show@ -- by
#    control_visible@ or by control_set@ "Visible" -- is closed by
#    form_close@ like any other (agvisible, agvisset: tick 2, main visible 0;
#    both ran to the watchdog: only form_show@ and form_onclose@ installed the
#    closer that asks app_run, and now form@ does).
#  - ROUND 9 (2026-10-11): a move lands at once unless a walk may stand on the
#    list it leaves (the control or its parent is a running sender or an
#    ancestor of one), and while one waits every rule reads the parent ASKED
#    (docs/libraries/gui-control.md, control_parent@). Expected: the only
#    window moved by a timer into a panel of a form never shown, the panel then
#    freed, has left the screen and app_run ends (agmovefree: tick 2, main
#    visible 0 -- it was hidden without asking app_run and ran to the
#    watchdog); the same move asked by a click on the window's OWN button
#    waits, its target is freed before it lands, so it never happens and the
#    window stays until it is closed (agmoveheld: tick 5, main visible 0 -- it
#    was hidden and ran to the watchdog); a timer- or tray-driven program that
#    builds a page into its hidden main window never shows a window, so only
#    app_quit leaves the loop (agtrayembed: tick 10 -- the deferred move made
#    the page a top-level window and its landing ended app_run at tick 2); and
#    a form whose host is freed and that is re-shown in the same handler is a
#    window of its own (gui-control.md, control_free), so it is painted when
#    invalidated after main is closed (agreshow: tick 10, painted 1 -- it was
#    left Visible with no window, and nothing painted). And while a move WAITS
#    the parent asked is what counts, and its landing asks app_run nothing: a
#    page embedded by a click on its own button, then made visible, never was
#    a window in the program's view (agtrayheld: tick 10 -- the landing asked
#    about the top-level window the deferral had shown); and a form released
#    by a free under a walk, re-shown, is a window in the program's view
#    before its move lands, so moving it into a form never shown, with main
#    hidden, leaves nothing on screen (agviewleave: tick 2 -- judged by where
#    it physically still was, it asked nothing and ran to the watchdog).
#  - ROUND 10 (2026-10-11): which radio is checked is the program's answer
#    (docs/libraries/gui-choice.md). TRadioButton's rule: siblings are
#    exclusive, and the checked one stays checked until something checks
#    another -- nothing does here between the program's set and the read, so
#    each expected value is the program's last set. agradioshow: d1 checked,
#    a modal session (answered by a timer, which reads both radios first), d2
#    checked while the dialog is hidden, a second session. Expected "session
#    1: d1=1 d2=0", "session 2: d1=0 d2=1", "after: d1=0 d2=1" -- on Windows
#    the second session read d1=1 d2=0: the form handed the focus back to d1,
#    and a win32 radio that gets the focus unchecked checks itself. Linux was
#    right already; this pins it. agradioplain: the same through form_show@
#    again, with a radio d3 made while the dialog was hidden and checked
#    before d2. Expected "re-shown: d1=0 d2=1 d3=0" -- Windows re-checked d1,
#    and on Linux a radio made in a hidden, once-shown form joined no gtk2
#    group, so checking d2 left d3 checked too.
printf '%s\n' 'main@ = form@("AG", 200, 100)' >> "$tmpdir/ag.bas"
printf '%s\n' 'dlg@ = form@("AG dialog", 200, 100)' >> "$tmpdir/ag.bas"
printf '%s\n' 'ok@ = button@(dlg@)' >> "$tmpdir/ag.bas"
printf '%s\n' 'button_modalresult@(ok@, 1)' >> "$tmpdir/ag.bas"
printf '%s\n' 'opened = 0' >> "$tmpdir/ag.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_interval@(t@, 50)' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/ag.bas"
printf '%s\n' 't3@ = timer@()' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_interval@(t3@, 300)' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_ontimer@(t3@, "on_t3")' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_enabled@(t3@, 1)' >> "$tmpdir/ag.bas"
printf '%s\n' 'tw@ = timer@()' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_interval@(tw@, 8000)' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_ontimer@(tw@, "on_watchdog")' >> "$tmpdir/ag.bas"
printf '%s\n' 'timer_enabled@(tw@, 1)' >> "$tmpdir/ag.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/ag.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/ag.bas"
printf '%s\n' 'println "ended"' >> "$tmpdir/ag.bas"
printf '%s\n' 'end' >> "$tmpdir/ag.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  if opened = 1 then return 0' >> "$tmpdir/ag.bas"
printf '%s\n' '  opened = 1' >> "$tmpdir/ag.bas"
printf '%s\n' '  r = form_showmodal(dlg@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  zero = 0' >> "$tmpdir/ag.bas"
printf '%s\n' '  x = 1 / zero' >> "$tmpdir/ag.bas"
printf '%s\n' '  return 0' >> "$tmpdir/ag.bas"
printf '%s\n' 'end function' >> "$tmpdir/ag.bas"
printf '%s\n' 'function on_t3(s@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  if form_visible(dlg@) = 0 then return 0' >> "$tmpdir/ag.bas"
printf '%s\n' '  control_free(t@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  form_close@(main@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  button_click@(ok@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  return 0' >> "$tmpdir/ag.bas"
printf '%s\n' 'end function' >> "$tmpdir/ag.bas"
printf '%s\n' 'function on_watchdog(s@)' >> "$tmpdir/ag.bas"
printf '%s\n' '  println "watchdog: app_run still running with no window"' >> "$tmpdir/ag.bas"
printf '%s\n' '  app_quit()' >> "$tmpdir/ag.bas"
printf '%s\n' '  return 0' >> "$tmpdir/ag.bas"
printf '%s\n' 'end function' >> "$tmpdir/ag.bas"
printf '%s\n' 'dlg@ = form@("AG end", 200, 100)' >> "$tmpdir/agend.bas"
printf '%s\n' 'form_onclosequery@(dlg@, "q?")' >> "$tmpdir/agend.bas"
printf '%s\n' 'form_onclose@(dlg@, "c")' >> "$tmpdir/agend.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agend.bas"
printf '%s\n' 'timer_interval@(t@, 200)' >> "$tmpdir/agend.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agend.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agend.bas"
printf '%s\n' 'println "before"' >> "$tmpdir/agend.bas"
printf '%s\n' 'r = form_showmodal(dlg@)' >> "$tmpdir/agend.bas"
printf '%s\n' 'end' >> "$tmpdir/agend.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agend.bas"
printf '%s\n' '  end' >> "$tmpdir/agend.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agend.bas"
printf '%s\n' 'end function' >> "$tmpdir/agend.bas"
printf '%s\n' 'function q?(s@)' >> "$tmpdir/agend.bas"
printf '%s\n' '  return true' >> "$tmpdir/agend.bas"
printf '%s\n' 'end function' >> "$tmpdir/agend.bas"
printf '%s\n' 'function c(s@)' >> "$tmpdir/agend.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agend.bas"
printf '%s\n' 'end function' >> "$tmpdir/agend.bas"
printf '%s\n' 'a@ = form@("A", 200, 100)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'b@ = form@("B", 200, 100)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'phase = 0' >> "$tmpdir/agwiz.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_interval@(t@, 200)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'tw@ = timer@()' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_interval@(tw@, 8000)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_ontimer@(tw@, "on_wd")' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'timer_enabled@(tw@, 1)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'form_show@(a@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'println "app_run ended; phase " + str$(phase) + ", B visible " + str$(form_visible(b@))' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'end' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  phase = phase + 1' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  if phase = 1 then' >> "$tmpdir/agwiz.bas"
printf '%s\n' '    form_close@(a@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' '    form_show@(b@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  end if' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  if phase = 6 then form_close@(b@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'end function' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'function on_wd(s@)' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  println "watchdog"' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  app_quit()' >> "$tmpdir/agwiz.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'end function' >> "$tmpdir/agwiz.bas"
printf '%s\n' 'main@ = form@("Main", 200, 100)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'dlg@ = form@("Login", 200, 100)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'ok@ = button@(dlg@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'button_modalresult@(ok@, 1)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'details@ = form@("Details", 200, 100)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'opened = 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'phase = 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 't2@ = timer@()' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_interval@(t2@, 250)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_ontimer@(t2@, "on_t2")' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_enabled@(t2@, 1)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'tw@ = timer@()' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_interval@(tw@, 8000)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_ontimer@(tw@, "on_wd")' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'timer_enabled@(tw@, 1)' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'println "app_run ended; phase " + str$(phase) + ", main visible " + str$(form_visible(main@))' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'end' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  if opened = 1 then return 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  opened = 1' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  r = form_showmodal(dlg@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  println "dialog answered " + str$(r)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  form_show@(main@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  return 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'end function' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'function on_t2(s@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  phase = phase + 1' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  if phase = 1 then form_show@(details@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  if phase = 2 then form_close@(details@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  if phase = 3 then button_click@(ok@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  if phase = 8 then form_close@(main@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  return 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'end function' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'function on_wd(s@)' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  println "watchdog"' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  app_quit()' >> "$tmpdir/aglatch.bas"
printf '%s\n' '  return 0' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'end function' >> "$tmpdir/aglatch.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'inner@ = form@("Inner", 100, 60)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'control_parent@(inner@, main@)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'control_visible@(inner@, 1)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agembed.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agembed.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agembed.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agembed.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agembed.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))' >> "$tmpdir/agembed.bas"
printf '%s\n' 'end' >> "$tmpdir/agembed.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agembed.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agembed.bas"
printf '%s\n' '  if ticks = 2 then form_close@(main@)' >> "$tmpdir/agembed.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agembed.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agembed.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agembed.bas"
printf '%s\n' '  end if' >> "$tmpdir/agembed.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agembed.bas"
printf '%s\n' 'end function' >> "$tmpdir/agembed.bas"
printf '%s\n' 'a@ = form@("A", 200, 100)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'b@ = form@("B", 200, 100)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'form_show@(a@)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'form_show@(b@)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agorder.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agorder.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agorder.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agorder.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agorder.bas"
printf '%s\n' 'end' >> "$tmpdir/agorder.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agorder.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agorder.bas"
printf '%s\n' '  if ticks = 2 then' >> "$tmpdir/agorder.bas"
printf '%s\n' '    form_close@(a@)' >> "$tmpdir/agorder.bas"
printf '%s\n' '    control_visible@(b@, 0)' >> "$tmpdir/agorder.bas"
printf '%s\n' '  end if' >> "$tmpdir/agorder.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agorder.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agorder.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agorder.bas"
printf '%s\n' '  end if' >> "$tmpdir/agorder.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agorder.bas"
printf '%s\n' 'end function' >> "$tmpdir/agorder.bas"
printf '%s\n' 'main@ = form@("Main", 200, 100)' >> "$tmpdir/agfree.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agfree.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agfree.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agfree.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agfree.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agfree.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agfree.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agfree.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agfree.bas"
printf '%s\n' 'end' >> "$tmpdir/agfree.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agfree.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agfree.bas"
printf '%s\n' '  if ticks = 2 then control_free(main@)' >> "$tmpdir/agfree.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agfree.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agfree.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agfree.bas"
printf '%s\n' '  end if' >> "$tmpdir/agfree.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agfree.bas"
printf '%s\n' 'end function' >> "$tmpdir/agfree.bas"
printf '%s\n' 'main@ = form@("Main", 200, 100)' >> "$tmpdir/agtray.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agtray.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agtray.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agtray.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agtray.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agtray.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agtray.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agtray.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agtray.bas"
printf '%s\n' 'end' >> "$tmpdir/agtray.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agtray.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agtray.bas"
printf '%s\n' '  if ticks = 2 then control_visible@(main@, 0)' >> "$tmpdir/agtray.bas"
printf '%s\n' '  if ticks = 10 then app_quit()' >> "$tmpdir/agtray.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agtray.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agtray.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agtray.bas"
printf '%s\n' '  end if' >> "$tmpdir/agtray.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agtray.bas"
printf '%s\n' 'end function' >> "$tmpdir/agtray.bas"
printf '%s\n' 'settings@ = form@("Settings", 200, 100)' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'form_onclose@(settings@, "on_close")' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'closes = 0' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/aghidden.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", onclose ran " + str$(closes)' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'end' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  if ticks = 3 then form_close@(settings@)' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  if ticks = 10 then app_quit()' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/aghidden.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/aghidden.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  end if' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  return 0' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'end function' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'function on_close(s@)' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  closes = closes + 1' >> "$tmpdir/aghidden.bas"
printf '%s\n' '  return 0' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'end function' >> "$tmpdir/aghidden.bas"
printf '%s\n' 'main@ = form@("main", 300, 200)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'pnl@ = panel@(main@)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'r1@ = radiobutton@(pnl@)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'r2@ = radiobutton@(pnl@)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'r3@ = radiobutton@(pnl@)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'radio_checked@(r2@, 1)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'radio_onchange@(r2@, "on_r2")' >> "$tmpdir/agradio.bas"
printf '%s\n' 'dlg@ = form@("dlg", 200, 100)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'ok@ = button@(dlg@)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'button_modalresult@(ok@, 1)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'phase = 0' >> "$tmpdir/agradio.bas"
printf '%s\n' 'r = -1' >> "$tmpdir/agradio.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agradio.bas"
printf '%s\n' 'timer_interval@(t@, 150)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agradio.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'radio_checked@(r1@, 1)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'timer_enabled@(t@, 0)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'println "after: r2 " + str$(radio_checked(r2@)) + ", modal answered " + str$(r)' >> "$tmpdir/agradio.bas"
printf '%s\n' 'end' >> "$tmpdir/agradio.bas"
printf '%s\n' 'function on_r2(s@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '  r = form_showmodal(dlg@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agradio.bas"
printf '%s\n' 'end function' >> "$tmpdir/agradio.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '  phase = phase + 1' >> "$tmpdir/agradio.bas"
printf '%s\n' '  if phase = 1 then' >> "$tmpdir/agradio.bas"
printf '%s\n' '    control_free(r1@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '    control_free(r3@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '  end if' >> "$tmpdir/agradio.bas"
printf '%s\n' '  if phase = 3 then button_click@(ok@)' >> "$tmpdir/agradio.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agradio.bas"
printf '%s\n' 'end function' >> "$tmpdir/agradio.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'inner@ = form@("Inner", 100, 60)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'control_parent@(inner@, main@)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'control_visible@(inner@, 1)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agembfree.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'end' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agembfree.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agembfree.bas"
printf '%s\n' '  if ticks = 2 then x = control_free(main@)' >> "$tmpdir/agembfree.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agembfree.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agembfree.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agembfree.bas"
printf '%s\n' '  end if' >> "$tmpdir/agembfree.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'end function' >> "$tmpdir/agembfree.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'pnl@ = panel@(main@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'inner@ = form@("Inner", 100, 60)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'control_parent@(inner@, pnl@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'control_visible@(inner@, 1)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'end' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  if ticks = 2 then x = control_free(pnl@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  if ticks = 4 then form_close@(main@)' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  end if' >> "$tmpdir/agembpanel.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'end function' >> "$tmpdir/agembpanel.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'holder@ = form@("Holder", 300, 200)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'end' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '  if ticks = 2 then control_parent@(main@, holder@)' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '  end if' >> "$tmpdir/agembhidden.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'end function' >> "$tmpdir/agembhidden.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'control_visible@(main@, 1)' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agvisible.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'end' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agvisible.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agvisible.bas"
printf '%s\n' '  if ticks = 2 then form_close@(main@)' >> "$tmpdir/agvisible.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agvisible.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agvisible.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agvisible.bas"
printf '%s\n' '  end if' >> "$tmpdir/agvisible.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'end function' >> "$tmpdir/agvisible.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'control_set@(main@, "Visible", true)' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agvisset.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'end' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agvisset.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agvisset.bas"
printf '%s\n' '  if ticks = 2 then form_close@(main@)' >> "$tmpdir/agvisset.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agvisset.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agvisset.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agvisset.bas"
printf '%s\n' '  end if' >> "$tmpdir/agvisset.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'end function' >> "$tmpdir/agvisset.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'holder@ = form@("Holder", 300, 200)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'pnl@ = panel@(holder@)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'end' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  if ticks = 2 then' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '    control_parent@(main@, pnl@)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '    x = control_free(pnl@)' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  end if' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  end if' >> "$tmpdir/agmovefree.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'end function' >> "$tmpdir/agmovefree.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'mb@ = button@(main@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'button_onclick@(mb@, "on_mb")' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'holder@ = form@("Holder", 300, 200)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'pnl@ = panel@(holder@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'end' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'function on_mb(s@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  control_parent@(main@, pnl@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  x = control_free(pnl@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'end function' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  if ticks = 2 then button_click@(mb@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  if ticks = 5 then form_close@(main@)' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  end if' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'end function' >> "$tmpdir/agmoveheld.bas"
printf '%s\n' 'main@ = form@("main", 500, 400)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'p@ = panel@(main@)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'end' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  if ticks = 2 then' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '    g@ = form@("page", 200, 100)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '    control_parent@(g@, p@)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '    control_visible@(g@, 1)' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  end if' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  if ticks = 10 then app_quit()' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  end if' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'end function' >> "$tmpdir/agtrayembed.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'pnl@ = panel@(main@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'inner@ = form@("Inner", 160, 90)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'pb@ = paintbox@(inner@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'control_size@(pb@, 100, 50)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'paintbox_onpaint@(pb@, "on_paint")' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'control_parent@(inner@, pnl@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'control_visible@(inner@, 1)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'paints = 0' 'painted = 0' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agreshow.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks) + ", painted " + str$(painted)' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'end' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'function on_paint(s@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  paints = paints + 1' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'end function' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  if ticks = 2 then' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    x = control_free(pnl@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    form_show@(inner@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  end if' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  if ticks = 4 then form_close@(main@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  if ticks = 6 then' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    paints = 0' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    control_invalidate@(pb@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  end if' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  if ticks = 10 then' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    if paints > 0 then painted = 1' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    form_close@(inner@)' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  end if' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agreshow.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  end if' >> "$tmpdir/agreshow.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'end function' >> "$tmpdir/agreshow.bas"
printf '%s\n' 'main@ = form@("main", 500, 400)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'p@ = panel@(main@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'g@ = form@("page", 200, 100)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'gb@ = button@(g@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'button_onclick@(gb@, "on_gb")' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'end' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'function on_gb(s@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  control_parent@(g@, p@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  control_visible@(g@, 1)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'end function' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  if ticks = 2 then button_click@(gb@)' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  if ticks = 10 then app_quit()' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  end if' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'end function' >> "$tmpdir/agtrayheld.bas"
printf '%s\n' 'main@ = form@("Main", 300, 200)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'pnl@ = panel@(main@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'pb@ = button@(pnl@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'button_onclick@(pb@, "on_pb")' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'inner@ = form@("Inner", 160, 90)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'control_parent@(inner@, pnl@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'control_visible@(inner@, 1)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'holder@ = form@("Holder", 300, 200)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'hp@ = panel@(holder@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'ticks = 0' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'timer_interval@(t@, 100)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'app_run()' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'println "app_run ended at tick " + str$(ticks)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'end' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'function on_pb(s@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  x = control_free(pnl@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  form_show@(inner@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  control_visible@(main@, 0)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  control_parent@(inner@, hp@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'end function' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  ticks = ticks + 1' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  if ticks = 2 then button_click@(pb@)' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  if ticks = 30 then' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '    println "watchdog: app_run still running at tick 30"' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '    app_quit()' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  end if' >> "$tmpdir/agviewleave.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'end function' >> "$tmpdir/agviewleave.bas"
printf '%s\n' 'main@ = form@("main", 300, 200)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'dlg@ = form@("options", 300, 200)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'dp@ = panel@(dlg@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'd1@ = radiobutton@(dp@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'd2@ = radiobutton@(dp@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'radio_checked@(d1@, 1)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'sess = 0' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 't@ = timer@()' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_interval@(t@, 200)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_ontimer@(t@, "on_t")' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_enabled@(t@, 1)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'tw@ = timer@()' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_interval@(tw@, 8000)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_ontimer@(tw@, "on_wd")' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'timer_enabled@(tw@, 1)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'form_show@(main@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'r = form_showmodal(dlg@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'radio_checked@(d2@, 1)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'r = form_showmodal(dlg@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'println "after: d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@))' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'end' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'function on_t(s@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  if form_visible(dlg@) = 0 then return 0' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  sess = sess + 1' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  println "session " + str$(sess) + ": d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@))' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  form_modalresult@(dlg@, 1)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'end function' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'function on_wd(s@)' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  println "watchdog"' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  end' >> "$tmpdir/agradioshow.bas"
printf '%s\n' '  return 0' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'end function' >> "$tmpdir/agradioshow.bas"
printf '%s\n' 'dlg@ = form@("options", 300, 200)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'dp@ = panel@(dlg@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'd1@ = radiobutton@(dp@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'd2@ = radiobutton@(dp@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'radio_checked@(d1@, 1)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'form_show@(dlg@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'x = app_processmessages()' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'form_close@(dlg@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'x = app_processmessages()' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'radio_checked@(d2@, 1)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'd3@ = radiobutton@(dp@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'radio_checked@(d3@, 1)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'radio_checked@(d2@, 1)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'form_show@(dlg@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'x = app_processmessages()' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'println "re-shown: d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@)) + " d3=" + str$(radio_checked(d3@))' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'form_close@(dlg@)' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'x = app_processmessages()' >> "$tmpdir/agradioplain.bas"
printf '%s\n' 'end' >> "$tmpdir/agradioplain.bas"
if platform_display; then
  okAG=0
  # xvfb-run runs the program with 2>&1, so stdout and stderr arrive as ONE
  # stream however this line redirects them: a separate stderr file is always
  # empty, and a check that reads it cannot fail (round-6 diff review). Read the
  # merged stream, as AE and AF do, line by line.
  if timeout 60 "${guirun[@]}" "$exe" "$tmpdir/ag.bas" < /dev/null > "$tmpdir/ag.out" 2>&1; then agcode=0; else agcode=$?; fi
  tr -d '\r' < "$tmpdir/ag.out" > "$tmpdir/ag.txt"
  [ "$agcode" -eq 0 ] && grep -qxF -- "ended" "$tmpdir/ag.txt" && grep -qF -- "in the event handler on_t;" "$tmpdir/ag.txt" && ! grep -qF -- "watchdog" "$tmpdir/ag.txt" || { echo "FAIL  AG:the sender freed inside its modal: exit $agcode, got '$(cat "$tmpdir/ag.txt")'"; okAG=1; }
  if timeout 60 "${guirun[@]}" "$exe" "$tmpdir/agend.bas" < /dev/null > "$tmpdir/agend.out" 2>&1; then agcode=0; else agcode=$?; fi
  tr -d '\r' < "$tmpdir/agend.out" > "$tmpdir/agend.txt"
  [ "$agcode" -eq 0 ] && grep -qxF -- "before" "$tmpdir/agend.txt" && ! grep -qF -- "carries on" "$tmpdir/agend.txt" || { echo "FAIL  AG:END inside a modal with close handlers: exit $agcode, got '$(cat "$tmpdir/agend.txt")'"; okAG=1; }
  for agcase in agwiz aglatch agembed agorder agfree agtray aghidden agradio agembfree agembpanel agembhidden agvisible agvisset agmovefree agmoveheld agtrayembed agreshow agtrayheld agviewleave agradioshow agradioplain; do
    if timeout 60 "${guirun[@]}" "$exe" "$tmpdir/$agcase.bas" < /dev/null > "$tmpdir/$agcase.out" 2>&1; then agcode=0; else agcode=$?; fi
    tr -d '\r' < "$tmpdir/$agcase.out" > "$tmpdir/$agcase.txt"
    case "$agcase" in
    agwiz) printf '%s\n' "app_run ended; phase 6, B visible 0" > "$tmpdir/$agcase.want" ;;
    aglatch) printf '%s\n' "dialog answered 1" "app_run ended; phase 8, main visible 0" > "$tmpdir/$agcase.want" ;;
    agembed) printf '%s\n' 'app_run ended at tick 2, inner visible 1' > "$tmpdir/$agcase.want" ;;
    agorder) printf '%s\n' 'app_run ended at tick 2' > "$tmpdir/$agcase.want" ;;
    agfree) printf '%s\n' 'app_run ended at tick 2' > "$tmpdir/$agcase.want" ;;
    agtray) printf '%s\n' 'app_run ended at tick 10' > "$tmpdir/$agcase.want" ;;
    aghidden) printf '%s\n' 'app_run ended at tick 10, onclose ran 1' > "$tmpdir/$agcase.want" ;;
    agradio) printf '%s\n' 'after: r2 0, modal answered 1' > "$tmpdir/$agcase.want" ;;
    agembfree) printf '%s\n' 'app_run ended at tick 2, inner visible 0' > "$tmpdir/$agcase.want" ;;
    agembpanel) printf '%s\n' 'app_run ended at tick 4, inner visible 0' > "$tmpdir/$agcase.want" ;;
    agmovefree) printf '%s\n' 'app_run ended at tick 2, main visible 0' > "$tmpdir/$agcase.want" ;;
    agmoveheld) printf '%s\n' 'app_run ended at tick 5, main visible 0' > "$tmpdir/$agcase.want" ;;
    agtrayembed) printf '%s\n' 'app_run ended at tick 10' > "$tmpdir/$agcase.want" ;;
    agreshow) printf '%s\n' 'app_run ended at tick 10, painted 1' > "$tmpdir/$agcase.want" ;;
    agtrayheld) printf '%s\n' 'app_run ended at tick 10' > "$tmpdir/$agcase.want" ;;
    agviewleave) printf '%s\n' 'app_run ended at tick 2' > "$tmpdir/$agcase.want" ;;
    agembhidden) printf '%s\n' 'app_run ended at tick 2' > "$tmpdir/$agcase.want" ;;
    agvisible) printf '%s\n' 'app_run ended at tick 2, main visible 0' > "$tmpdir/$agcase.want" ;;
    agvisset) printf '%s\n' 'app_run ended at tick 2, main visible 0' > "$tmpdir/$agcase.want" ;;
    agradioshow) printf '%s\n' 'session 1: d1=1 d2=0' 'session 2: d1=0 d2=1' 'after: d1=0 d2=1' > "$tmpdir/$agcase.want" ;;
    agradioplain) printf '%s\n' 're-shown: d1=0 d2=1 d3=0' > "$tmpdir/$agcase.want" ;;
    esac
    [ "$agcode" -eq 0 ] && cmp -s "$tmpdir/$agcase.txt" "$tmpdir/$agcase.want" || { echo "FAIL  AG:$agcase -- want '$(cat "$tmpdir/$agcase.want")': exit $agcode, got '$(cat "$tmpdir/$agcase.txt")'"; okAG=1; }
  done
  if [ "$okAG" -eq 0 ]; then echo 'PASS  AG:a modal session frees nothing its opener stands on, ends with the last window, and END reports no fault'
  else fail=1; fi
else
  echo 'SKIP  AG:the modal session in a real loop (no display to give it: see scripts/lib/platform.sh)'
fi

# --- AH: ROUND 7, A LONG LINE IS ONE LINE --------------------------------------
# The twin of block AH in scripts/test.ps1, whose comment carries the defect: on
# Windows a typed line longer than one 8192-unit console read arrived as two
# INPUT lines, and a character outside the BMP split by the read as two U+FFFD.
# The console half of that block (key events, a real console) and its
# cfg_path$-by-exe-name half are Windows only: a Unix terminal hands over bytes,
# and the Linux name stays the bytes on disk. What both systems share is
# the line reader for stdin that is not a Windows console, and this pins it on
# the same shape: 10000 'a' and U+1F600 (F0 9F 98 80) on one line, 'z' on the
# next. Expected, counted rather than run: 10004 bytes ending 61 f09f9880, then z.
okAH=0
printf '%s\n' 'input a$' 'println str$(bytelen(a$)) + " " + hex_encode$(right$(a$, 2))' 'input b$' 'println b$' > "$tmpdir/ahline.bas"
{ head -c 10000 /dev/zero | tr '\0' a; printf '\360\237\230\200\nz\n'; } > "$tmpdir/ahline.in"
if ahgot="$("$exe" "$tmpdir/ahline.bas" < "$tmpdir/ahline.in" 2>&1)"; then ahcode=0; else ahcode=$?; fi
ahwant="$(printf '%s\n' '? 10004 61f09f9880' '? z')"
if [ "$ahcode" -eq 0 ] && [ "$(printf '%s' "$ahgot" | tr -d '\r')" = "$ahwant" ]; then
  echo 'PASS  AH:a long line with a character outside the BMP is one INPUT line'
else
  echo "FAIL  AH:a long line: exit $ahcode, got '$(printf '%s' "$ahgot" | head -c 200)'"; okAH=1; fail=1
fi
# ROUND 8 (2026-10-11): ONE KEYBOARD MODEL, and INPUT and the key functions
# reading one keyboard. On a terminal -- a pty here, python's pty module --
# tests/console_input_test.py pins the Unix half: a line read after getkey$
# is in line mode and stops AT its Enter (a key typed in the same burst as the
# Enter went into the line reader's buffer, where inkey$ never saw it), and a
# key that is not UTF-8 is U+FFFD (it was the raw bytes). Its header carries
# the defects and the expected values; this is the same script the Windows
# block AH runs, which answers the Windows half there. The python's exit code
# is read on its own line, never through a pipe.
# ROUND 9 (2026-10-11) added the Unix cases that were missing: keys queued
# while the program was busy are one key each (an escape sequence took every
# byte waiting), a key split across two reads is one key (nothing waited for
# its rest), keys typed ahead of INPUT are edited and echoed (DEL landed in
# the line as a byte), and Ctrl+C in getkey$ leaves ECHO and ICANON on.
# ROUND 10 (2026-10-11) added: a line typed ahead is edited as the live line
# discipline edits it -- word erase over a non-ASCII letter, IUTF8 and ICANON
# off, a Tab rubbed out from where the prompt ended; a pasted megabyte read by
# a getkey$ loop inside 20 s (it took 21 to 84: the queue was quadratic); and
# Ctrl+Z then fg under bash and under dash -- the terminal put back while the
# job is stopped, raw mode re-applied after fg. These Linux cases were written
# on Windows, where wsl was refused to the fixer, and first ran after merge.
if python3 "$root/tests/console_input_test.py" "$exe" > "$tmpdir/ahkeys.out" 2>&1; then ahkcode=0; else ahkcode=$?; fi
if [ "$ahkcode" -eq 0 ] && grep -c '^PASS' "$tmpdir/ahkeys.out" > /dev/null; then
  echo 'PASS  AH:on a terminal, a line after a key function is the line, and a key that is not UTF-8 is U+FFFD'
else
  echo "FAIL  AH:keyboard on a pty (exit $ahkcode):"; sed 's/^/        /' "$tmpdir/ahkeys.out"; okAH=1; fail=1
fi

# --- AI: ROUND 9, THE CONTACT MANAGER WITHOUT A SANDBOX, THROUGH REAL LINKS ----
# scripts/test-examples runs examples/contact_manager.bas's self-test under
# --sandbox, and there the SQLite package opens no file through a link at all --
# so on Linux its check that the journal judged is the one SQLite would roll back
# (beside a link's TARGET, which SQLite names: sqlite_name$) held with that
# judging REMOVED: round 9 measured the mutant at 205 of 205 sandboxed, and 203
# of 205 without the sandbox, which nothing ran. Nor can a BASIC program make a
# link, so a backup through one onto a journal's name was reached by no check on
# either system. This block runs the self-test with NO sandbox, and with
# PHOSPHOR_SELFTEST_LINKS naming a folder that holds two real symbolic links,
# each leading to no file yet: tojournal.db -> other.db-journal (a backup or a
# database there would land on another database's journal name) and tohot.db ->
# hot.db (the self-test makes hot.db: another program's file with a hot
# journal). The folder is named as `cd -P` names it, which is how SQLite names
# a file reached through a link. Its own TMPDIR keeps the self-test's fixed
# scratch names out of every other run's way. Expected: every check passes, and
# the count is the golden's plus the seven checks the self-test runs only when
# that variable is set. The twin is block AI of scripts/test.ps1.
# ROUND 10 judged names by what they ARE, and the same folder now holds what
# that is checked on: longlinkname.database -> victim.db-journal (a link to no
# file), toown.db -> own.db (the self-test leaves its own crashed file there),
# an empty truncvictim.db-journal with tojrn.db -> it (on Windows its 8.3 alias
# stands where this link does), and a FIFO, pipe.db: round 10 measured the
# program blocked for ever opening one at either door, past every limit.
okAI=0
aidir="$(cd -P "$tmpdir" && pwd)/ai"
mkdir -p "$aidir/temp"
ln -s "$aidir/other.db-journal" "$aidir/tojournal.db"
ln -s "$aidir/hot.db" "$aidir/tohot.db"
ln -s "$aidir/victim.db-journal" "$aidir/longlinkname.database"
ln -s "$aidir/own.db" "$aidir/toown.db"
: > "$aidir/truncvictim.db-journal"
ln -s "$aidir/truncvictim.db-journal" "$aidir/tojrn.db"
mkfifo "$aidir/pipe.db"
aigolden="$(tr -d '\r' < "$root/examples/contact_manager.expected")"
aiwant=""
if [ "$(printf '%s\n' "$aigolden" | sed -n 2p)" = "failed: 0" ]; then
  ain="$(printf '%s\n' "$aigolden" | sed -n 1p | sed -n 's/^passed: \([0-9][0-9]*\)$/\1/p')"
  if [ -n "$ain" ]; then aiwant="$(printf 'passed: %s\nfailed: 0' "$((ain + 7))")"; fi
fi
if [ ! -p "$aidir/pipe.db" ]; then
  echo "FAIL  AI:mkfifo made no FIFO at $aidir/pipe.db"; okAI=1; fail=1
elif [ -z "$aiwant" ]; then
  echo "FAIL  AI:examples/contact_manager.expected is not 'passed: N / failed: 0'"; okAI=1; fail=1
elif platform_display; then
  if aigot="$(PHOSPHOR_SELFTEST=1 PHOSPHOR_SELFTEST_LINKS="$aidir" TMPDIR="$aidir/temp" timeout 300 "${guirun[@]}" "$exe" run "$root/examples/contact_manager.bas" < /dev/null 2>&1)"; then aicode=0; else aicode=$?; fi
  if [ "$aicode" -eq 0 ] && [ "$(printf '%s' "$aigot" | tr -d '\r')" = "$aiwant" ]; then
    echo 'PASS  AI:the contact manager judges the journal beside a link'"'"'s target, refuses a backup or a database through a link onto a journal or into a FIFO, and opens its own file through a link whole'
  else
    echo "FAIL  AI:the contact manager without a sandbox, through real links: exit $aicode, want '$(printf '%s' "$aiwant" | tr '\n' '/')', got:"
    printf '%s\n' "$aigot" | sed 's/^/        /'; okAI=1; fail=1
  fi
else
  echo 'SKIP  AI:the contact manager through real links (no display to give it: see scripts/lib/platform.sh)'
fi

# --- AJ: include, THROUGH THE HOST ---------------------------------------------
# See the twin in test.ps1.
if python3 "$root/tests/include_host_test.py" "$exe" > "$tmpdir/aj.out" 2>&1; then
  echo 'PASS  AJ:a program of several files runs, compiles, packs and debugs, each line named by its own file'
else
  echo 'FAIL  AJ:include through the host'; sed 's/^/        /' "$tmpdir/aj.out"; fail=1
fi

# --- AK: phosphor profile ------------------------------------------------------
if python3 "$root/tests/profile_test.py" "$exe" > "$tmpdir/ak.out" 2>&1; then
  echo 'PASS  AK:phosphor profile counts what each line ran, and leaves the output alone'
else
  echo 'FAIL  AK:phosphor profile'; sed 's/^/        /' "$tmpdir/ak.out"; fail=1
fi

# --- AL: phosphor serve --------------------------------------------------------
if python3 "$root/tests/serve_test.py" "$exe" > "$tmpdir/al.out" 2>&1; then
  echo 'PASS  AL:phosphor serve answers requests, refuses malformed ones, and outlives its programs and clients'
else
  echo 'FAIL  AL:phosphor serve'; sed 's/^/        /' "$tmpdir/al.out"; fail=1
fi

# --- AM: a server that hangs up -------------------------------------------------
if python3 "$root/tests/http_hangup_test.py" "$exe" > "$tmpdir/am.out" 2>&1; then
  echo 'PASS  AM:a server that hangs up mid-upload is an http_status of 0, not the end of the program'
else
  echo 'FAIL  AM:a server that hangs up mid-upload'; sed 's/^/        /' "$tmpdir/am.out"; fail=1
fi

# --- AO: phosphor look ----------------------------------------------------------
if python3 "$root/tests/look_test.py" "$exe" > "$tmpdir/ao.out" 2>&1; then
  echo 'PASS  AO:phosphor look pictures a game and a window that nobody sees, and ends them'
  grep '^SKIP' "$tmpdir/ao.out" || true
else
  echo 'FAIL  AO:phosphor look'; sed 's/^/        /' "$tmpdir/ao.out"; fail=1
fi

# --- AN: a bundle for the Finder (macOS only) -----------------------------------
# `pack x.pbc Name.app` writes a folder macOS takes for an application. Asked of
# the system's own tools: the signature covers the bundle, the property list
# parses, and the program inside runs. A second pack onto it is refused or whole,
# and a refused one leaves nothing behind.
if [ "$(uname -s)" = Darwin ]; then
  okAN=0; anapp="$tmpdir/An App.app"
  an_fail() { echo "FAIL  AN:$1"; okAN=1; fail=1; }
  "$exe" pack "$tmpdir/args.pbc" "$anapp" < /dev/null > "$tmpdir/an.out" 2>&1 || an_fail "pack exit $?: $(cat "$tmpdir/an.out")"
  codesign --verify --strict "$anapp" 2> "$tmpdir/an.out" || an_fail "codesign: $(cat "$tmpdir/an.out")"
  plutil -lint -s "$anapp/Contents/Info.plist" || an_fail "Info.plist does not parse"
  anexe="$anapp/Contents/MacOS/$(plutil -extract CFBundleExecutable raw -o - "$anapp/Contents/Info.plist")"
  if angot="$("$anexe" one < /dev/null 2>/dev/null)"; then ancode=0; else ancode=$?; fi
  [ "$ancode" -eq 0 ] && [ "$(printf '%s\n' "$angot" | sed -n 3p)" = one ] || an_fail "the program inside: exit $ancode, said '$angot'"
  printf 'not bytecode' > "$tmpdir/an.bad"
  if "$exe" pack "$tmpdir/an.bad" "$tmpdir/bad.app" < /dev/null > /dev/null 2>&1; then an_fail 'packed a file that is no bytecode'; fi
  [ ! -e "$tmpdir/bad.app" ] || an_fail 'a refused pack left a bundle behind'
  [ "$okAN" -eq 0 ] && echo 'PASS  AN:pack makes a signed bundle macOS accepts, and leaves none behind when it refuses'
fi

runner_done=1
exit "$fail"
