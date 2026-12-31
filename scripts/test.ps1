<#
.SYNOPSIS
  Builds Phosphor, runs the skeleton smoke test, and byte-compares the output
  against the golden file -- through BOTH non-console output paths.

.DESCRIPTION
  The host has two byte-exact output paths and one console path:
    A. --out <file>       -> TFileStream (used by tools/tests)
    B. redirected stdout  -> raw bytes to the stdout handle (pipe/file)
    (console stdout       -> WriteConsoleW; can only be checked on a real
                             terminal, so it is verified by hand with --diag.)
  This script checks A and B. B is captured with cmd redirection, not
  PowerShell's, because PowerShell re-encodes a native program's stdout and
  would defeat a byte comparison.

  Discipline: a check is only trustworthy once seen to fail. Pass -ProveFailure
  to corrupt the expectation and confirm both comparisons report FAIL.
#>
# [CmdletBinding()] WAS HERE AND IS DELIBERATELY GONE. It does refuse an unknown
# named parameter, but with PowerShell's own wording and EXIT 1 -- the same code a
# genuinely failed suite uses, so a caller cannot tell "you typed the flag wrong"
# from "the tests failed". Without it the stragglers land in $args and the shared
# helper answers exit 2 with the same sentence its bash twin says. Measured
# 2026-09-15; see scripts/lib/runner.sh for the defect this pair exists to stop.
param(
    [switch] $ProveFailure
)

. (Join-Path $PSScriptRoot 'lib/runner.ps1')
Assert-RunnerArgs 'test.ps1' prove $args


$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

& (Join-Path $here 'build.ps1')
if ($LASTEXITCODE -ne 0) { throw "build failed (exit $LASTEXITCODE)" }

$exe      = Join-Path $root 'bin\phosphor.exe'
$bas      = Join-Path $root 'tests\skeleton\hello.bas'
$expected = Join-Path $root 'tests\skeleton\hello.expected'
# Every scratch path in this script hangs off $tmp, and $tmp is a per-PROCESS
# directory rather than the shared user TEMP. Fixed names directly under TEMP
# meant two runs at once -- two worktrees, two agents -- clobbered each other's
# output and died on a file lock, which reads exactly like a test failure. The
# bash twin has always used mktemp.
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "phosphor-run-$PID"
if (-not (Test-Path $tmp)) { New-Item -ItemType Directory -Path $tmp | Out-Null }

# `Get-Content -Raw` answers $null for an EMPTY file, and $null.Trim() throws a
# null-reference that $ErrorActionPreference = 'Stop' turns into a dead run. Every
# caller here reads the stderr of something that may have said nothing at all.
function Read-Text([string] $path) {
    if (-not (Test-Path $path)) { return '' }
    $raw = Get-Content -Raw $path
    if ($null -eq $raw) { return '' }
    return $raw.Trim()
}

# NOT removed at the end, and that is a decision rather than an oversight. Emptying
# it would take a recursive removal, which this tree forbids outright -- it lost
# thirteen working copies to one. Three cleanups were written and measured here on
# 2026-09-11: one sat after `exit` and was dead code; one used Remove-Item, which
# PROMPTS on a non-empty directory and hung a run for an hour with no console to
# answer it; one used Directory.Delete, which is correct rmdir and therefore
# removed nothing, because this directory always holds the run's scratch. A few
# kilobytes under TEMP is the operating system's to reclaim. The directory earns
# its keep by isolating concurrent runs, which is what it was added for.
$outA     = Join-Path $tmp 'phosphor_hello.A.actual'
$outB     = Join-Path $tmp 'phosphor_hello.B.actual'

$expectedBytes = [System.IO.File]::ReadAllBytes($expected)
if ($ProveFailure) {
    $expectedBytes = $expectedBytes.Clone()
    $expectedBytes[0] = $expectedBytes[0] -bxor 0x20
    Write-Host 'ProveFailure: expectation corrupted on purpose' -ForegroundColor Yellow
}

function Format-Hex([byte[]] $b, [int] $max = 48) {
    ($b | Select-Object -First $max | ForEach-Object { $_.ToString('x2') }) -join ' '
}
function Test-Golden([string] $label, [string] $actualPath, [byte[]] $exp) {
    $act = [System.IO.File]::ReadAllBytes($actualPath)
    $same = $act.Length -eq $exp.Length
    if ($same) {
        for ($i = 0; $i -lt $act.Length; $i++) {
            if ($act[$i] -ne $exp[$i]) { $same = $false; break }
        }
    }
    if ($same) {
        Write-Host ("PASS  {0}  ({1} bytes match golden)" -f $label, $act.Length) -ForegroundColor Green
    } else {
        Write-Host ("FAIL  {0}  output does not match golden" -f $label) -ForegroundColor Red
        Write-Host ("  expected ({0} B): {1}" -f $exp.Length, (Format-Hex $exp))
        Write-Host ("  actual   ({0} B): {1}" -f $act.Length, (Format-Hex $act))
    }
    return $same
}

# A. --out file path
& $exe 'run' $bas '--out' $outA
if ($LASTEXITCODE -ne 0) { throw "runner (--out) exited $LASTEXITCODE" }

# B. redirected stdout path, captured with cmd so bytes are not re-encoded.
cmd /c "`"$exe`" run `"$bas`" > `"$outB`""
if ($LASTEXITCODE -ne 0) { throw "runner (stdout redirect) exited $LASTEXITCODE" }

# C. packed standalone executable. pack takes COMPILED bytecode, so the pipeline
#    is compile-then-pack: run the result with no arguments and compare, which
#    proves the .pbc rides in the binary.
$pbc     = Join-Path $tmp 'phosphor_hello.pbc'
$packExe = Join-Path $tmp 'phosphor_hello_packed.exe'
$outC    = Join-Path $tmp 'phosphor_hello.C.actual'
& $exe 'compile' $bas $pbc
if ($LASTEXITCODE -ne 0) { throw "compile exited $LASTEXITCODE" }
& $exe 'pack' $pbc $packExe
if ($LASTEXITCODE -ne 0) { throw "pack exited $LASTEXITCODE" }
cmd /c "`"$packExe`" > `"$outC`""
if ($LASTEXITCODE -ne 0) { throw "packed exe exited $LASTEXITCODE" }

# D. packed with --no-console: the choice is BAKED INTO THE FILE, because a packed
#    program ignores its command line. Redirected output must be untouched by it --
#    a windowed program with no console still writes its log.
$packExeD = Join-Path $tmp 'phosphor_hello_packed_noconsole.exe'
$outD     = Join-Path $tmp 'phosphor_hello.D.actual'
& $exe 'pack' '--no-console' $pbc $packExeD
if ($LASTEXITCODE -ne 0) { throw "pack --no-console exited $LASTEXITCODE" }
cmd /c "`"$packExeD`" > `"$outD`""
if ($LASTEXITCODE -ne 0) { throw "packed --no-console exe exited $LASTEXITCODE" }

Write-Host ''
$okA = Test-Golden 'A:--out        ' $outA $expectedBytes
$okB = Test-Golden 'B:stdout-redir ' $outB $expectedBytes
$okC = Test-Golden 'C:packed       ' $outC $expectedBytes
$okD = Test-Golden 'D:packed-noconsole' $outD $expectedBytes

# The trailer has to be the VERSIONED one, or there is nowhere for a flag to live
# and the stub would be reading a format it was not told about.
$okE = $true
foreach ($f in @($packExe, $packExeD)) {
    $b = [IO.File]::ReadAllBytes($f)
    $magic = [Text.Encoding]::ASCII.GetString($b, $b.Length - 8, 8)
    if ($magic -ne 'PHOSPBC2') {
        Write-Host ("FAIL  trailer: {0} ends with '{1}', wanted 'PHOSPBC2'" -f (Split-Path -Leaf $f), $magic) -ForegroundColor Red
        $okE = $false
    }
}
if ($okE) { Write-Host "PASS  E:trailer        (both packed files carry a v2 trailer)" -ForegroundColor Green }

# F. pack REFUSES source. The rule is only real if something fails when it is
#    broken, and the message has to name the two commands that were meant.
$refuseOut = Join-Path $tmp 'phosphor_pack_refuse.txt'
cmd /c "`"$exe`" pack `"$bas`" `"$(Join-Path $tmp 'never.exe')`" > `"$refuseOut`" 2>&1"
$refuseCode = $LASTEXITCODE
$refuseText = Get-Content -Raw $refuseOut
$okF = ($refuseCode -eq 2) -and ($refuseText -like '*not a .pbc*') -and ($refuseText -like '*phosphor compile*')
if ($okF) { Write-Host "PASS  F:pack refuses source (exit 2, and says how to compile)" -ForegroundColor Green }
else {
    Write-Host ("FAIL  F:pack refuses source (exit {0})" -f $refuseCode) -ForegroundColor Red
    Write-Host ("        {0}" -f ($refuseText -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# G. A name no host built from this binary can provide. The COMPILER cannot judge
#    that -- it has no registry, which is what lets one .pbc run on hosts with
#    different packages -- but PACK can, because the executable it writes carries
#    this very binary as its stub.
$badBas = Join-Path $tmp 'phosphor_badname.bas'
Set-Content -LiteralPath $badBas -Encoding ascii -Value @(
    'println "before"',
    'x = no_such_function_anywhere(1)'
)
$badPbc = Join-Path $tmp 'phosphor_badname.pbc'
$checkOut = Join-Path $tmp 'phosphor_badname.check.txt'

# compile alone must NOT complain: late binding is the point.
cmd /c "`"$exe`" compile `"$badBas`" `"$badPbc`" > `"$checkOut`" 2>&1"
$okG1 = ($LASTEXITCODE -eq 0) -and ((Get-Content -Raw $checkOut) -eq $null -or (Get-Content -Raw $checkOut).Trim() -eq '')

# compile --check must WARN and still succeed, and still write the file.
cmd /c "`"$exe`" compile --check `"$badBas`" `"$badPbc`" > `"$checkOut`" 2>&1"
$checkText = Get-Content -Raw $checkOut
$okG2 = ($LASTEXITCODE -eq 0) -and (Test-Path $badPbc) -and
        ($checkText -like '*warning*') -and ($checkText -like '*no_such_function_anywhere*')

# pack must REFUSE it, name it, and write no executable.
$neverExe = Join-Path $tmp 'phosphor_never.exe'
if (Test-Path $neverExe) { Remove-Item $neverExe -Force }
cmd /c "`"$exe`" pack `"$badPbc`" `"$neverExe`" > `"$checkOut`" 2>&1"
$packCode = $LASTEXITCODE
$packText = Get-Content -Raw $checkOut
$okG3 = ($packCode -eq 1) -and ($packText -like '*no_such_function_anywhere*')

$okG = $okG1 -and $okG2 -and $okG3
if ($okG) { Write-Host "PASS  G:name check     (compile is silent, --check warns, pack refuses)" -ForegroundColor Green }
else {
    Write-Host "FAIL  G:name check" -ForegroundColor Red
    Write-Host ("        compile silent={0}  --check warned={1}  pack refused={2}" -f $okG1, $okG2, $okG3) -ForegroundColor DarkGray
    Write-Host ("        last output: {0}" -f ($packText -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# G2. A CALL WITH ITS PARENTHESES LEFT OFF, USED AS A VALUE (ledger r1). It
#     compiles -- whether a name is a function depends on the host -- so plain
#     `compile` stays silent and `--check` names it, with the line it is first
#     read on. The fixture's line numbers are its own text, counted here:
#       2 `p$ = date$`   a library function read bare      -> reported, line 2
#       3 `d$ = date$()` the call                          -> not a second report
#       4-5 `now`        ASSIGNED, so the program's own variable -> not reported
#       6 `g$ = greet$`  the program's own function bare   -> reported, line 6
#       7 `nobodyset`    read, never assigned, NOT a function -> not reported
$r1Bas = Join-Path $tmp 'phosphor_r1.bas'
Set-Content -LiteralPath $r1Bas -Encoding ascii -Value @(
    'rem r1: a call with its parentheses left off, used as a value',
    'p$ = date$',
    'd$ = date$()',
    'now = 3',
    'println now',
    'g$ = greet$',
    'q = nobodyset + 1',
    'function greet$()',
    '  return "hi"',
    'endfunction'
)
$r1Pbc = Join-Path $tmp 'phosphor_r1.pbc'
$r1Out = Join-Path $tmp 'phosphor_r1.txt'
cmd /c "`"$exe`" compile `"$r1Bas`" `"$r1Pbc`" > `"$r1Out`" 2>&1"
$r1Plain = Read-Text $r1Out
$okR1a = ($LASTEXITCODE -eq 0) -and ($r1Plain.Trim() -eq '')
cmd /c "`"$exe`" compile --check `"$r1Bas`" `"$r1Pbc`" > `"$r1Out`" 2>&1"
$r1Code = $LASTEXITCODE
$r1Text = Read-Text $r1Out
$okR1b = ($r1Code -eq 0) -and (Test-Path $r1Pbc) -and
         ($r1Text -clike '*2 name(s) read as a variable that nothing assigns*') -and
         ($r1Text -clike '*    date$   (first read at line 2) -- did you mean date$()?*') -and
         ($r1Text -clike '*    greet$   (first read at line 6) -- did you mean greet$()?*') -and
         (-not ($r1Text -clike '*    now   (first read*')) -and
         (-not ($r1Text -clike '*nobodyset*'))
if ($okR1a -and $okR1b) { Write-Host "PASS  G2:a bare call used as a value (compile is silent, --check names it and its line)" -ForegroundColor Green }
else {
    Write-Host ("FAIL  G2:bare call  (compile silent={0}  --check named={1}, exit {2})" -f $okR1a, $okR1b, $r1Code) -ForegroundColor Red
    Write-Host ("        {0}" -f ($r1Text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# H/I. A COMMAND THAT CANNOT WRITE ITS OUTPUT MUST SAY SO. `compile` and `pack`
#      used to exit 0 with zero bytes on both streams and no file produced, so a
#      build script that checked the exit code was told the artifact existed and
#      the next step packed or ran a stale one. Two shapes that fail for two
#      different OS reasons, because one of them passing is not the rule.
$hi = Join-Path $tmp 'phosphor_unwritable'
if (Test-Path $hi) { Remove-Item $hi -Recurse -Force }
New-Item -ItemType Directory -Force $hi | Out-Null
New-Item -ItemType Directory -Force (Join-Path $hi 'adir') | Out-Null
$hiOut = Join-Path $tmp 'phosphor_unwritable.txt'

function Test-Unwritable([string] $verb, [string] $inFile, [string] $shape, [string] $target) {
    cmd /c "`"$exe`" $verb `"$inFile`" `"$target`" > `"$hiOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $hiOut
    if ($null -eq $text) { $text = '' }
    $ok = ($code -ne 0) -and ($text -like '*cannot write to*') -and (-not (Test-Path -PathType Leaf $target))
    if (-not $ok) {
        Write-Host ("        {0} / {1}: exit {2}, said '{3}'" -f $verb, $shape, $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
    return $ok
}

$okH = (Test-Unwritable 'compile' $bas 'missing directory' (Join-Path $hi 'nodir\x.pbc')) -and
       (Test-Unwritable 'compile' $bas 'output is a directory' (Join-Path $hi 'adir'))
if ($okH) { Write-Host "PASS  H:compile unwritable (exit<>0, names the path, writes nothing)" -ForegroundColor Green }
else { Write-Host "FAIL  H:compile unwritable output is silent" -ForegroundColor Red }

$okI = (Test-Unwritable 'pack' $pbc 'missing directory' (Join-Path $hi 'nodir\app.exe')) -and
       (Test-Unwritable 'pack' $pbc 'output is a directory' (Join-Path $hi 'adir'))
if ($okI) { Write-Host "PASS  I:pack unwritable    (exit<>0, names the path, writes nothing)" -ForegroundColor Green }
else { Write-Host "FAIL  I:pack unwritable output is silent" -ForegroundColor Red }

# J. A PACKED EXECUTABLE WHOSE PAYLOAD WILL NOT VERIFY MUST REFUSE, NOT PROMPT.
#    It used to fall through to the CLI, and the CLI with no arguments is an
#    interactive BASIC prompt that runs whatever is typed and never ends by
#    itself: a corrupted or tampered MyApp.exe handed a user a shell, and every
#    script that shipped it saw exit 0.
#
#    The three damaged files are built by SPLICING two genuinely packed
#    executables, so no byte pattern has to be guessed: both carry an intact
#    PHOSPBC2 magic -- the file still says "I am a packed application" -- and
#    only the trailer's description of the payload is wrong.
$basB = Join-Path $tmp 'phosphor_second.bas'
Set-Content -LiteralPath $basB -Encoding ascii -Value 'println "a second program, with different bytes and a different length"'
$pbcB = Join-Path $tmp 'phosphor_second.pbc'
$exeB = Join-Path $tmp 'phosphor_second_packed.exe'
& $exe 'compile' $basB $pbcB
if ($LASTEXITCODE -ne 0) { throw "compile (second) exited $LASTEXITCODE" }
& $exe 'pack' $pbcB $exeB
if ($LASTEXITCODE -ne 0) { throw "pack (second) exited $LASTEXITCODE" }

$bytesA = [IO.File]::ReadAllBytes($packExe)
$bytesB = [IO.File]::ReadAllBytes($exeB)
function New-Damaged([string] $path, [int] $keep, [byte[]] $tail) {
    $fs = [IO.File]::Create($path)
    try { $fs.Write($bytesA, 0, $keep); $fs.Write($tail, 0, $tail.Length) } finally { $fs.Close() }
}
function Tail([byte[]] $b, [int] $n) {
    $t = New-Object byte[] $n; [Array]::Copy($b, $b.Length - $n, $t, 0, $n); return $t
}
$dmg1 = Join-Path $tmp 'phosphor_damaged_trailer.exe'   # the whole trailer from B
$dmg2 = Join-Path $tmp 'phosphor_damaged_cksum.exe'     # only the checksum from B
$dmg3 = Join-Path $tmp 'phosphor_damaged_flags.exe'     # flag bits this build has never defined
New-Damaged $dmg1 ($bytesA.Length - 32) (Tail $bytesB 32)
New-Damaged $dmg2 ($bytesA.Length - 16) ((Tail $bytesB 16)[0..3] + (Tail $bytesA 12))
New-Damaged $dmg3 ($bytesA.Length - 12) (([byte[]](0xFF,0xFF,0xFF,0xFF)) + (Tail $bytesA 8))
# AN OFFSET AND A SIZE WHOSE SUM OVERFLOWS (round 2 of the adversarial loop,
# 2026-10-09). The bounds check added them in an Int64: 2^63-1 + 1 wraps to the
# most negative value, which is "less than the file", so the check passed and
# the read at offset 2^63-1 raised -- exit 3, an unhandled exception, where the
# file is simply corrupt. The second shape wraps the other way round: offset 1,
# size 2^63-1. Little-endian, as WLE64 writes them; the checksum, flags and magic
# are A's own, so only the two fields under test are wrong.
$dmg4 = Join-Path $tmp 'phosphor_damaged_offwrap.exe'
$dmg5 = Join-Path $tmp 'phosphor_damaged_sizwrap.exe'
$i64max = [BitConverter]::GetBytes([Int64]::MaxValue)
$i64one = [BitConverter]::GetBytes([Int64]1)
New-Damaged $dmg4 ($bytesA.Length - 32) ($i64max + $i64one + (Tail $bytesA 16))
New-Damaged $dmg5 ($bytesA.Length - 32) ($i64one + $i64max + (Tail $bytesA 16))

$okJ = $true
foreach ($d in @(@($dmg1,'trailer'), @($dmg2,'checksum'), @($dmg3,'unknown flags'),
                 @($dmg4,'offset+size overflows (offset 2^63-1)'),
                 @($dmg5,'offset+size overflows (size 2^63-1)'))) {
    cmd /c "`"$($d[0])`" < NUL > `"$hiOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $hiOut
    if ($null -eq $text) { $text = '' }
    # exit 2 is this host's "I will not run: what I was given is wrong", the same
    # code a missing file, an unwritable --out and an unbindable sandbox answer.
    $good = ($code -eq 2) -and ($text -like '*corrupt*') -and ($text -notlike '*REPL*')
    if (-not $good) {
        $okJ = $false
        Write-Host ("        damaged {0}: exit {1}, said '{2}'" -f $d[1], $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
}
if ($okJ) { Write-Host "PASS  J:corrupt payload    (exit 2, says so, never opens a prompt)" -ForegroundColor Green }
else { Write-Host "FAIL  J:corrupt payload falls through to the CLI" -ForegroundColor Red }

# K. THE MIRROR, and it matters as much as J. A file that carries NO evidence of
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
$stubBytes = [IO.File]::ReadAllBytes($exe)
$stubJunk  = Join-Path $tmp 'phosphor_stub_plus_junk.exe'
$junkTail  = [Text.Encoding]::ASCII.GetBytes('not a trailer, just some bytes riding along')
$fsK = [IO.File]::Create($stubJunk)
try { $fsK.Write($stubBytes, 0, $stubBytes.Length); $fsK.Write($junkTail, 0, $junkTail.Length) } finally { $fsK.Close() }

$okK = $true
foreach ($k in @(@($exe,'the stub itself'), @($stubJunk,'the stub with non-trailer bytes appended'))) {
    cmd /c "`"$($k[0])`" < NUL > `"$hiOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $hiOut
    if ($null -eq $text) { $text = '' }
    $good = ($code -eq 0) -and ($text -like '*REPL*')
    if (-not $good) {
        $okK = $false
        Write-Host ("        {0}: exit {1}, said '{2}'" -f $k[1], $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
}
if ($okK) { Write-Host "PASS  K:no magic is the CLI (a bare stub still opens the REPL)" -ForegroundColor Green }
else { Write-Host "FAIL  K:a file with no trailer magic no longer behaves as the CLI" -ForegroundColor Red }

# L. A TRUNCATED PACKED APPLICATION IS A DAMAGED APPLICATION, NOT A BARE STUB.
#    J covers every corruption that leaves the TAIL intact, because the tail was
#    the only place a file said "I am a packed application". Truncation -- an
#    interrupted copy or download, a partial write, an antivirus that cuts a file
#    short, and the commonest corruption there is -- removes exactly those bytes,
#    so the reader found no magic, answered "bare stub" and RunCommandLine opened
#    the REPL with exit 0: a damaged MyApp.exe handing a user a BASIC prompt that
#    runs whatever is typed into it, which is word for word what J exists to
#    refuse. The stub now carries a compiled-in mark in its MIDDLE, where
#    truncation cannot reach, holding the length the packer finished with.
#
#    Each shape asserts its own REASON, not just "corrupt": a refusal that fired
#    for the wrong branch would pass a message-blind check while proving nothing.
function New-Truncated([string] $path, [int] $drop) {
    $fs = [IO.File]::Create($path)
    try { $fs.Write($bytesA, 0, $bytesA.Length - $drop) } finally { $fs.Close() }
}
$trunc4  = Join-Path $tmp 'phosphor_trunc4.exe'
$trunc1  = Join-Path $tmp 'phosphor_trunc1.exe'
$noMagic = Join-Path $tmp 'phosphor_nomagic.exe'
New-Truncated $trunc4 4
New-Truncated $trunc1 1
# The magic overwritten IN PLACE: the same length, so only the mark can tell.
$fsL = [IO.File]::Create($noMagic)
try {
    $fsL.Write($bytesA, 0, $bytesA.Length - 8)
    $fsL.Write([Text.Encoding]::ASCII.GetBytes('XXXXXXXX'), 0, 8)
} finally { $fsL.Close() }

$okL = $true
foreach ($t in @(@($trunc4,'truncated by 4','truncated'),
                 @($trunc1,'truncated by 1','truncated'),
                 @($noMagic,'magic overwritten in place','overwritten'))) {
    cmd /c "`"$($t[0])`" < NUL > `"$hiOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $hiOut
    if ($null -eq $text) { $text = '' }
    $good = ($code -eq 2) -and ($text -like '*corrupt*') -and
            ($text -like "*$($t[2])*") -and ($text -notlike '*REPL*')
    if (-not $good) {
        $okL = $false
        Write-Host ("        {0}: exit {1}, said '{2}'" -f $t[1], $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
}
# AND THE MIRROR OF L, or the length check would be free to refuse everything: an
# intact packed application must still run after being copied somewhere else,
# byte-exact against the same golden as A-D.
$movedApp = Join-Path $tmp 'phosphor_moved_app.exe'
Copy-Item $packExe $movedApp -Force
$outL = Join-Path $tmp 'phosphor_hello.L.actual'
cmd /c "`"$movedApp`" < NUL > `"$outL`""
$movedCode = $LASTEXITCODE
if ($movedCode -ne 0) {
    $okL = $false
    Write-Host ("        an intact packed app, copied elsewhere, exited {0}" -f $movedCode) -ForegroundColor DarkGray
} elseif (-not (Test-Golden 'L:packed, moved ' $outL $expectedBytes)) { $okL = $false }
if ($okL) { Write-Host "PASS  L:truncated payload  (exit 2, says truncated, never opens a prompt)" -ForegroundColor Green }
else { Write-Host "FAIL  L:a truncated packed application falls through to the CLI" -ForegroundColor Red }

# M. `--sandbox ""` MUST REFUSE, exactly as `--sandbox "   "` already did.
#    '' is the encoding for "no sandbox was asked for" AND what an operator hands
#    over when they write `phosphor --sandbox "$RUNDIR" untrusted.bas` with RUNDIR
#    unset. BindSandbox used the VALUE to decide whether the flag had been given,
#    so the empty argument ran the script COMPLETELY UNCONFINED, silently, exit 0
#    -- the outcome that routine's own comment says it exists to prevent -- while
#    the whitespace spelling of the same intent was correctly refused.
#
#    THE EMPTY ARGUMENT HAS TO REACH THE PROGRAM, and PowerShell 5.1 DROPS an
#    empty string when it calls a native binary: `& $exe '--sandbox' '' $bas`
#    arrives as `--sandbox <bas>`, which is refused too -- for the wrong reason,
#    naming the .bas as the root. It is therefore spelled through cmd, and the
#    refusal is matched on the double space that only an EMPTY value can produce.
$sbxDir = Join-Path $tmp 'phosphor_sandbox_arg'
New-Item -ItemType Directory -Force $sbxDir | Out-Null
New-Item -ItemType Directory -Force (Join-Path $sbxDir 'cage') | Out-Null
$sbxBas = Join-Path $sbxDir 'escape.bas'
Set-Content -LiteralPath $sbxBas -Encoding ascii -Value @(
    'println "sandboxroot=[" + sandboxroot$() + "]"',
    'n = file_writealltext("escaped_outside.txt", "ESCAPED")',
    'println "write outside -> " + str$(n)'
)
$sbxEscaped = Join-Path $sbxDir 'escaped_outside.txt'
$sbxOut = Join-Path $tmp 'phosphor_sandbox_arg.txt'

function Invoke-InDir([string] $tail) {
    cmd /c "cd /d `"$sbxDir`" && `"$exe`" $tail < NUL > `"$sbxOut`" 2>&1"
    $script:sbxCode = $LASTEXITCODE
    $t = Get-Content -Raw $sbxOut
    if ($null -eq $t) { $t = '' }
    return $t
}

if (Test-Path $sbxEscaped) { Remove-Item $sbxEscaped -Force }
$mText = Invoke-InDir '--sandbox "" escape.bas'
# Two spaces before the dash: the root printed back is the empty string, which is
# the case under test. A swallowed filename would print the filename there.
$okM1 = ($sbxCode -eq 2) -and ($mText -like '*cannot establish the sandbox root  --*') -and
        ($mText -notlike '*sandboxroot=*') -and (-not (Test-Path $sbxEscaped))

# The whitespace spelling, which was right all along and must stay right.
if (Test-Path $sbxEscaped) { Remove-Item $sbxEscaped -Force }
$mText2 = Invoke-InDir '--sandbox "   " escape.bas'
$okM2 = ($sbxCode -eq 2) -and ($mText2 -like '*cannot establish the sandbox root*') -and
        (-not (Test-Path $sbxEscaped))

# AND THE DOCUMENTED DEFAULT MUST NOT MOVE. No --sandbox is no sandbox: the
# script runs unconfined and the write succeeds. A guard that refused this would
# have broken `phosphor` itself, exactly as a refusal in K would have.
if (Test-Path $sbxEscaped) { Remove-Item $sbxEscaped -Force }
$mText3 = Invoke-InDir 'escape.bas'
# .Contains, not -like: '[]' is an empty character class in the wildcard language
# and -like throws WildcardPatternException on it.
$okM3 = ($sbxCode -eq 0) -and ($mText3.Contains('sandboxroot=[]')) -and
        ($mText3 -like '*write outside -> 1*') -and (Test-Path $sbxEscaped)

# And a real root still confines rather than refuses: the run succeeds, the write
# outside it does not.
if (Test-Path $sbxEscaped) { Remove-Item $sbxEscaped -Force }
$mText4 = Invoke-InDir '--sandbox cage escape.bas'
$okM4 = ($sbxCode -eq 0) -and ($mText4 -like '*cage*') -and
        ($mText4 -like '*write outside -> 0*') -and (-not (Test-Path $sbxEscaped))

$okM = $okM1 -and $okM2 -and $okM3 -and $okM4
if ($okM) { Write-Host "PASS  M:--sandbox `"`" refused (empty argument never runs unconfined)" -ForegroundColor Green }
else {
    Write-Host "FAIL  M:--sandbox argument handling" -ForegroundColor Red
    Write-Host ("        empty={0} whitespace={1} default-unconfined={2} real-root={3}" -f $okM1, $okM2, $okM3, $okM4) -ForegroundColor DarkGray
    Write-Host ("        empty said: {0}" -f ($mText -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# N. `--out ""` MUST REFUSE, for the same reason M does and one `else if` down
#    the same argument loop. TConsoleHost.Create guards with `if AOutPath <> ''`,
#    so '' encodes "no --out was asked for" as well as what `--out "$LOG"` hands
#    over with LOG unset: the flag VANISHED and the program's output went to the
#    terminal at exit 0 with nothing said -- while `--out "   "` was refused on
#    Windows and honoured on Linux. Three answers to one intent.
#    Spelled through cmd for the same reason M is: PowerShell 5.1 drops an empty
#    native argument, and a dropped one would leave `--out job.bas` and consume
#    the script name -- a refusal for the wrong reason, which is not a pass.
$outDir = Join-Path $tmp 'phosphor_out_arg'
New-Item -ItemType Directory -Force $outDir | Out-Null
New-Item -ItemType Directory -Force (Join-Path $outDir 'cage') | Out-Null
$outBas = Join-Path $outDir 'job.bas'
Set-Content -LiteralPath $outBas -Encoding ascii -Value 'println "SECRET-OUTPUT"'
$outLog = Join-Path $tmp 'phosphor_out_arg.txt'
$outReal = Join-Path $outDir 'real.txt'

function Invoke-OutDir([string] $tail) {
    cmd /c "cd /d `"$outDir`" && `"$exe`" $tail < NUL > `"$outLog`" 2>&1"
    $script:outCode = $LASTEXITCODE
    $t = Get-Content -Raw $outLog
    if ($null -eq $t) { $t = '' }
    return $t
}

if (Test-Path $outReal) { Remove-Item $outReal -Force }
$nText = Invoke-OutDir '--out "" job.bas'
$okN1 = ($outCode -eq 2) -and ($nText -like '*--out needs a path*') -and
        ($nText -notlike '*SECRET-OUTPUT*') -and (-not (Test-Path $outReal))

# ...and with a sandbox bound too, which is where it was worst: the operator had
# asked for confinement AND for a log, and got a wide-open terminal instead.
$nText2 = Invoke-OutDir '--sandbox cage --out "" job.bas'
$okN2 = ($outCode -eq 2) -and ($nText2 -like '*--out needs a path*') -and
        ($nText2 -notlike '*SECRET-OUTPUT*')

# AND THE DOCUMENTED DEFAULT MUST NOT MOVE. No --out is stdout.
$nText3 = Invoke-OutDir 'job.bas'
$okN3 = ($outCode -eq 0) -and ($nText3 -like '*SECRET-OUTPUT*')

# And a real path still redirects rather than being refused: the file is written
# and nothing reaches the terminal. A guard that refused this would have broken
# block A, which is what block A is there to catch.
if (Test-Path $outReal) { Remove-Item $outReal -Force }
$nText4 = Invoke-OutDir '--out real.txt job.bas'
$okN4 = ($outCode -eq 0) -and ($nText4 -notlike '*SECRET-OUTPUT*') -and (Test-Path $outReal) -and
        ((Get-Content -Raw $outReal) -like '*SECRET-OUTPUT*')

# The sentence the empty case now gives is the one --out-with-nothing-after-it
# already gave. Pinned so the two cannot drift apart.
$nText5 = Invoke-OutDir '--out'
$okN5 = ($outCode -eq 2) -and ($nText5 -like '*--out needs a path*')

$okN = $okN1 -and $okN2 -and $okN3 -and $okN4 -and $okN5
if ($okN) { Write-Host "PASS  N:--out `"`" refused    (empty argument never silently unredirects)" -ForegroundColor Green }
else {
    Write-Host "FAIL  N:--out argument handling" -ForegroundColor Red
    Write-Host ("        empty={0} empty-with-sandbox={1} default-stdout={2} real-path={3} no-value={4}" -f $okN1, $okN2, $okN3, $okN4, $okN5) -ForegroundColor DarkGray
    Write-Host ("        empty said: {0}" -f ($nText -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# O. A SOURCE FILE IS NOT BYTECODE BECAUSE ITS FIRST THREE LETTERS ARE PBC.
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
#    are those two, and on Windows shape 4's fourth byte is CR where on Linux it
#    is LF -- the same file asks a different half of the rule on each OS, which is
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
$sniffDir = Join-Path $tmp 'phosphor_sniff'
New-Item -ItemType Directory -Force $sniffDir | Out-Null
$sniffOut = Join-Path $tmp 'phosphor_sniff.txt'
$okO = $true

function Test-SniffRuns([string] $shape, [string] $file, [string] $want) {
    cmd /c "`"$exe`" `"$file`" < NUL > `"$sniffOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $sniffOut
    if ($null -eq $text) { $text = '' }
    # 'format version' is the tell of the old defect, so it is asserted ABSENT:
    # a refusal for the right reason and one for this reason are not the same.
    $ok = ($code -eq 0) -and ($text -like "*$want*") -and ($text -notlike '*format version*')
    if (-not $ok) {
        Write-Host ("        {0}: exit {1}, said '{2}'" -f $shape, $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
    return $ok
}

# The same question for a file the COMPILER refuses: the refusal has to be the
# compiler's, naming the source line, and never a format version.
function Test-SniffCompiled([string] $shape, [string] $file, [string] $want) {
    cmd /c "`"$exe`" `"$file`" < NUL > `"$sniffOut`" 2>&1"
    $code = $LASTEXITCODE
    $text = Get-Content -Raw $sniffOut
    if ($null -eq $text) { $text = '' }
    $ok = ($code -ne 0) -and ($text -like "*$want*") -and ($text -notlike '*format version*')
    if (-not $ok) {
        Write-Host ("        {0}: exit {1}, said '{2}'" -f $shape, $code,
                    ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    }
    return $ok
}

$sniff1 = Join-Path $sniffDir 'pbcount.bas'
Set-Content -LiteralPath $sniff1 -Encoding ascii -Value @(
    'PBCount = 3',
    'println "count is " + str$(PBCount)'
)
$sniff2 = Join-Path $sniffDir 'pbcdollar.bas'
Set-Content -LiteralPath $sniff2 -Encoding ascii -Value @(
    'PBC$ = "hello there"',
    'println PBC$'
)
$sniff3 = Join-Path $sniffDir 'pbctab.bas'
Set-Content -LiteralPath $sniff3 -Encoding ascii -Value @(
    "PBC`t= 3",
    'println "tabbed is " + str$(PBC)'
)
$sniff4 = Join-Path $sniffDir 'pbcbare.bas'
Set-Content -LiteralPath $sniff4 -Encoding ascii -Value @(
    'PBC',
    'println "a bare pbc line"'
)
$okO = (Test-SniffRuns 'PBCount = 3'      $sniff1 'count is 3')      -and $okO
$okO = (Test-SniffRuns 'PBC$ = "..."'     $sniff2 'hello there')     -and $okO
$okO = (Test-SniffRuns 'PBC<TAB>= 3'      $sniff3 'tabbed is 3')     -and $okO
$okO = (Test-SniffCompiled 'a bare PBC line' $sniff4 "'pbc' on its own does nothing") -and $okO

# 5. `pack` must give its OWN refusal for source, the one F already pins, and not
#    a version number -- IsBytecode answering True took that branch away.
cmd /c "`"$exe`" pack `"$sniff1`" `"$(Join-Path $sniffDir 'never.exe')`" > `"$sniffOut`" 2>&1"
$o5code = $LASTEXITCODE
$o5text = Get-Content -Raw $sniffOut
if ($null -eq $o5text) { $o5text = '' }
if (($o5code -ne 2) -or ($o5text -notlike '*not a .pbc*') -or ($o5text -like '*format version*')) {
    Write-Host ("        pack of PBC-prefixed source: exit {0}, said '{1}'" -f $o5code,
                ($o5text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    $okO = $false
}

# 6/7. THE MIRROR. The same program COMPILED is bytecode, and must still be read
#      as bytecode -- run directly, and packed into a standalone executable.
$sniffPbc = Join-Path $sniffDir 'pbcount.pbc'
cmd /c "`"$exe`" compile `"$sniff1`" `"$sniffPbc`" > `"$sniffOut`" 2>&1"
if (($LASTEXITCODE -ne 0) -or (-not (Test-Path $sniffPbc))) {
    Write-Host '        compiling the PBC-prefixed source did not produce a .pbc' -ForegroundColor DarkGray
    $okO = $false
} else {
    $okO = (Test-SniffRuns 'the .pbc compiled from it' $sniffPbc 'count is 3') -and $okO
}

$sniffExe = Join-Path $sniffDir 'pbcount_packed.exe'
cmd /c "`"$exe`" pack `"$sniffPbc`" `"$sniffExe`" > `"$sniffOut`" 2>&1"
if (($LASTEXITCODE -ne 0) -or (-not (Test-Path $sniffExe))) {
    Write-Host '        pack no longer accepts a genuine .pbc' -ForegroundColor DarkGray
    $okO = $false
} else {
    cmd /c "`"$sniffExe`" < NUL > `"$sniffOut`" 2>&1"
    $o7code = $LASTEXITCODE
    $o7text = Get-Content -Raw $sniffOut
    if ($null -eq $o7text) { $o7text = '' }
    if (($o7code -ne 0) -or ($o7text -notlike '*count is 3*')) {
        Write-Host ("        the packed .pbc: exit {0}, said '{1}'" -f $o7code,
                    ($o7text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
        $okO = $false
    }
}

if ($okO) { Write-Host "PASS  O:PBC-prefixed source (read as the source it is, and a real .pbc still as bytecode)" -ForegroundColor Green }
else { Write-Host "FAIL  O:a source file whose first line starts PBC is taken for bytecode" -ForegroundColor Red }

# P. A BREAKPOINT REPORTS, AT EVERY DOOR, AND NEVER ONTO STDOUT.
#    `breakpoint` is the only debugging statement this language has, and the
#    engine has always offered a seam for it that this host left nil. The
#    documented "reports a frame to the host debugger" reported to nobody: the
#    four-line program below printed `bp-stdout-marker` and not one further byte,
#    on stdout or anywhere else. It now writes one line per fired breakpoint to
#    STDERR.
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
$bpDir = Join-Path $tmp 'phosphor_bp'
New-Item -ItemType Directory -Force $bpDir | Out-Null
$bpBas = Join-Path $bpDir 'bp.bas'
Set-Content -LiteralPath $bpBas -Encoding ascii -Value @(
    'trace 1',
    'x = 5',
    'breakpoint "checkpoint", x, "five"',
    'trace 0',
    'breakpoint "after trace off", x',
    'println "bp-stdout-marker"'
)
$bpReplIn = Join-Path $bpDir 'repl.in'
Set-Content -LiteralPath $bpReplIn -Encoding ascii -Value @(
    'trace 1',
    'breakpoint "repl frame", 7',
    'println "repl-done"'
)

# The operand list is the assertion that matters: `[1]=5` is the NUMBER five and
# `[2]="five"` is the TEXT, which is the one thing ValToStr alone cannot say --
# it renders a vkString as bare text, so an unquoted renderer prints 5 for both
# `breakpoint "m", 5` and `breakpoint "m", "5"`. Substring comparison with
# .Contains and not -like: `[` and `]` are wildcard metacharacters in -like, so
# -like '*[1]=5*' asks for the character '1' followed by '=5' and quietly fails
# to match the very text it appears to spell.
$bpFrame = 'breakpoint: checkpoint [1]=5 [2]="five"'
$okP = $true
function Read-BpText([string] $p) {
    if (-not (Test-Path $p)) { return '' }
    $t = Get-Content -Raw $p
    if ($null -eq $t) { return '' }
    return $t
}
function Test-BpStdout([string] $p, [string] $want) {
    # Byte-exact, because "stdout is untouched" is the claim, not "stdout still
    # mentions the marker". The engine ends a println with LF on both systems.
    if (-not (Test-Path $p)) { return $false }
    $b = [IO.File]::ReadAllBytes($p)
    $w = [Text.Encoding]::ASCII.GetBytes($want)
    if ($b.Length -ne $w.Length) { return $false }
    for ($i = 0; $i -lt $b.Length; $i++) { if ($b[$i] -ne $w[$i]) { return $false } }
    return $true
}
function Report-Bp([string] $what, [string] $text) {
    Write-Host ("        {0}: stderr was '{1}'" -f $what, ($text -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
}

# P1. The FILE door. The frame names the file and the LINE the breakpoint is on,
#     and `trace 0` still silences the one below it -- the seam fires only while
#     tracing is on, and wiring it must not have changed that.
$p1out = Join-Path $bpDir 'p1.out'; $p1err = Join-Path $bpDir 'p1.err'
cmd /c "`"$exe`" `"$bpBas`" < NUL > `"$p1out`" 2> `"$p1err`""
$p1code = $LASTEXITCODE
$p1text = Read-BpText $p1err
if (($p1code -ne 0) -or (-not $p1text.Contains($bpFrame)) -or
    (-not $p1text.Contains('bp.bas:3:')) -or $p1text.Contains('after trace off') -or
    (-not (Test-BpStdout $p1out "bp-stdout-marker`n"))) {
    Report-Bp ("file door (exit {0})" -f $p1code) $p1text
    $okP = $false
}

# P2. The PACKED door. A packed application has no source path, so the frame
#     carries a bare line number -- the same shape its error diagnostic uses.
$bpPbc = Join-Path $bpDir 'bp.pbc'; $bpExe = Join-Path $bpDir 'bp_packed.exe'
$p2out = Join-Path $bpDir 'p2.out'; $p2err = Join-Path $bpDir 'p2.err'
& $exe 'compile' $bpBas $bpPbc
if ($LASTEXITCODE -ne 0) { throw "breakpoint fixture: compile exited $LASTEXITCODE" }
& $exe 'pack' $bpPbc $bpExe
if ($LASTEXITCODE -ne 0) { throw "breakpoint fixture: pack exited $LASTEXITCODE" }
cmd /c "`"$bpExe`" < NUL > `"$p2out`" 2> `"$p2err`""
$p2code = $LASTEXITCODE
$p2text = Read-BpText $p2err
if (($p2code -ne 0) -or (-not $p2text.Contains('phosphor: 3: ' + $bpFrame)) -or
    $p2text.Contains('bp.bas') -or
    (-not (Test-BpStdout $p2out "bp-stdout-marker`n"))) {
    Report-Bp ("packed door (exit {0})" -f $p2code) $p2text
    $okP = $false
}

# P3. The REPL door. Also the one place `trace 1` PERSISTS: the VM resets FTrace
#     in Run and not in RunFrom, which is what a typed line goes through -- so
#     tracing switched on at one prompt is still on at the next, and the frame
#     from line 2 proves both the seam and that carry-over.
$p3out = Join-Path $bpDir 'p3.out'; $p3err = Join-Path $bpDir 'p3.err'
cmd /c "`"$exe`" < `"$bpReplIn`" > `"$p3out`" 2> `"$p3err`""
$p3code = $LASTEXITCODE
$p3text = Read-BpText $p3err
if (($p3code -ne 0) -or (-not $p3text.Contains('phosphor: 2: breakpoint: repl frame [1]=7')) -or
    (-not (Read-BpText $p3out).Contains('repl-done'))) {
    Report-Bp ("repl door (exit {0})" -f $p3code) $p3text
    $okP = $false
}

# P4. --out. The program's output goes to the file; the frame does NOT. A host
#     that reported through the OUTPUT seam rather than stderr would pass P1 on a
#     terminal and fail here, which is the whole reason this shape is asked.
$p4out = Join-Path $bpDir 'p4.out'; $p4err = Join-Path $bpDir 'p4.err'
cmd /c "`"$exe`" run `"$bpBas`" --out `"$p4out`" < NUL 2> `"$p4err`""
$p4code = $LASTEXITCODE
$p4text = Read-BpText $p4err
if (($p4code -ne 0) -or (-not $p4text.Contains($bpFrame)) -or
    (-not (Test-BpStdout $p4out "bp-stdout-marker`n"))) {
    Report-Bp ("--out door (exit {0})" -f $p4code) $p4text
    $okP = $false
}

# P5. THE CEILINGS. The operand COUNT and every operand's LENGTH come from the
#     program being debugged, and the seam fires inside one VM instruction -- so
#     none of MaxSteps, TimeoutMs or MaxOutputBytes is tested while this line is
#     being built. Unbounded, one `breakpoint` with 8000 operands of a 10 000-byte
#     string cost 65 011 ms and wrote 80 079 047 bytes of stderr from a 32 KB
#     source; the host now caps the message, each operand and the whole line, and
#     is flat at ~8 KB. Asserted here rather than left to check-budget.py's
#     exemption, because an exemption is a sentence and this is a measurement:
#     delete a ceiling and this block fails.
#
#     THE SHAPE OF THE ASSERTION IS DERIVED, NOT READ OFF A RUN. An operand of
#     exactly BP_MAX_OPERAND_BYTES (256) is AT the ceiling and must come through
#     untouched -- a guard that refuses something legitimate is the failure mode
#     this half exists for -- while 5000 bytes must be cut and must DECLARE the
#     true length. And for the count: however many operands the line shows, the
#     ones it does not show must be counted in the marker, so shown + dropped is
#     exactly what the program passed.
#     Five frames, and the derivation of each is written beside it below. Nothing
#     in the fixture is a literal backslash or a literal non-ASCII byte: both are
#     built at RUNTIME with string$, so the lexer never sees them and the .bas
#     escape rules cannot change what is being tested.
$bpCapBas = Join-Path $bpDir 'bpcap.bas'
$manyOps = (@('c$') * 300) -join ', '
Set-Content -LiteralPath $bpCapBas -Encoding ascii -Value @(
    'trace 1',
    'a$ = string$(5000, 65)',
    'b$ = string$(256, 66)',
    'breakpoint "cap", a$, b$',
    'm$ = string$(5000, 68)',
    'breakpoint m$, 1',
    'u$ = "x" + string$(128, 233)',
    'breakpoint "utf", u$',
    's$ = string$(300, 92)',
    'breakpoint "esc", s$',
    'c$ = string$(256, 67)',
    ('breakpoint "many", ' + $manyOps),
    'println "bp-cap-marker"'
)
$p5out = Join-Path $bpDir 'p5.out'; $p5err = Join-Path $bpDir 'p5.err'
cmd /c "`"$exe`" `"$bpCapBas`" < NUL > `"$p5out`" 2> `"$p5err`""
$p5code = $LASTEXITCODE
# READ SO THAT AN EMPTY STDERR IS A FAILURE AND NOT AN EXCEPTION. PowerShell
# unrolls a zero-length array out of an `if` expression into $null, so the
# obvious spelling threw "cannot call GetString with 1 argument" the first time a
# mutation made this stream empty -- taking the whole runner down in place of the
# FAIL it was supposed to print. Empty is exactly what the defect being guarded
# looks like, so it has to be the one case this reads cleanly.
$p5raw = $null
if (Test-Path $p5err) { $p5raw = [IO.File]::ReadAllBytes($p5err) }
$p5text = ''
if (($null -ne $p5raw) -and ($p5raw.Length -gt 0)) { $p5text = [Text.Encoding]::UTF8.GetString($p5raw) }
$p5lines = @($p5text -split "`n" | Where-Object { $_ -ne '' })
# THE UTF-8 TAIL, DERIVED. u$ is 'x' plus 128 two-byte characters = 257 bytes, so
# the cut at 256 falls BETWEEN the two bytes of the 128th -- that character goes
# whole and 'x' plus 127 of them, 255 bytes, is what survives. A byte-blind
# Copy(s, 1, 256) would instead end the operand on a lone lead byte, which this
# comparison fails on and which no amount of line-length checking would notice.
$p5wantUtf = 'breakpoint: utf [1]="x' + (([string][char]0xE9) * 127) + '"...(257 bytes)'
# The MESSAGE ceiling, spelled the same way: 5000 bytes in, BP_MAX_MESSAGE_BYTES
# out, the true size declared. Compared whole rather than counted, because the
# fixture's own path carries a capital D of its own.
$p5wantMsg = 'breakpoint: ' + ('D' * 1024) + '...(5000 bytes) [1]=1'
# 300 backslashes: capped to 256 BEFORE escaping, and each escapes to two, so the
# rendering carries 512. Capping AFTER escaping would leave 256 and is the shape
# that can also split a backslash from the character it escapes. Compared whole
# rather than counted, because a Windows path is made of backslashes too.
$p5wantEsc = 'breakpoint: esc [1]="' + ('\' * 512) + '"...(300 bytes)'
# ORDINAL, AND THE REASON IS A MUTATION THAT SURVIVED THIS BLOCK. String.EndsWith
# with one argument compares by CURRENT CULTURE in .NET, and a culture comparison
# treats some characters as having no weight at all -- so when the codepoint
# boundary was deliberately broken and the frame gained a U+FFFD from a lone lead
# byte, this twin still said PASS while its bash counterpart failed. A comparison
# that ignores the very byte under test measures nothing.
function Test-BpTail([string] $line, [string] $want) {
    return $line.EndsWith($want, [StringComparison]::Ordinal)
}
# shown + dropped must account for every operand the program passed. Computed
# only once there ARE five frames: a test that throws instead of reporting a
# failure takes its own runner down and says nothing about the defect.
$p5shown = -1; $p5dropN = -1
if ($p5lines.Count -eq 5) {
    $p5shown = ([regex]::Matches($p5lines[4], ' \[\d+\]=')).Count
    $p5d = [regex]::Match($p5lines[4], '\.\.\.\((\d+) more\)$')
    if ($p5d.Success) { $p5dropN = [int]$p5d.Groups[1].Value }
}
$p5why = ''
if ($p5code -ne 0) { $p5why = "exit $p5code" }
elseif ($p5lines.Count -ne 5) { $p5why = "$($p5lines.Count) frames, wanted 5 (a cut must not split a line)" }
elseif (-not $p5lines[0].Contains('...(5000 bytes)')) { $p5why = 'a 5000-byte operand did not declare its true length' }
elseif ($p5text.Contains('...(256 bytes)')) { $p5why = 'an operand AT the ceiling was cut; the guard refuses something legitimate' }
elseif ($p5lines[0].Length -gt 1200) { $p5why = "the 5000-byte operand still cost $($p5lines[0].Length) bytes of line" }
elseif (-not (Test-BpTail $p5lines[1] $p5wantMsg)) { $p5why = 'a 5000-byte MESSAGE was not capped to 1024 and declared' }
elseif (-not (Test-BpTail $p5lines[2] $p5wantUtf)) { $p5why = 'the operand cut did not land on a character boundary' }
elseif (-not (Test-BpTail $p5lines[3] $p5wantEsc)) { $p5why = 'the operand cut landed after escaping, not before (or did not declare its length)' }
elseif ($p5lines[4].Length -gt 9500) { $p5why = "300 operands cost $($p5lines[4].Length) bytes of line" }
elseif ($p5dropN -lt 0) { $p5why = 'the operands left out of the line were not declared' }
elseif (($p5shown + $p5dropN) -ne 300) {
    $p5why = "shown $p5shown + dropped $p5dropN is not the 300 passed"
}
elseif (-not (Test-BpStdout $p5out "bp-cap-marker`n")) { $p5why = 'stdout is not byte-exact' }
if ($p5why -ne '') {
    Write-Host ("        ceilings: {0}" -f $p5why) -ForegroundColor DarkGray
    $okP = $false
}

if ($okP) { Write-Host "PASS  P:breakpoint reports (all three doors, on stderr, stdout byte-exact, bounded)" -ForegroundColor Green }
else { Write-Host "FAIL  P:a breakpoint reports to nobody, reports onto stdout, or reports without a ceiling" -ForegroundColor Red }


# --- Q: `phosphor debug` -------------------------------------------------------
# See scripts/test.sh's block Q for what each of the five asks and why the third
# is the one that matters: the program's own stdout must not move when a debugger
# is attached to it.
$okQ = $true
$dbgDir = Join-Path $tmp 'dbg'
if (-not (Test-Path $dbgDir)) { New-Item -ItemType Directory -Path $dbgDir | Out-Null }
$qBas = Join-Path $dbgDir 'q.bas'
Set-Content -LiteralPath $qBas -Encoding ascii -Value @(
    'total = 0',
    'function dobro(n) local r',
    '  r = n * 2',
    '  return r',
    'endfunction',
    'for i = 1 to 3',
    '  total = total + dobro(i)',
    'next',
    'println "total="; total'
)

function Dbg-Run([string] $argline, [string] $stdinFile, [string] $tag) {
    $o = Join-Path $dbgDir "$tag.out"
    $e = Join-Path $dbgDir "$tag.err"
    if ($stdinFile -eq '') {
        cmd /c "`"$exe`" $argline > `"$o`" 2> `"$e`" < NUL"
    } else {
        cmd /c "`"$exe`" $argline > `"$o`" 2> `"$e`" < `"$stdinFile`""
    }
    return @{ Code = $LASTEXITCODE; Out = $o; Err = $e }
}

# 1. no terminal: runs to completion, says why once, exit 0
$q1 = Dbg-Run "debug `"$qBas`"" '' 'q1'
$q1err = Read-Text $q1.Err
if ($q1.Code -ne 0) { Write-Host ("        no-terminal: exit {0}" -f $q1.Code) -ForegroundColor DarkGray; $okQ = $false }
if ($q1err -notlike '*not a terminal*') { Write-Host '        no-terminal: did not say why it continued' -ForegroundColor DarkGray; $okQ = $false }

# 2. a scripted session
$cmds = Join-Path $dbgDir 'cmds'
Set-Content -LiteralPath $cmds -Encoding ascii -Value @('s','s','s','s','s','w','v','c')
$q2 = Dbg-Run "debug `"$qBas`"" $cmds 'q2'
$q2err = Read-Text $q2.Err
if ($q2err -notlike '*dobro()*') { Write-Host '        session: the call stack never named the function' -ForegroundColor DarkGray; $okQ = $false }
if ($q2err -notlike '*depth 1*') { Write-Host '        session: never stepped into the call' -ForegroundColor DarkGray; $okQ = $false }

# 3. THE DEBUGGER IS INVISIBLE TO THE PROGRAM
$plain = Dbg-Run "`"$qBas`"" '' 'plain'
$a = [System.IO.File]::ReadAllBytes($q2.Out)
$b = [System.IO.File]::ReadAllBytes($plain.Out)
$c = [System.IO.File]::ReadAllBytes($q1.Out)
if (-not (@(Compare-Object $a $b -SyncWindow 0).Count -eq 0)) {
    Write-Host '        invisible: stdout differs with the debugger attached' -ForegroundColor DarkGray; $okQ = $false }
if (-not (@(Compare-Object $c $b -SyncWindow 0).Count -eq 0)) {
    Write-Host '        invisible: stdout differs with the debugger attached but silent' -ForegroundColor DarkGray; $okQ = $false }

# 4. --break stops where it was asked and nowhere else. Line 9 is outside the
#    loop, so once; line 7 is inside it, so once per iteration -- which is what a
#    breakpoint in a loop is for, and the first version of this asserted 1 for it.
$cmds2 = Join-Path $dbgDir 'cmds2'
Set-Content -LiteralPath $cmds2 -Encoding ascii -Value @('w','c')
$q4 = Dbg-Run "debug --break 9 `"$qBas`"" $cmds2 'q4'
$q4err = Read-Text $q4.Err
$hits = ([regex]::Matches($q4err, '-- breakpoint at')).Count
if ($hits -ne 1) { Write-Host ("        --break 9: stopped {0} times, wanted 1" -f $hits) -ForegroundColor DarkGray; $okQ = $false }
if ($q4err -like '*-- entry at*') { Write-Host '        --break: still stopped at entry, which the flag replaces' -ForegroundColor DarkGray; $okQ = $false }
$cmds3 = Join-Path $dbgDir 'cmds3'
Set-Content -LiteralPath $cmds3 -Encoding ascii -Value @('c','c','c')
$q4b = Dbg-Run "debug --break 7 `"$qBas`"" $cmds3 'q4b'
$hitsB = ([regex]::Matches((Read-Text $q4b.Err), '-- breakpoint at')).Count
if ($hitsB -ne 3) { Write-Host ("        --break 7: stopped {0} times in a 3-pass loop, wanted 3" -f $hitsB) -ForegroundColor DarkGray; $okQ = $false }

# 5. bytecode is refused with the reason
$qPbc = Join-Path $dbgDir 'q.pbc'
cmd /c "`"$exe`" compile `"$qBas`" `"$qPbc`" > NUL 2>&1"
$q5 = Dbg-Run "debug `"$qPbc`"" '' 'q5'
if ($q5.Code -eq 0) { Write-Host '        pbc: accepted a file that carries no names' -ForegroundColor DarkGray; $okQ = $false }
if ((Read-Text $q5.Err) -notlike '*no source and no variable names*') {
    Write-Host '        pbc: refused without saying why' -ForegroundColor DarkGray; $okQ = $false }

# 6. NAMES ARE SHOWN AS THE SCRIPT SPELLED THEM (ledger r3). See test.sh's step
#    6. Every check is CASE-SENSITIVE -- -like is not, which is why these use
#    -clike and -cmatch -- and the variable lines are anchored at a line start,
#    because the source echo repeats an indented `  Total =`.
$q6Bas = Join-Path $dbgDir 'q6.bas'
Set-Content -LiteralPath $q6Bas -Encoding ascii -Value @(
    'Total = 0',
    'function Dobro(N) local R',
    '  R = N * 2',
    '  return R',
    'endfunction',
    'for I = 1 to 3',
    '  Total = Total + Dobro(I)',
    'next',
    'println "total="; Total'
)
$q6 = Dbg-Run "debug `"$q6Bas`"" $cmds 'q6'
$q6err = Read-Text $q6.Err
if (-not ($q6err -clike '*locals of Dobro()*')) { Write-Host '        spelling: the frame was not named Dobro()' -ForegroundColor DarkGray; $okQ = $false }
if ($q6err -clike '*dobro()*') { Write-Host '        spelling: a frame was named by the fold, dobro()' -ForegroundColor DarkGray; $okQ = $false }
if (-not ($q6err -cmatch '(?m)^   N +\S')) { Write-Host '        spelling: the parameter was not listed as N' -ForegroundColor DarkGray; $okQ = $false }
if (-not ($q6err -cmatch '(?m)^   Total +\S')) { Write-Host '        spelling: the global was not listed as Total' -ForegroundColor DarkGray; $okQ = $false }
if ($q6err -cmatch '(?m)^   (n|total) +\S') { Write-Host '        spelling: a variable was listed by the fold' -ForegroundColor DarkGray; $okQ = $false }

# 7. REPEATED FLAGS (round 2 of the adversarial loop, 2026-10-09). See test.sh's
#    step 7. A second --break used to REPLACE the first list; lists accumulate,
#    so line 9 once plus line 7 three times is 4 stops. A second --port is
#    refused. And --stop-at-entry is honoured wherever it stands on the line --
#    it used to lose to a --break written after it -- while the two entry flags
#    together are a contradiction, refused.
$cmds7 = Join-Path $dbgDir 'cmds7'
Set-Content -LiteralPath $cmds7 -Encoding ascii -Value @('c','c','c','c','c','c')
$q7 = Dbg-Run "debug --break 9 --break 7 `"$qBas`"" $cmds7 'q7'
$hits7 = ([regex]::Matches((Read-Text $q7.Err), '-- breakpoint at')).Count
if ($hits7 -ne 4) { Write-Host ("        --break 9 --break 7: stopped {0} times, wanted 1 + 3 = 4" -f $hits7) -ForegroundColor DarkGray; $okQ = $false }
$q7b = Dbg-Run "debug --port 1 --port 2 `"$qBas`"" '' 'q7b'
if (($q7b.Code -ne 2) -or ((Read-Text $q7b.Err) -notlike '*--port is given twice*')) {
    Write-Host ("        --port twice: exit {0}, said '{1}'" -f $q7b.Code, (Read-Text $q7b.Err)) -ForegroundColor DarkGray; $okQ = $false }
$q7c = Dbg-Run "debug --stop-at-entry --break 9 `"$qBas`"" $cmds7 'q7c'
$q7cErr = Read-Text $q7c.Err
if (($q7cErr -notlike '*-- entry at*') -or (([regex]::Matches($q7cErr, '-- breakpoint at')).Count -ne 1)) {
    Write-Host '        --stop-at-entry --break 9: did not stop at entry and once at 9' -ForegroundColor DarkGray; $okQ = $false }
$q7d = Dbg-Run "debug --stop-at-entry --no-stop-at-entry `"$qBas`"" '' 'q7d'
if (($q7d.Code -ne 2) -or ((Read-Text $q7d.Err) -notlike '*contradict*')) {
    Write-Host ("        both entry flags: exit {0}, said '{1}'" -f $q7d.Code, (Read-Text $q7d.Err)) -ForegroundColor DarkGray; $okQ = $false }

if ($okQ) { Write-Host "PASS  Q:phosphor debug (steps, names frames and variables, invisible to the program)" -ForegroundColor Green }
else { Write-Host "FAIL  Q:the debugger waits with no terminal, cannot name what it stopped in, or moves the program" -ForegroundColor Red }

# --- R: the debug protocol -----------------------------------------------------
# See scripts/test.sh's block R. The test is Python because the other end of this
# protocol is a separate program in another repository, and a test in the host's
# own language could agree with the host about something the spec does not say.
$okR = $true
$rOut = Join-Path $tmp 'r.out'
cmd /c "python `"$root\tests\debug_protocol_test.py`" `"$exe`" > `"$rOut`" 2>&1"
if ($LASTEXITCODE -ne 0) {
    $okR = $false
    (Read-Text $rOut) -split "`n" | Select-Object -Last 12 | ForEach-Object {
        Write-Host ("        " + $_) -ForegroundColor DarkGray }
}

# READ FROM THE RUN, NOT WRITTEN DOWN. This label said "eight sessions, 117
# assertions" over a file that had six and 129, and nothing could tell: a count in
# a label is prose, and no gate in this tree reads a label. The test's last line
# is its own tally.
$tallyR = ''
if ($okR) {
    $tallyR = ((Read-Text $rOut) -split "`r?`n" | Where-Object { $_ -match '^PASS \d+' } | Select-Object -Last 1)
    if (-not $tallyR) { $tallyR = 'no tally printed' }
}
if ($okR) { Write-Host ("PASS  R:debug protocol ({0}, stdout untouched)" -f $tallyR.Trim()) -ForegroundColor Green }
else { Write-Host "FAIL  R:the debug protocol session did not complete" -ForegroundColor Red }

# S: A DIAGNOSTIC IS UTF-8, WHATEVER THE CONSOLE CODEPAGE IS.
#
# The RTL stamps every output text file with GetConsoleOutputCP when it opens it
# (rtl/inc/text.inc:2644), so before 2026-09-18 every Writeln(StdErr, ...) was
# transcoded on the way out -- argv, a path a script named, text sliced from a
# source file, not merely a localised RTL message. Measured on the same binary
# with the same argument: `chcp 850` gave the e-acute as the single byte 0x82,
# `chcp 65001` gave c3 a9. The bytes depended on the console the user happened to
# launch from, and 0x82 alone is not valid UTF-8, so PhosphorIDE -- which reads
# this stream and expects UTF-8, in writing -- rendered an accident.
#
# THIS IS THE DIRECTION ONLY WINDOWS CAN PROVE. On Unix the console codepage is
# the locale's and is UTF-8 on any modern system, so the Unix twin passes before
# and after the repair; it is still run there, because the property is "the host
# emits UTF-8" and a platform where that is already true is not a reason to stop
# asserting it.
#
# TWO CODEPAGES, AND BOTH ARE LOAD-BEARING. Under 850 alone the assertion proves
# the transcode is gone; under 65001 alone it passes vacuously -- the bytes were
# already right there before the fix. Running both is what also refuses a fix
# that double-encodes.
#
# EACH BATCH FILE IS WRITTEN IN THE CODEPAGE IT DECLARES. Writing both in CP850
# made the 65001 run report ef bf bd (U+FFFD): cmd read the 0x82 as UTF-8, found
# it invalid, and substituted -- before phosphor was reached at all. That is a
# harness measuring a different copy of the value than the one that acts, and it
# cost two wrong readings of this very block while it was being written.
# THE PATH IS ABSOLUTE AND UNDER $tmp, like the Unix twin's. It was a bare
# relative name, resolved against whatever directory the runner happened to be
# started from -- so the block's premise was not under the block's control, and a
# run from a directory that happened to contain such a file would have measured
# something else entirely.
#
# THE EXIT CODE IS CHECKED, because "the diagnostic has the right bytes" is only
# half of it: a phosphor that refused the argument for some other reason, or did
# not run at all, can still leave a file with nothing wrong in it.
#
# AND THE HEX IS MATCHED BYTE-ALIGNED. Joined without a separator, '6c3a90' --
# three innocent bytes 6c 3a 90 -- matches 'c3a9', so the assertion could pass on
# a stream that never contained an e-acute. Demonstrated, not reasoned about:
# [byte[]](0x6c,0x3a,0x90) joined bare is '6c3a90' and -match 'c3a9' is True. One
# space per byte makes the needle 'c3 a9' and the alignment impossible to lose.
$okS = $true
foreach ($cp in 850, 65001) {
    $encS = if ($cp -eq 65001) { New-Object System.Text.UTF8Encoding($false) }
            else { [System.Text.Encoding]::GetEncoding(850) }
    $errS = Join-Path $tmp "s$cp.err"
    $batS = Join-Path $tmp "s$cp.bat"
    $missS = (Join-Path $tmp ("nao_existe_caf" + [char]0xE9 + ".bas"))
    $bodyS = "@echo off`r`nchcp $cp >nul`r`n`"$exe`" run `"$missS`" 2> `"$errS`"`r`nexit /b %ERRORLEVEL%`r`n"
    [System.IO.File]::WriteAllBytes($batS, $encS.GetBytes($bodyS))
    cmd /c "`"$batS`"" | Out-Null
    $codeS = $LASTEXITCODE
    $bytesS = [System.IO.File]::ReadAllBytes($errS)
    # c3 a9 is e-acute in UTF-8. A lone 0x82, an ef bf bd replacement or a bare
    # 0x3f question mark all mean the byte was transcoded or lost.
    $hexS = ($bytesS | ForEach-Object { '{0:x2}' -f $_ }) -join ' '
    if ($codeS -ne 2) {
        Write-Host ("        S: under chcp {0} phosphor exited {1}, not 2" -f $cp, $codeS) -ForegroundColor DarkGray
        $okS = $false
    }
    if ($hexS -notmatch 'c3 a9') {
        Write-Host ("        S: under chcp {0} the accented path came back as:" -f $cp) -ForegroundColor DarkGray
        Write-Host ("        " + (($bytesS | Select-Object -Last 14 | ForEach-Object { '{0:x2}' -f $_ }) -join ' ')) -ForegroundColor DarkGray
        $okS = $false
    }
}
if ($okS) { Write-Host 'PASS  S:diagnostics are UTF-8 (an accented path survives stderr under chcp 850 and 65001)' -ForegroundColor Green }
else { Write-Host 'FAIL  S:a diagnostic lost or transcoded a byte' -ForegroundColor Red }

# --- T: THE PROGRAM'S OWN OUTPUT DOES NOT DEPEND ON THE CONSOLE ----------------
#
# The sibling of S, and the half that block was written believing was impossible.
# S fixed the WRITE; this is the READ. Input was not pinned until 2026-09-18, so
# the RTL stamped it with the console codepage too and a redirected stdin was
# transcoded FROM whatever that console happened to be -- before the program saw
# a byte of it. Same file in, same binary, stdout to a file:
#
#   chcp 65001 -> 63 61 66 c3 a9               cafe-acute, correct
#   chcp 850   -> 63 61 66 e2 94 9c c2 ae      U+251C U+00AE
#   chcp 437   -> 63 61 66 e2 94 9c e2 8c 90   U+251C U+2310
#
# Three codepages, three different programs, from one binary and one input file.
# Verified as a MUTATION and not only as a before-and-after: removing the single
# Input pin and rebuilding reproduces those three lines byte for byte.
#
# 437 IS IN THE LIST DELIBERATELY. It is the codepage that has no e-acute at all,
# so it is the one where a fix that merely picked a different single-byte
# encoding would still be wrong.
#
# NO GOLDEN CAN SEE THIS. When this was written every byte-exact expectation in the
# tree was ASCII, which is exactly the corpus gap that let the read half sit unnoticed
# behind the write half. examples/hello has an accent since 2026-12-31, in what it
# writes: it reads nothing.
$okT = $true
$basT = Join-Path $tmp 'cpin.bas'
[System.IO.File]::WriteAllBytes($basT,
    [System.Text.Encoding]::ASCII.GetBytes("input a`$`nprintln a`$`nend`n"))
$inT = Join-Path $tmp 'cpin.in'
[System.IO.File]::WriteAllBytes($inT, [byte[]](0x63,0x61,0x66,0xc3,0xa9,0x0a))
$seenT = @{}
foreach ($cp in 65001, 850, 437) {
    $outT = Join-Path $tmp "t$cp.out"
    $batT = Join-Path $tmp "t$cp.bat"
    $bodyT = "@echo off`r`nchcp $cp >nul`r`n`"$exe`" run `"$basT`" < `"$inT`" > `"$outT`"`r`nexit /b %ERRORLEVEL%`r`n"
    # ASCII throughout: every byte of this batch file is under 0x80, so it reads
    # the same in all three codepages and cannot itself be the thing measured.
    [System.IO.File]::WriteAllBytes($batT, [System.Text.Encoding]::ASCII.GetBytes($bodyT))
    cmd /c "`"$batT`"" | Out-Null
    $codeT = $LASTEXITCODE
    $hexT = ([System.IO.File]::ReadAllBytes($outT) | ForEach-Object { '{0:x2}' -f $_ }) -join ' '
    $seenT[$cp] = $hexT
    if ($codeT -ne 0) {
        Write-Host ("        T: under chcp {0} phosphor exited {1}, not 0" -f $cp, $codeT) -ForegroundColor DarkGray
        $okT = $false
    }
    if ($hexT -notmatch 'c3 a9') {
        Write-Host ("        T: under chcp {0} the accented input came back as:" -f $cp) -ForegroundColor DarkGray
        Write-Host ("        " + $hexT) -ForegroundColor DarkGray
        $okT = $false
    }
}
# AND ALL THREE MUST BE THE SAME STREAM, not merely three streams that each
# contain the pair. That is the property: the program's output is a function of
# its input and nothing else.
if (($seenT[65001] -ne $seenT[850]) -or ($seenT[850] -ne $seenT[437])) {
    Write-Host '        T: the same program gave different bytes under different codepages' -ForegroundColor DarkGray
    foreach ($cp in 65001, 850, 437) { Write-Host ("        {0}: {1}" -f $cp, $seenT[$cp]) -ForegroundColor DarkGray }
    $okT = $false
}
if ($okT) { Write-Host "PASS  T:a program's own output is its input, not its console (chcp 65001, 850, 437)" -ForegroundColor Green }
else { Write-Host 'FAIL  T:the console codepage reached the program' -ForegroundColor Red }

# --- U: THE FINAL NAME GETS A FILE ONLY WHEN THE PACK IS FINISHED --------------
#
# `pack` used to open the output with fmCreate and write the stub, the payload,
# the trailer and finally the mark -- the mark last, because half of what it
# records is the finished length. So between the stub landing and the trailer
# being written, the file at the user's chosen name WAS A BARE STUB, and a bare
# stub is the CLI by design (block K pins that, correctly): an interpreter prompt
# that reads EOF and exits 0. A crash, a Ctrl+C or a full disk in that window
# replaced an application with something that runs and succeeds having done
# nothing that was asked.
#
# MEASURED on 2026-10-04, 80 kills at random points inside a 0.027 s pack: 4 left
# exactly that, at 4,942,336 bytes against a complete 4,942,519 -- short by the
# 151-byte payload and the 32-byte trailer, which places the kill precisely. A
# report from PhosphorIDE had measured 2 of 80 plus one CI hang. After the repair,
# 0 of 80 on Windows and 0 of 60 on Linux.
#
# THAT MEASUREMENT IS NOT THIS BLOCK, deliberately, and this block DOES NOT PIN
# THE DEFECT. Both halves are measured, not assumed.
#
# Not here, because killing a 27 ms process at a random offset is a race, and a
# racing assertion in a runner is a flake on its way to being switched off: this
# tree spent three attempts on one such case in September, and the second attempt
# was green, deterministic, better argued than what it replaced, and measured
# NOTHING -- only mutating the code found that out.
#
# So the same question was asked of this block, the same way. With the repair
# reverted -- packing straight into the final name again -- ALL THREE CHECKS BELOW
# STILL PASS. They are a regression guard for what the repair must not break, and
# they are not evidence that the repair is present. What distinguishes the two
# builds is tests/pack_interrupt_probe.py, which caught the reverted build at 3 of
# 60 and passes the repaired one at 0 of 80. Run it when you touch PackFile; it is
# not run from here, and the paragraph above says why.
#
# What IS pinned here is every property of the repair that holds without a clock:
#
#   1. a rebuild over an existing application still produces the application,
#      byte-exact. This is the case the kill harness never touched -- it deleted
#      the target before every trial -- and it is the one the repair could have
#      broken, because replacing now depends on a MOVE succeeding over an existing
#      name where it used to be an fmCreate truncating in place.
#   2. a target its owner marked read-only is refused, and survives. Both
#      platforms, which they did NOT do when the repair first landed: MoveFileEx
#      respects the attribute, rename(2) does not look at it, so Windows refused
#      and Linux silently replaced. The explicit check makes them agree.
#   3. a finished pack leaves no .packing-* file beside the output.
$okU = $true

# 1. the ordinary rebuild, over a name that already holds an application
$reb = Join-Path $tmp 'phosphor_rebuild.exe'
Copy-Item $packExe $reb -Force
& $exe 'pack' $pbc $reb 2>&1 | Out-Null
$rebCode = $LASTEXITCODE
$outU = Join-Path $tmp 'phosphor_hello.U.actual'
cmd /c "`"$reb`" < NUL > `"$outU`""
$rebRun = $LASTEXITCODE
if ($rebCode -ne 0 -or $rebRun -ne 0) {
    Write-Host ("        U: a rebuild over an existing application: pack {0}, run {1}" -f $rebCode, $rebRun) -ForegroundColor DarkGray
    $okU = $false
} elseif (-not (Test-Golden 'U:rebuilt in place ' $outU $expectedBytes)) { $okU = $false }

# 2. a read-only target is refused, and is still there afterwards
$roU = Join-Path $tmp 'phosphor_readonly.exe'
[System.IO.File]::WriteAllBytes($roU, [Text.Encoding]::ASCII.GetBytes('PRECIOUS'))
[System.IO.File]::SetAttributes($roU, [System.IO.FileAttributes]::ReadOnly)
$roOut = Join-Path $tmp 'phosphor_readonly.err'
cmd /c "`"$exe`" pack `"$pbc`" `"$roU`" > `"$roOut`" 2>&1"
$roCode = $LASTEXITCODE
[System.IO.File]::SetAttributes($roU, [System.IO.FileAttributes]::Normal)
$roBytes = [System.IO.File]::ReadAllBytes($roU)
$roText = Get-Content -Raw $roOut
if ($null -eq $roText) { $roText = '' }
$roKept = ($roBytes.Length -eq 8) -and
          ([Text.Encoding]::ASCII.GetString($roBytes) -eq 'PRECIOUS')
if ($roCode -eq 0 -or -not $roKept) {
    Write-Host ("        U: a read-only target: pack exited {0}, original kept={1}" -f $roCode, $roKept) -ForegroundColor DarkGray
    Write-Host ("        U: it said '{0}'" -f ($roText -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    $okU = $false
}

# 3. nothing left beside a finished output
$litter = @(Get-ChildItem -Path $tmp -Filter '*.packing-*' -ErrorAction SilentlyContinue)
if ($litter.Count -ne 0) {
    Write-Host ("        U: {0} temporary file(s) left beside a finished pack: {1}" -f
                $litter.Count, ($litter.Name -join ', ')) -ForegroundColor DarkGray
    $okU = $false
}

if ($okU) { Write-Host 'PASS  U:pack writes the final name only when finished (rebuild, read-only, no litter)' -ForegroundColor Green }
else { Write-Host 'FAIL  U:pack left the final name or a temporary in the wrong state' -ForegroundColor Red }

# --- V: A CONSOLE MADE AGAIN GETS WHAT THE PROGRAM AND THE HOST WRITE ------------
#
# crt_hideconsole() then crt_showconsole() used to give a program a new console
# that received nothing: not its `println`, not the host's diagnostic of the
# fault that followed. Both went to the console it had let go of, and both
# writes succeeded there, so nothing said so. tests/console_reshow_test.py
# attaches to the new console and reads its screen buffer; its header records
# the mechanism and the two mutations it was watched failing under.
#
# Windows only, and the bash twin says so: there is no console to let go of on
# Linux. It opens a console window for about a second, by necessity -- the case
# IS a process that owns its own console.
$vOut = Join-Path $tmp 'phosphor_reshow.out'
cmd /c "python `"$root\tests\console_reshow_test.py`" `"$exe`" > `"$vOut`" 2>&1"
$vCode = $LASTEXITCODE
$vText = Get-Content -Raw $vOut
if ($null -eq $vText) { $vText = '' }
$vTally = ([regex]::Match($vText, 'PASS \d+\s+FAIL \d+')).Value
$okV = ($vCode -eq 0)
if ($okV) { Write-Host ("PASS  V:a re-shown console gets println, diagnostics and input ({0})" -f $vTally) -ForegroundColor Green }
else {
    Write-Host ("FAIL  V:a re-shown console (exit {0})" -f $vCode) -ForegroundColor Red
    $vText -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

# --- W: A SECOND THREAD'S STDERR IS THE ONE THE MAIN THREAD SET UP ---------------
#
# The five standard text files are threadvars, and the RTL re-opens them in every
# thread over the startup handles and the CONSOLE code page -- so block S's pin
# held for the main thread's copies only. `phosphor --diag` writes one line from
# the main thread and one from a second thread. Measured before the repair, stderr
# to a file:
#
#   chcp 850    main c3 a9   thread 82
#   chcp 65001  main c3 a9   thread c3 a9
#   chcp 437    main c3 a9   thread 82
#
# host/packages/PhosphorStdIO.pas makes every thread copy the main thread's
# decision before its first line, through the thread manager, so a thread written
# tomorrow -- or started by a library -- cannot miss it. Watched failing with
# InstallThreadConformance removed: 82 again under 850 and 437.
$okW = $true
foreach ($cp in 850, 65001, 437) {
    $errW = Join-Path $tmp "w$cp.err"
    $batW = Join-Path $tmp "w$cp.bat"
    $bodyW = "@echo off`r`nchcp $cp >nul`r`n`"$exe`" --diag < NUL > NUL 2> `"$errW`"`r`nexit /b %ERRORLEVEL%`r`n"
    [System.IO.File]::WriteAllBytes($batW, [Text.Encoding]::ASCII.GetBytes($bodyW))
    cmd /c "`"$batW`"" | Out-Null
    $codeW = $LASTEXITCODE
    $textW = [Text.Encoding]::GetEncoding(28591).GetString([System.IO.File]::ReadAllBytes($errW))
    foreach ($who in 'the main thread', 'a thread') {
        $lineW = ($textW -split "`n") | Where-Object { $_ -like "stderr from $who*" } | Select-Object -First 1
        $tailW = ''
        if ($lineW) {
            $tailW = ([Text.Encoding]::GetEncoding(28591).GetBytes(
                ($lineW.Substring($lineW.IndexOf('caf') + 3)).TrimEnd("`r")) |
                ForEach-Object { '{0:x2}' -f $_ }) -join ' '
        }
        if ($codeW -ne 0 -or $tailW -ne 'c3 a9') {
            Write-Host ("        W: under chcp {0} (exit {1}) stderr from {2}: '{3}'; the whole stderr: {4}" -f
                        $cp, $codeW, $who, $tailW, ($textW -replace "`r?`n", ' | ')) -ForegroundColor DarkGray
            $okW = $false
        }
    }
}
if ($okW) { Write-Host "PASS  W:a second thread's stderr is UTF-8 like the main thread's (chcp 850, 65001, 437)" -ForegroundColor Green }
else { Write-Host "FAIL  W:a thread's standard files are not the main thread's" -ForegroundColor Red }

# --- X: A PACKED GUI APPLICATION, END TO END ------------------------------------
#
# Every other GUI check runs inside phosphorguitest, which is not what ships, and
# examples/gui_demo.bas is only compiled. tests/gui_pack_test.py compiles and PACKS
# a program with a form and a timer inside app_run(), starts the packed executable,
# and asks the WINDOWING SYSTEM -- not the program -- whether a visible window with
# that caption belongs to that process. Then it ends it through a sentinel or by
# closing the window, and checks the exit code, the output and what the handler
# saw. Six cases here, including --no-console releasing the console it was started
# with; its header has the list and the mutation it was watched failing under.
# Opens a few windows for about a second each, by necessity.
$xOut = Join-Path $tmp 'phosphor_guipack.out'
cmd /c "python `"$root\tests\gui_pack_test.py`" `"$exe`" > `"$xOut`" 2>&1"
$xCode = $LASTEXITCODE
$xText = Get-Content -Raw $xOut
if ($null -eq $xText) { $xText = '' }
$xTally = ([regex]::Match($xText, 'PASS \d+\s+FAIL \d+')).Value
$okX = ($xCode -eq 0)
if ($okX) { Write-Host ("PASS  X:a packed GUI application opens its window and exits clean ({0})" -f $xTally) -ForegroundColor Green }
else {
    Write-Host ("FAIL  X:a packed GUI application (exit {0})" -f $xCode) -ForegroundColor Red
    $xText -split "`r?`n" | Where-Object { $_ -match 'FAIL|SETUP' } | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkGray }
}

# --- Y: chdir("") WITH NO SANDBOX IN FORCE --------------------------------------
# Every suite runner is sandboxed, and the sandbox refuses "" itself, so this
# defect lived only where no root is installed -- the console host run plainly. The
# RTL's ChDir returns early on '' and reports no error, so chdir("") and
# dir_setcurrent("") answered 1, having moved nothing, until 2026-10-07. Expected
# from docs/libraries/sys.md and io.md: refused -- 0, ioerror() 5 -- and the working
# directory where it was.
$yBas = Join-Path $tmp 'phosphor_chdir_empty.bas'
$yOut = Join-Path $tmp 'phosphor_chdir_empty.out'
Set-Content -LiteralPath $yBas -Encoding ascii -Value @(
    'here$ = dir_getcurrent$()',
    'println str$(chdir("")) + " " + str$(ioerror())',
    'println str$(dir_setcurrent("")) + " " + str$(ioerror())',
    'if dir_getcurrent$() = here$ then println "same" else println "moved"'
)
cmd /c "`"$exe`" `"$yBas`" < NUL > `"$yOut`" 2>&1"
$yText = (Read-Text $yOut) -replace "`r", ''
$okY = ($LASTEXITCODE -eq 0) -and ($yText.TrimEnd() -ceq "0 5`n0 5`nsame")
if ($okY) { Write-Host 'PASS  Y:chdir("") with no sandbox is refused (0, ioerror 5) and moves nothing' -ForegroundColor Green }
else {
    Write-Host 'FAIL  Y:chdir("") with no sandbox answered something other than a refusal' -ForegroundColor Red
    Write-Host ("        said: " + ($yText -replace "`n", ' / ')) -ForegroundColor DarkGray
}

# --- Z: ONE VALUE PER FLAG, AND NO OUTPUT THAT NAMES AN INPUT -------------------
# Round 2 of the adversarial loop, 2026-10-09. Two findings and their class:
#
#   A SECOND --sandbox SILENTLY REPLACED THE FIRST. `--sandbox cage --sandbox .`
#   ran with the WIDER root, at exit 0: a wrapper that adds its own --sandbox in
#   front of a caller's arguments had its cage widened by the caller. Every
#   single-valued flag had the same last-wins assignment; each is now refused
#   when repeated (exit 2, naming the flag). docs/decisions.md has the list.
#
#   --out NAMING THE PROGRAM ITSELF TRUNCATED IT BEFORE IT WAS READ.
#   TConsoleHost.Create opened the output with fmCreate before ReadSource ran, so
#   the program read back as empty, ran, and exited 0 -- with the source gone.
#   Now refused before anything is opened, by every spelling that reaches the
#   same file (case on Windows, a `..` detour, a hard link), and the same rule
#   holds for every output path the host takes: compile's .pbc, compile's
#   --names file, pack's executable, and the binary pack copies itself from.
#
# Every expectation is "refused, exit 2, and the file that would have been
# destroyed is byte-identical afterwards" -- derived from what the user asked
# for, never from a run.
$okZ = $true
$zDir = Join-Path $tmp 'phosphor_z'
New-Item -ItemType Directory -Force $zDir | Out-Null
New-Item -ItemType Directory -Force (Join-Path $zDir 'cage') | Out-Null
$zBas = Join-Path $zDir 'job.bas'
Set-Content -LiteralPath $zBas -Encoding ascii -Value @(
    'println "SECRET-OUTPUT"',
    'n = file_writealltext("escaped_outside.txt", "ESCAPED")'
)
$zBasBytes = [IO.File]::ReadAllBytes($zBas)
$zLog = Join-Path $tmp 'phosphor_z.txt'
$zEscaped = Join-Path $zDir 'escaped_outside.txt'
function Invoke-Z([string] $tail) {
    cmd /c "cd /d `"$zDir`" && `"$exe`" $tail < NUL > `"$zLog`" 2>&1"
    $script:zCode = $LASTEXITCODE
    return (Read-Text $zLog)
}
function Same-Bytes([string] $path, [byte[]] $want) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    # A loop, not Compare-Object: a TRUNCATED file is the failure under test, and
    # Compare-Object refuses an empty array as a null argument -- which under
    # ErrorActionPreference Stop would end the run instead of reporting it.
    $got = [IO.File]::ReadAllBytes($path)
    if ($got.Length -ne $want.Length) { return $false }
    for ($k = 0; $k -lt $got.Length; $k++) { if ($got[$k] -ne $want[$k]) { return $false } }
    return $true
}
function Z-Fail([string] $what, [string] $said) {
    Write-Host ("        {0}: exit {1}, said '{2}'" -f $what, $zCode, ($said -replace "`r?`n", ' / ')) -ForegroundColor DarkGray
    $script:okZ = $false
}

# Z1. --sandbox twice: refused, and the wider root never takes effect.
if (Test-Path $zEscaped) { Remove-Item $zEscaped -Force }
$t = Invoke-Z '--sandbox cage --sandbox . job.bas'
if (($zCode -ne 2) -or ($t -notlike '*--sandbox is given twice*') -or ($t -like '*SECRET-OUTPUT*') -or
    (Test-Path $zEscaped)) { Z-Fail '--sandbox cage --sandbox .' $t }

# Z2. --out twice: refused, and neither file is created.
$zA = Join-Path $zDir 'a.txt'; $zB = Join-Path $zDir 'b.txt'
$t = Invoke-Z '--out a.txt --out b.txt job.bas'
if (($zCode -ne 2) -or ($t -notlike '*--out is given twice*') -or (Test-Path $zA) -or (Test-Path $zB)) {
    Z-Fail '--out a.txt --out b.txt' $t }

# Z3. --out naming the program, four spellings of one file. Each must leave the
#     source byte-identical. The case spelling is Windows-only: NTFS is
#     case-insensitive, so JOB.BAS IS job.bas here, and on Linux it is not.
$null = cmd /c "mklink /H `"$(Join-Path $zDir 'link.bas')`" `"$zBas`" > NUL 2>&1"
$zSpellings = @('job.bas', 'JOB.BAS', 'cage\..\job.bas', "`"$zBas`"")
if (Test-Path (Join-Path $zDir 'link.bas')) { $zSpellings += 'link.bas' }
else { Write-Host '        (no hard link could be made here; that spelling is not asked)' -ForegroundColor DarkGray }
foreach ($sp in $zSpellings) {
    $t = Invoke-Z "--out $sp job.bas"
    if (($zCode -ne 2) -or ($t -notlike '*names the program*') -or (-not (Same-Bytes $zBas $zBasBytes))) {
        Z-Fail "--out $sp job.bas" $t
        [IO.File]::WriteAllBytes($zBas, $zBasBytes)   # restore, so the next spelling is judged alone
    }
}
# ...and the documented case still works: another file is written.
$zReal = Join-Path $zDir 'real.txt'
if (Test-Path $zReal) { Remove-Item $zReal -Force }
$t = Invoke-Z '--out real.txt job.bas'
if (($zCode -ne 0) -or (-not (Test-Path $zReal)) -or ((Read-Text $zReal) -notlike '*SECRET-OUTPUT*')) {
    Z-Fail '--out real.txt job.bas (must still work)' $t }

# Z4. compile: the .pbc naming the source, and naming the --names file.
$t = Invoke-Z 'compile job.bas JOB.BAS'
if (($zCode -ne 2) -or ($t -notlike '*names the*') -or (-not (Same-Bytes $zBas $zBasBytes))) {
    Z-Fail 'compile job.bas JOB.BAS' $t; [IO.File]::WriteAllBytes($zBas, $zBasBytes) }
$zNames = Join-Path $zDir 'names.txt'
Set-Content -LiteralPath $zNames -Encoding ascii -Value 'nosuchname:n'
$zNamesBytes = [IO.File]::ReadAllBytes($zNames)
$t = Invoke-Z 'compile --check --names names.txt job.bas names.txt'
if (($zCode -ne 2) -or ($t -notlike '*names the*') -or (-not (Same-Bytes $zNames $zNamesBytes))) {
    Z-Fail 'compile --check --names names.txt job.bas names.txt' $t }

# Z5. pack: the executable naming the .pbc, and naming the binary it copies
#     itself from. The second runs a COPY of the interpreter, so a refusal that
#     failed could only ever overwrite the copy.
$zPbc = Join-Path $zDir 'job.pbc'
$null = Invoke-Z 'compile job.bas job.pbc'
$zPbcBytes = [IO.File]::ReadAllBytes($zPbc)
$t = Invoke-Z 'pack job.pbc .\job.pbc'
if (($zCode -ne 2) -or ($t -notlike '*names the*') -or (-not (Same-Bytes $zPbc $zPbcBytes))) {
    Z-Fail 'pack job.pbc .\job.pbc' $t }
# Its own .pbc, so this case is judged alone even if the one above broke job.pbc.
$null = Invoke-Z 'compile job.bas stubjob.pbc'
$zStub = Join-Path $zDir 'stubcopy.exe'
Copy-Item -LiteralPath $exe -Destination $zStub -Force
$zStubBytes = [IO.File]::ReadAllBytes($zStub)
cmd /c "cd /d `"$zDir`" && `"$zStub`" pack stubjob.pbc stubcopy.exe < NUL > `"$zLog`" 2>&1"
$zCode = $LASTEXITCODE
$t = Read-Text $zLog
if (($zCode -ne 2) -or ($t -notlike '*names this binary*') -or (-not (Same-Bytes $zStub $zStubBytes))) {
    Z-Fail 'stubcopy pack stubjob.pbc stubcopy.exe' $t }

if ($okZ) { Write-Host 'PASS  Z:a repeated flag is refused, and no output may name an input (run, compile, pack)' -ForegroundColor Green }
else { Write-Host 'FAIL  Z:a repeated flag took the last value, or an output overwrote an input' -ForegroundColor Red }

# --- AA: THE ENVIRONMENT IS READ AS UTF-8 -----------------------------------------
# environ$ read the environment through the ANSI code page on Windows, so every
# non-ASCII value came back corrupted and a non-ASCII NAME was not found at all
# (round 3, 2026-10-09). No .bas runner can set a variable for the program it
# runs, so this block does: a name and a value outside ASCII, set for the child
# only, and the bytes the script reads compared with the UTF-8 encoding .NET
# makes of the same text -- not with anything Phosphor printed. The characters
# are built from code points so this file's own encoding cannot change them.
$aaName  = 'PHOSPHOR_T' + [char]0x00C9 + 'ST'                       # PHOSPHOR_TÉST
$aaValue = 'caf' + [char]0x00E9 + ' ' + [char]0x2211 + ' ' + [char]0x65E5 + [char]0x672C
$aaDir = Join-Path $tmp 'aa'
New-Item -ItemType Directory -Force $aaDir | Out-Null
$aaBas = Join-Path $aaDir 'env.bas'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($aaBas, ('println hex_encode$(environ$("' + $aaName + '"))' + "`n"), $utf8)
$aaWant = (($utf8.GetBytes($aaValue) | ForEach-Object { $_.ToString('x2') }) -join '')
[Environment]::SetEnvironmentVariable($aaName, $aaValue, 'Process')
$aaOut = Join-Path $aaDir 'env.out'
cmd /c "`"$exe`" `"$aaBas`" < NUL > `"$aaOut`" 2>&1"
$aaCode = $LASTEXITCODE
[Environment]::SetEnvironmentVariable($aaName, $null, 'Process')
$aaGot = (Read-Text $aaOut).Trim().ToLower()
$okAA = ($aaCode -eq 0) -and ($aaGot -eq $aaWant)
if ($okAA) { Write-Host 'PASS  AA:environ$ reads a non-ASCII name and value as UTF-8' -ForegroundColor Green }
else { Write-Host ("FAIL  AA:environ$ of a non-ASCII name: exit {0}, want {1}, got {2}" -f $aaCode, $aaWant, $aaGot) -ForegroundColor Red }

# --- AB: WITH NEITHER TEMP NOR TMP SET, THE TEMP DIRECTORY IS STILL A DIRECTORY ----
# HostTempDir read TEMP, then TMP, and answered "" when both were unset -- the
# RTL's GetTempDir did the same -- so temppath$() was "" and tempfilename$() the
# RELATIVE 'TMP00000.tmp', a file in the working directory (round 4,
# 2026-10-09). It now asks Windows' GetTempPathW, whose documentation gives
# the order TMP, TEMP, USERPROFILE, the Windows directory: with the first two
# unset, the answer is USERPROFILE with a trailing backslash. That is the
# expected value here, read from this process's own environment, not from
# anything Phosphor printed. No .bas runner can unset a variable for the
# program it runs, so this block does, for the child only.
$abDir = Join-Path $tmp 'ab'
New-Item -ItemType Directory -Force $abDir | Out-Null
$abBas = Join-Path $abDir 'tmp.bas'
[IO.File]::WriteAllText($abBas, ('println temppath$()' + "`n" + 'println tempfilename$()' + "`n"), $utf8)
$abOut = Join-Path $abDir 'tmp.out'
$abTemp = $env:TEMP; $abTmp = $env:TMP
$env:TEMP = $null; $env:TMP = $null
cmd /c "`"$exe`" `"$abBas`" < NUL > `"$abOut`" 2>&1"
$abCode = $LASTEXITCODE
$env:TEMP = $abTemp; $env:TMP = $abTmp
$abLines = @((Read-Text $abOut) -split "`r?`n")
$abWant = $env:USERPROFILE.TrimEnd('\') + '\'
$okAB = ($abCode -eq 0) -and ($abLines.Count -ge 2) -and ($abLines[0] -eq $abWant) -and
        ($abLines[1] -match ('^' + [regex]::Escape($abWant) + 'TMP\d{5}\.tmp$'))
if ($okAB) { Write-Host 'PASS  AB:with TEMP and TMP unset, temppath$ and tempfilename$ answer full paths' -ForegroundColor Green }
else { Write-Host ("FAIL  AB:TEMP and TMP unset: exit {0}, want '{1}' and a TMP#####.tmp in it, got '{2}'" -f $abCode, $abWant, ($abLines -join ' / ')) -ForegroundColor Red }

# --- AC: A VALUE THAT IS NOT WELL-FORMED IS STILL UTF-8 ------------------------
# The rule environ$ keeps on both systems (round 4, 2026-10-09; sys.md): what
# the OS holds that is not a well-formed character comes back as U+FFFD. Here
# it is an unpaired surrogate, which a Windows environment block can hold; the
# Linux twin sets raw bytes that are not UTF-8 and a name that is not, which is
# where the rule had been missing. Expected: 'a', EF BF BD, 'b' -- U+FFFD's
# UTF-8, from the Unicode Standard, not from a run.
$acName = 'PHOSPHOR_T_SURROGATE'
$acBas = Join-Path $abDir 'env.bas'
[IO.File]::WriteAllText($acBas, ('println hex_encode$(environ$("' + $acName + '"))' + "`n"), $utf8)
[Environment]::SetEnvironmentVariable($acName, ('a' + [char]0xD800 + 'b'), 'Process')
$acOut = Join-Path $abDir 'env.out'
cmd /c "`"$exe`" `"$acBas`" < NUL > `"$acOut`" 2>&1"
$acCode = $LASTEXITCODE
[Environment]::SetEnvironmentVariable($acName, $null, 'Process')
$acGot = (Read-Text $acOut).Trim().ToLower()
$okAC = ($acCode -eq 0) -and ($acGot -eq '61efbfbd62')
if ($okAC) { Write-Host 'PASS  AC:environ$ answers U+FFFD for what is not a character' -ForegroundColor Green }
else { Write-Host ("FAIL  AC:environ$ of an unpaired surrogate: exit {0}, want 61efbfbd62, got {1}" -f $acCode, $acGot) -ForegroundColor Red }
# ROUND 7 (2026-10-11): the same value used as a PATH is not shown, it is used --
# and U+FFFD names another directory. TEMP=tdir<D800> made temppath$ answer
# tdir<U+FFFD> and a program wrote there. The rule (sys.md, temppath$): a value
# that cannot be spelled is skipped as if unset, so with TMP=tdir the answer is
# tdir\ -- TMP's own value plus the separator, written here, not read off a run
# -- and the file lands in tdir. A decoy tdir<U+FFFD> exists, so a wrong answer
# can write somewhere and be seen doing it.
# ROUND 8 (2026-10-11): and the order goes ON past an unusable answer. With
# both unusable -- or just ONE set, and unusable -- GetTempPathW re-reads that
# same value, and round 7 answered "": temppath$() + name was then a RELATIVE
# name, and a program wrote into its working directory. Windows' documented
# order is TMP, TEMP, USERPROFILE, the Windows directory, so the answer is
# USERPROFILE\ (this process's own, not anything Phosphor printed), and with
# USERPROFILE unusable too, the Windows directory's Temp (.NET's
# GetFolderPath('Windows') + \Temp\). These runs only PRINT: a write would land
# in the profile folder.
$acT = Join-Path $abDir 'tdir'
$acDecoy = $acT + [string][char]0xFFFD
New-Item -ItemType Directory -Force $acT, $acDecoy | Out-Null
foreach ($d in $acT, $acDecoy) { $f = Join-Path $d 'written.txt'; if (Test-Path $f) { [IO.File]::Delete($f) } }
$acTBas = Join-Path $abDir 'tmpw.bas'
[IO.File]::WriteAllText($acTBas, ('println hex_encode$(temppath$())' + "`n" + 'if temppath$() <> "" then' + "`n" +
    '  open temppath$() + "written.txt" for output as #1' + "`n" + '  print #1, "x"' + "`n" + '  close #1' + "`n" + 'end if' + "`n"), $utf8)
$acTOut = Join-Path $abDir 'tmpw.out'
$acSaveTemp = $env:TEMP; $acSaveTmp = $env:TMP
$env:TEMP = $acT + [string][char]0xD800; $env:TMP = $acT
cmd /c "`"$exe`" `"$acTBas`" < NUL > `"$acTOut`" 2>&1"
$acTCode = $LASTEXITCODE
$acTGot1 = (Read-Text $acTOut).Trim().ToLower()
$env:TEMP = $acSaveTemp; $env:TMP = $acSaveTmp
$acTWant = (($utf8.GetBytes($acT + '\') | ForEach-Object { $_.ToString('x2') }) -join '')
$okACT = ($acTCode -eq 0) -and ($acTGot1 -eq $acTWant) -and (Test-Path (Join-Path $acT 'written.txt')) -and
         -not (Test-Path (Join-Path $acDecoy 'written.txt'))
if ($okACT) { Write-Host 'PASS  AC:a TEMP that cannot name a directory is skipped, not read as another' -ForegroundColor Green }
else { Write-Host ("FAIL  AC:TEMP with an unpaired surrogate: exit {0}, want {1}, got {2}; decoy written: {3}" -f
       $acTCode, $acTWant, $acTGot1, (Test-Path (Join-Path $acDecoy 'written.txt'))) -ForegroundColor Red }
# The fallback cases: temppath$, and whether tempfilename$ is a name inside it.
$acFBas = Join-Path $abDir 'tmpf.bas'
[IO.File]::WriteAllText($acFBas, ((@('t$ = temppath$()', 'f$ = tempfilename$()', 'println hex_encode$(t$)',
    'ok = 0', 'if len(f$) > len(t$) then', '  if left$(f$, len(t$)) = t$ then', '    ok = 1', '  end if',
    'end if', 'println str$(ok)') -join "`n") + "`n"), $utf8)
$acBad = $acT + [string][char]0xD800
$acProfile = $env:USERPROFILE.TrimEnd('\') + '\'
# ROUND 9 (2026-10-11): the last step is the Windows DIRECTORY, as Windows
# documents it -- and as GetTempPathW answers with nothing set -- not its Temp
# subdirectory: with USERPROFILE unset, an UNUSABLE TEMP answered
# C:\Windows\Temp\ and an UNSET one C:\Windows\, so "skipped as if unset" was
# false. Both cases are here now, and must agree.
$acWinDir = [Environment]::GetFolderPath('Windows').TrimEnd('\') + '\'
# AND EVERY VALUE IS MADE FULL, as GetTempPathW makes the one it picks
# (GetFullPathNameW): TEMP=foo answered foo\ and TEMP=C: the drive's root.
# These run in $abDir, so the expected answers are written out from it: foo
# and ..\x against it, and C: -- the current directory on drive C:, which is
# $abDir itself when $abDir is on C: (it lives under the user's temp
# directory). A value no full path can be made of (" ") is skipped like an
# unpaired surrogate.
$acRunDir = [IO.Path]::GetFullPath($abDir).TrimEnd('\')
$acParent = Split-Path -Parent $acRunDir
$okACF = $true
$acCases = @(@('both unusable', $acBad, $acBad, $null, $acProfile),
             @('TEMP alone, unusable', $acBad, '', $null, $acProfile),
             @('TMP alone, unusable', '', $acBad, $null, $acProfile),
             @('USERPROFILE unusable too', $acBad, $acBad, $acBad, $acWinDir),
             @('USERPROFILE unset, TEMP and TMP unset', '', '', '-', $acWinDir),
             @('USERPROFILE unset, TEMP unusable', $acBad, '', '-', $acWinDir),
             @('TEMP relative', 'foo', '', $null, ($acRunDir + '\foo\')),
             @('TEMP relative to the parent', '..\x', '', $null, ($acParent + '\x\')),
             @('TMP relative', '', 'bar', $null, ($acRunDir + '\bar\')),
             @('TEMP a blank', ' ', '', $null, $acProfile))
if ($acRunDir.StartsWith('C:\', [StringComparison]::OrdinalIgnoreCase)) {
    $acCases += ,@('TEMP drive-relative C:', 'C:', '', $null, ($acRunDir + '\')) }
foreach ($c in $acCases) {
    $acSaveTemp = $env:TEMP; $acSaveTmp = $env:TMP; $acSaveProf = $env:USERPROFILE
    if ($c[1] -eq '') { $env:TEMP = $null } else { $env:TEMP = $c[1] }
    if ($c[2] -eq '') { $env:TMP = $null } else { $env:TMP = $c[2] }
    if ($c[3] -eq '-') { $env:USERPROFILE = $null } elseif ($null -ne $c[3]) { $env:USERPROFILE = $c[3] }
    cmd /c "cd /d `"$abDir`" && `"$exe`" `"$acFBas`" < NUL > `"$acTOut`" 2>&1"
    $acFCode = $LASTEXITCODE
    $env:TEMP = $acSaveTemp; $env:TMP = $acSaveTmp; $env:USERPROFILE = $acSaveProf
    $acFGot = @((Read-Text $acTOut).Trim().ToLower() -split "`r?`n")
    $acFWant = (($utf8.GetBytes($c[4]) | ForEach-Object { $_.ToString('x2') }) -join '')
    if (-not (($acFCode -eq 0) -and ($acFGot.Count -ge 2) -and ($acFGot[0] -eq $acFWant) -and ($acFGot[1] -eq '1'))) {
        $okACF = $false
        Write-Host ("FAIL  AC:{0}: exit {1}, want {2} and a temp file name inside it, got '{3}'" -f
                    $c[0], $acFCode, $acFWant, ($acFGot -join ' / ')) -ForegroundColor Red }
}
if ($okACF) { Write-Host 'PASS  AC:the temp directory is a full path: TEMP, TMP, USERPROFILE, the Windows directory, each skipped alike when unusable' -ForegroundColor Green }
# A RELATIVE VALUE FOLLOWS THE WORKING DIRECTORY, as GetTempPathW's does: the
# answer is made full at each call. What must hold is that it is FULL both
# times, and that tempfilename$ names a file in the answer of its own call.
$acCdBas = Join-Path $abDir 'tmpcd.bas'
[IO.File]::WriteAllText($acCdBas, ((@('println temppath$()', 'ok = mkdir("sub")', 'ok = chdir("sub")',
    'println temppath$()', 'println tempfilename$()', 'ok = chdir("..")', 'ok = rmdir("sub")') -join "`n") + "`n"), $utf8)
$acSaveTemp = $env:TEMP; $acSaveTmp = $env:TMP
$env:TEMP = 'foo'; $env:TMP = $null
cmd /c "cd /d `"$abDir`" && `"$exe`" `"$acCdBas`" < NUL > `"$acTOut`" 2>&1"
$acCdCode = $LASTEXITCODE
$env:TEMP = $acSaveTemp; $env:TMP = $acSaveTmp
$acCd = @((Read-Text $acTOut).Trim() -split "`r?`n")
$acCdWant1 = $acRunDir + '\foo\'; $acCdWant2 = $acRunDir + '\sub\foo\'
$okACC = ($acCdCode -eq 0) -and ($acCd.Count -ge 3) -and ($acCd[0] -eq $acCdWant1) -and ($acCd[1] -eq $acCdWant2) -and
         ($acCd[2] -match ('^' + [regex]::Escape($acCdWant2) + 'TMP\d{5}\.tmp$'))
if ($okACC) { Write-Host 'PASS  AC:a relative TEMP is made full against the working directory at each call, as GetTempPathW does' -ForegroundColor Green }
else { Write-Host ("FAIL  AC:TEMP=foo across a chdir: exit {0}, want '{1}', '{2}' and a name in it, got '{3}'" -f
       $acCdCode, $acCdWant1, $acCdWant2, ($acCd -join ' / ')) -ForegroundColor Red }
$okAC = $okAC -and $okACT -and $okACF -and $okACC

# --- AD: A PROGRAM'S OWN COMMAND LINE -------------------------------------------
# The twin of block AD in scripts/test.sh, whose comment carries the reason.
# Until 2026-10-10 a program could be given no arguments at all. Expected
# values are the arguments this block passes, in order, and cafe-acute's UTF-8
# (63 61 66 c3 a9) -- written out here, not taken from a run.
$okAD = $true
$adDir = Join-Path $tmp 'ad'
New-Item -ItemType Directory -Force $adDir | Out-Null
$adp = Join-Path $adDir 'args.bas'
[IO.File]::WriteAllText($adp, ('println str$(paramcount())' + "`n" + 'for i = 0 to paramcount()' + "`n" +
    '  println paramstr$(i)' + "`n" + 'next' + "`n" + 'println hex_encode$(paramstr$(paramcount()))' + "`n"), $utf8)
$adOut = Join-Path $adDir 'ad.stdout'
# Read as UTF-8, which is what the program writes: Read-Text goes through
# Get-Content, which Windows PowerShell 5.1 decodes in the ANSI code page.
function Read-AD([string] $path) {
    if (-not (Test-Path $path)) { return '' }
    return ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) -replace "`r", '').TrimEnd("`n")
}
function Invoke-AD([string] $line) {
    cmd /c "$line < NUL > `"$adOut`" 2>&1"
    $script:adCode = $LASTEXITCODE
    return (Read-AD $adOut)
}
function Want-AD([string[]] $lines) { return ($lines -join "`n") }
$cafe = 'caf' + [char]0xE9
$adGot = Invoke-AD "`"$exe`" `"$adp`" one `"two words`" $cafe"
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('3', $adp, 'one', 'two words', $cafe, '636166c3a9')))) {
    $okAD = $false; Write-Host ("FAIL  AD:three arguments: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adGot = Invoke-AD "`"$exe`" run `"$adp`" run"
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('1', $adp, 'run', '72756e')))) {
    $okAD = $false; Write-Host ("FAIL  AD:'run' after the file: got '{0}'" -f $adGot) -ForegroundColor Red }
$adFile = Join-Path $adDir 'ad.out'
if (Test-Path $adFile) { [IO.File]::Delete($adFile) }
$adGot = Invoke-AD "`"$exe`" `"$adp`" a --out `"$adFile`" b"
$adFileText = Read-AD $adFile
if (-not ($adCode -eq 0 -and $adGot -eq '' -and $adFileText -eq (Want-AD @('2', $adp, 'a', 'b', '62')))) {
    $okAD = $false; Write-Host ("FAIL  AD:--out after the file: exit {0}, stdout '{1}', file '{2}'" -f $adCode, $adGot, $adFileText) -ForegroundColor Red }
$adGot = Invoke-AD "`"$exe`" `"$adp`" -- --sandbox -5"
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('2', $adp, '--sandbox', '-5', '2d35')))) {
    $okAD = $false; Write-Host ("FAIL  AD:after --: got '{0}'" -f $adGot) -ForegroundColor Red }
$adGot = Invoke-AD "`"$exe`" `"$adp`" --sandbx cage"
if (-not ($adCode -eq 2 -and $adGot.Contains('unknown option --sandbx') -and $adGot.Contains('goes after --') -and -not $adGot.StartsWith('1'))) {
    $okAD = $false; Write-Host ("FAIL  AD:a misspelt option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adPbc = Join-Path $adDir 'args.pbc'
$adApp = Join-Path $adDir 'argsapp.exe'
& $exe compile $adp $adPbc | Out-Null
& $exe pack $adPbc $adApp | Out-Null
$adGot = Invoke-AD "`"$adApp`" --sandbox x"
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('2', $adApp, '--sandbox', 'x', '78')))) {
    $okAD = $false; Write-Host ("FAIL  AD:a packed application: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adIn = Join-Path $adDir 'debug.in'
[IO.File]::WriteAllText($adIn, "c`n", $utf8)
cmd /c "`"$exe`" debug `"$adp`" d1 -- --d2 < `"$adIn`" > `"$adOut`" 2> NUL"
$adCode = $LASTEXITCODE
$adGot = Read-AD $adOut
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('2', $adp, 'd1', '--d2', '2d2d6432')))) {
    $okAD = $false; Write-Host ("FAIL  AD:under the debugger: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# ROUND 5 (2026-10-10). The command line Windows hands a process is ONE string,
# and the launchers that build it (Python's subprocess, .NET, Go, Rust, MSYS)
# encode for Microsoft's rules: \" is a quote, 2n backslashes before a quote
# are n. This line is written into a .cmd file verbatim, so nothing between
# here and the process re-quotes it. Expected, by those rules (the
# CommandLineToArgvW documentation): three arguments, 'say "hi"', 'C:\My Dir\'
# (ONE trailing backslash) and 'tail'. FPC's ParamStr gave 'say \hi\' and a
# doubled backslash.
$adCmd = Join-Path $adDir 'split.cmd'
[IO.File]::WriteAllText($adCmd, ('@"' + $exe + '" "' + $adp + '" "say \"hi\"" "C:\My Dir\\" tail' + "`r`n"), [Text.Encoding]::ASCII)
$adGot = Invoke-AD "`"$adCmd`""
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('3', $adp, 'say "hi"', 'C:\My Dir\', 'tail', '7461696c')))) {
    $okAD = $false; Write-Host ("FAIL  AD:Microsoft's argv rules: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# an empty file name is refused, not skipped (it made the NEXT word the program)
$adGot = Invoke-AD "`"$exe`" `"`" `"$adp`""
if (-not ($adCode -eq 2 -and $adGot.Contains('file name is empty'))) {
    $okAD = $false; Write-Host ("FAIL  AD:an empty file name: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# "--" before the file: the next word is the file, the rest the program's;
# and "-" alone after the file is a word, not an option
$adGot = Invoke-AD "`"$exe`" -- `"$adp`" - --x"
if (-not ($adCode -eq 0 -and $adGot -eq (Want-AD @('2', $adp, '-', '--x', '2d2d78')))) {
    $okAD = $false; Write-Host ("FAIL  AD:-- before the file, - after it: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# the refusal no longer composes a command to copy (it proposed the unconfined run)
$adGot = Invoke-AD "`"$exe`" `"$adp`" --sandbx cage"
if (-not ($adCode -eq 2 -and -not $adGot.Contains('-- --sandbx'))) {
    $okAD = $false; Write-Host ("FAIL  AD:the refusal's hint: got '{0}'" -f $adGot) -ForegroundColor Red }
# ROUND 6 (2026-10-10). An unpaired UTF-16 surrogate on the Windows command line:
# FPC's UTF8Encode DROPPED it, so job<D800>.bas ran job.bas and --out
# log<D800>.txt truncated log.txt. Expected now: as an argument it is U+FFFD
# (the rule environ$ keeps: 61 EF BF BD 62); as a path it is refused, exit 2.
# Start-Process hands the string to CreateProcessW as it is, surrogate and all.
$adSur = [string][char]0xD800
$adRep = 'a' + [string][char]0xFFFD + 'b'
$adProc = Start-Process -FilePath $exe -ArgumentList ("`"$adp`" a" + $adSur + "b") -PassThru -NoNewWindow `
         -RedirectStandardOutput $adOut -RedirectStandardError (Join-Path $adDir 'sur.err')
$null = $adProc.Handle; $null = $adProc.WaitForExit(30000)
$adGot = Read-AD $adOut
if (-not ($adProc.ExitCode -eq 0 -and $adGot -eq (Want-AD @('1', $adp, $adRep, '61efbfbd62')))) {
    $okAD = $false; Write-Host ("FAIL  AD:an unpaired surrogate as an argument: exit {0}, got '{1}'" -f $adProc.ExitCode, $adGot) -ForegroundColor Red }
$adKeep = Join-Path $adDir 'keep.txt'
[IO.File]::WriteAllText($adKeep, 'PRECIOUS', $utf8)
$adProc = Start-Process -FilePath $exe -ArgumentList ("`"$adp`" --out `"" + (Join-Path $adDir ('keep' + $adSur + '.txt')) + "`"") -PassThru -NoNewWindow `
         -RedirectStandardOutput $adOut -RedirectStandardError (Join-Path $adDir 'sur2.err')
$null = $adProc.Handle; $null = $adProc.WaitForExit(30000)
$adErr = Read-AD (Join-Path $adDir 'sur2.err')
if (-not ($adProc.ExitCode -eq 2 -and $adErr.Contains('not valid Unicode') -and (Read-AD $adKeep) -eq 'PRECIOUS')) {
    $okAD = $false; Write-Host ("FAIL  AD:an unpaired surrogate in --out: exit {0}, keep.txt '{1}', stderr '{2}'" -f $adProc.ExitCode, (Read-AD $adKeep), $adErr) -ForegroundColor Red }
# A PACKED application whose OWN name holds one (round-6 review): it cannot open
# itself, and it said its embedded program was corrupt -- "Reinstall" for a file
# that is fine and only needs renaming. Expected: exit 2, the name named as the
# reason, and no word of corruption.
$adSurApp = Join-Path $adDir ('argsapp' + $adSur + '.exe')
[IO.File]::Copy($adApp, $adSurApp, $true)
$adProc = Start-Process -FilePath $adSurApp -PassThru -NoNewWindow `
         -RedirectStandardOutput $adOut -RedirectStandardError (Join-Path $adDir 'sur3.err')
$null = $adProc.Handle; $null = $adProc.WaitForExit(30000)
$adErr = Read-AD (Join-Path $adDir 'sur3.err')
if (-not ($adProc.ExitCode -eq 2 -and $adErr.Contains('not valid Unicode') -and -not $adErr.Contains('corrupt'))) {
    $okAD = $false; Write-Host ("FAIL  AD:a packed application named with an unpaired surrogate: exit {0}, stderr '{1}'" -f $adProc.ExitCode, $adErr) -ForegroundColor Red }
[IO.File]::Delete($adSurApp)
# ROUND 7 (2026-10-11): EVERY SITE, NOT ONE. Round 6 put RefuseBadWord in front
# of nine uses of a word as a path, and the cases above drove one of them (--out):
# with any other guard deleted -- including the headline, job<D800>.bas running
# job.bas -- every runner stayed green. One case per site now, each next to a
# DECOY: the file, directory or output the word reads as once its surrogate is
# U+FFFD. Without its guard a case opens the decoy (exit 0, "DECOY RAN"), binds
# the decoy cage, or writes the U+FFFD-named output; with it, exit 2, the
# diagnostic naming THAT site's word, and nothing written. Each runs in $adDir.
$adFix = [string][char]0xFFFD
$adSurIn = Join-Path $adDir 'sur.in'
[IO.File]::WriteAllText($adSurIn, "c`n", $utf8)
$adSurErr = Join-Path $adDir 'sur4.err'
function Invoke-ADSur([string] $argLine) {
    if (Test-Path $adOut) { [IO.File]::Delete($adOut) }
    $p = Start-Process -FilePath $exe -ArgumentList $argLine -PassThru -NoNewWindow -WorkingDirectory $adDir `
         -RedirectStandardOutput $adOut -RedirectStandardError $adSurErr -RedirectStandardInput $adSurIn
    $null = $p.Handle
    if (-not $p.WaitForExit(30000)) { $p.Kill(); $null = $p.WaitForExit(5000); $script:adCode = -1 }
    else { $script:adCode = $p.ExitCode }
    return ((Read-AD $adOut) + "`n" + (Read-AD $adSurErr))
}
$adJob = 'job' + $adSur + '.bas'
[IO.File]::WriteAllText((Join-Path $adDir ('job' + $adFix + '.bas')), "println `"DECOY RAN`"`n", $utf8)
New-Item -ItemType Directory -Force (Join-Path $adDir ('cage' + $adFix)) | Out-Null
[IO.File]::WriteAllText((Join-Path $adDir ('n' + $adFix + '.txt')), '', $utf8)
[IO.File]::Copy($adPbc, (Join-Path $adDir ('p' + $adFix + '.pbc')), $true)
$adMade = @('c1.pbc', ('o' + $adFix + '.pbc'), 'c2.pbc', 'p1.exe', ('app' + $adFix + '.exe'))
foreach ($m in $adMade) { $mp = Join-Path $adDir $m; if (Test-Path $mp) { [IO.File]::Delete($mp) } }
$adSites = @(
    @{ n='the program file';        a="`"$adJob`"";                                          w="the program's file name" },
    @{ n='the file after --';       a="-- `"$adJob`"";                                       w="the program's file name" },
    @{ n='--sandbox';               a="--sandbox `"cage$adSur`" `"$adp`"";                   w='the --sandbox directory' },
    @{ n='compile''s input';        a="compile `"$adJob`" c1.pbc";                           w='a file name' },
    @{ n='compile''s output';       a="compile `"$adp`" `"o$adSur.pbc`"";                    w='a file name' },
    @{ n='--names';                 a="compile --check --names `"n$adSur.txt`" `"$adp`" c2.pbc"; w='the --names file' },
    @{ n='pack''s input';           a="pack `"p$adSur.pbc`" p1.exe";                         w='a file name' },
    @{ n='pack''s output';          a="pack `"$adPbc`" `"app$adSur.exe`"";                   w='a file name' },
    @{ n='debug''s file';           a="debug `"$adJob`"";                                    w="the program's file name" },
    @{ n='debug''s file after --';  a="debug -- `"$adJob`"";                                 w="the program's file name" }
)
foreach ($s in $adSites) {
    $adGot = Invoke-ADSur $s.a
    if (-not ($adCode -eq 2 -and $adGot.Contains($s.w + ' holds a character that is not valid Unicode') -and
              -not $adGot.Contains('DECOY RAN'))) {
        $okAD = $false; Write-Host ("FAIL  AD:an unpaired surrogate in {0}: exit {1}, got '{2}'" -f $s.n, $adCode, $adGot) -ForegroundColor Red }
}
foreach ($m in $adMade) {
    if (Test-Path (Join-Path $adDir $m)) {
        $okAD = $false; Write-Host ("FAIL  AD:a refused surrogate word still wrote {0}" -f $m) -ForegroundColor Red }
}
# ROUND 7: compile and pack took a misspelt option for the OUTPUT name and wrote
# it, at exit 0 -- `pack x.pbc --no-consol` a CONSOLE program named
# "--no-consol". Expected: exit 2, the misspelt word named, no such file; with
# three words the word blamed is the option, not the real file after it; and a
# file named like an option still compiles after "--" (exit 0, its output there).
foreach ($m in @('--chek', '--no-consol', 'b.pbc', 'dash.pbc')) {
    $mp = Join-Path $adDir $m; if (Test-Path -LiteralPath $mp) { [IO.File]::Delete($mp) } }
$adGot = Invoke-ADSur "compile `"$adp`" --chek"
if (-not ($adCode -eq 2 -and $adGot.Contains('compile: unknown option --chek') -and -not (Test-Path -LiteralPath (Join-Path $adDir '--chek')))) {
    $okAD = $false; Write-Host ("FAIL  AD:compile with a misspelt option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adGot = Invoke-ADSur "pack `"$adPbc`" --no-consol"
if (-not ($adCode -eq 2 -and $adGot.Contains('pack: unknown option --no-consol') -and -not (Test-Path -LiteralPath (Join-Path $adDir '--no-consol')))) {
    $okAD = $false; Write-Host ("FAIL  AD:pack with a misspelt option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adGot = Invoke-ADSur "compile --chek `"$adp`" b.pbc"
if (-not ($adCode -eq 2 -and $adGot.Contains('unknown option --chek') -and -not $adGot.Contains('b.pbc') -and -not (Test-Path (Join-Path $adDir 'b.pbc')))) {
    $okAD = $false; Write-Host ("FAIL  AD:compile blames the misspelt option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
[IO.File]::WriteAllText((Join-Path $adDir '-dash.bas'), "println `"DASH`"`n", $utf8)
$adGot = Invoke-ADSur "compile -- -dash.bas dash.pbc"
if (-not ($adCode -eq 0 -and (Test-Path (Join-Path $adDir 'dash.pbc')))) {
    $okAD = $false; Write-Host ("FAIL  AD:compile -- names a file like an option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# an empty name after "--", and under debug, is refused too (it already was:
# these pin it, they did not find it)
$adGot = Invoke-AD "`"$exe`" -- `"`" `"$adp`""
if (-not ($adCode -eq 2 -and $adGot.Contains('file name is empty'))) {
    $okAD = $false; Write-Host ("FAIL  AD:-- followed by an empty name: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adGot = Invoke-AD "`"$exe`" debug `"`" `"$adp`""
if (-not ($adCode -eq 2 -and $adGot.Contains('file name is empty'))) {
    $okAD = $false; Write-Host ("FAIL  AD:debug with an empty name: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
# debug's refusal names debug's options, not run's
$adGot = Invoke-AD "`"$exe`" debug `"$adp`" --out x"
if (-not ($adCode -eq 2 -and $adGot.Contains('--break') -and -not $adGot.Contains('reads only --out'))) {
    $okAD = $false; Write-Host ("FAIL  AD:debug's refusal: got '{0}'" -f $adGot) -ForegroundColor Red }
# "debug --" before the file (round 6): without it "-dash.bas" is an unknown
# option; with it the file is named, and the refusal is for --bogus
$adGot = Invoke-AD "`"$exe`" debug -- -dash.bas --bogus"
if (-not ($adCode -eq 2 -and $adGot.Contains('unknown option --bogus after -dash.bas'))) {
    $okAD = $false; Write-Host ("FAIL  AD:debug -- names a file like an option: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
$adGot = Invoke-AD "`"$exe`" debug -- `"`""
if (-not ($adCode -eq 2 -and $adGot.Contains('file name is empty'))) {
    $okAD = $false; Write-Host ("FAIL  AD:debug -- followed by an empty name: exit {0}, got '{1}'" -f $adCode, $adGot) -ForegroundColor Red }
if ($okAD) { Write-Host 'PASS  AD:a program gets its own command line (run, --, a packed app, the debugger) and an unknown option is refused' -ForegroundColor Green }

# --- AE: A REAL MODAL FORM ------------------------------------------------------
# The twin of block AE in scripts/test.sh, whose comment carries the reason:
# phosphor's own ShowModal, a real window and nested loop, answered from inside
# it by a timer. Expected from the LCL: OK (button_modalresult@ 1) answers 1,
# form_close@ on a modal form answers 2 (mrCancel), the typed text survives,
# and the form is not left shown.
$aeDir = Join-Path $tmp 'ae'
New-Item -ItemType Directory -Force $aeDir | Out-Null
$aeBas = Join-Path $aeDir 'modal.bas'
[IO.File]::WriteAllText($aeBas, ((@('dlg@ = form@("Modal probe", 260, 120)', 'nm@ = edit@(dlg@)', 'ok@ = button@(dlg@)', 'button_modalresult@(ok@, 1)', 't@ = timer@()', 'timer_interval@(t@, 200)', 'timer_ontimer@(t@, "on_tick")', 'timer_enabled@(t@, 1)', 'mode = 1', 'r1 = form_showmodal(dlg@)', 'mode = 2', 'r2 = form_showmodal(dlg@)', 'timer_enabled@(t@, 0)', 'println str$(r1) + " " + str$(r2) + " " + edit_text$(nm@) + " " + str$(form_visible(dlg@))', 'end', 'function on_tick(s@)', '  if mode = 1 then', '    edit_text@(nm@, "typed")', '    button_click@(ok@)', '  else', '    form_close@(dlg@)', '  endif', '  return 0', 'endfunction') -join "`n") + "`n"), $utf8)
$aeOut = Join-Path $aeDir 'modal.out'
$aeP = Start-Process -FilePath $exe -ArgumentList "`"$aeBas`"" -PassThru -NoNewWindow -RedirectStandardOutput $aeOut -RedirectStandardError (Join-Path $aeDir 'modal.err')
$null = $aeP.Handle
$aeEnded = $aeP.WaitForExit(60000)
if (-not $aeEnded) { $aeP.Kill() }
$aeP.WaitForExit()
$aeGot = ([IO.File]::ReadAllText($aeOut) -replace "`r", '').TrimEnd("`n")
$okAE = $aeEnded -and ($aeP.ExitCode -eq 0) -and ($aeGot -eq '1 2 typed 0')
if ($okAE) { Write-Host 'PASS  AE:a real modal form waits, runs its handlers inside, and answers 1 for OK and 2 for a close' -ForegroundColor Green }
else { Write-Host ("FAIL  AE:a real modal form: ended={0} exit={1}, want '1 2 typed 0', got '{2}'" -f $aeEnded, $aeP.ExitCode, $aeGot) -ForegroundColor Red }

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
$afDir = Join-Path $tmp 'af'
New-Item -ItemType Directory -Force $afDir | Out-Null
function Invoke-AF([string] $name, [string[]] $lines) {
    $bas = Join-Path $afDir ($name + '.bas')
    [IO.File]::WriteAllText($bas, (($lines -join "`n") + "`n"), $utf8)
    $out = Join-Path $afDir ($name + '.out')
    $p = Start-Process -FilePath $exe -ArgumentList "`"$bas`"" -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError (Join-Path $afDir ($name + '.err'))
    $null = $p.Handle
    $ended = $p.WaitForExit(60000)
    if (-not $ended) { $p.Kill() }
    $p.WaitForExit()
    return @($ended, $p.ExitCode, ([IO.File]::ReadAllText($out) -replace "`r", '').TrimEnd("`n"))
}
$okAF = $true
$af = Invoke-AF 'afloop' @('dlg@ = form@("AF", 200, 100)', 'ok@ = button@(dlg@)', 'button_modalresult@(ok@, 1)', 'form_onclose@(dlg@, "on_close")', 'closes = 0', 'opened = 0', 'reentered = 0', 'inmodal = 0', 'r = -1', 'ticks2 = 0', 't1@ = timer@()', 'timer_interval@(t1@, 50)', 'timer_ontimer@(t1@, "on_t1")', 'timer_enabled@(t1@, 1)', 't3@ = timer@()', 'timer_interval@(t3@, 400)', 'timer_ontimer@(t3@, "on_t3")', 'timer_enabled@(t3@, 1)', 't2@ = timer@()', 'timer_interval@(t2@, 50)', 'timer_ontimer@(t2@, "on_t2")', 'timer_enabled@(t2@, 1)', 'app_run()', 'full$ = "cut"', 'if ticks2 >= 40 then full$ = "full"', 'println str$(r) + " " + str$(reentered) + " " + str$(closes) + " " + full$', 'end', 'function on_t1(s@)', '  if inmodal = 1 then', '    reentered = reentered + 1', '    return 0', '  end if', '  if opened = 0 then', '    opened = 1', '    inmodal = 1', '    r = form_showmodal(dlg@)', '    inmodal = 0', '  end if', '  return 0', 'end function', 'function on_t3(s@)', '  if inmodal = 1 then button_click@(ok@)', '  return 0', 'end function', 'function on_t2(s@)', '  ticks2 = ticks2 + 1', '  if ticks2 >= 40 and inmodal = 0 and opened = 1 then app_quit()', '  return 0', 'end function', 'function on_close(s@)', '  closes = closes + 1', '  return 0', 'end function')
if (-not ($af[0] -and $af[1] -eq 0 -and $af[2] -eq '1 0 1 full')) {
    $okAF = $false; Write-Host ("FAIL  AF:the modal in a loop: ended={0} exit={1}, want '1 0 1 full', got '{2}'" -f $af[0], $af[1], $af[2]) -ForegroundColor Red }
$af = Invoke-AF 'afend' @('dlg@ = form@("AF end", 200, 100)', 't@ = timer@()', 'timer_interval@(t@, 200)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'println "before"', 'r = form_showmodal(dlg@)', 'println "not reached"', 'end', 'function on_t(s@)', '  end', '  return 0', 'end function')
if (-not ($af[0] -and $af[1] -eq 0 -and $af[2] -eq 'before')) {
    $okAF = $false; Write-Host ("FAIL  AF:END inside a modal: ended={0} exit={1}, got '{2}'" -f $af[0], $af[1], $af[2]) -ForegroundColor Red }
if ($okAF) { Write-Host 'PASS  AF:a modal in a real loop: no timer re-entry, OK does not end app_run, END ends the program' -ForegroundColor Green }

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
#    fault. Expected: "before", exit 0, and no "carries on" on stderr;
#  - "the last window was closed" is asked again when the loop reads it, not
#    decided while a handler runs (round-6 diff review): a handler that closes
#    window A and shows window B (a wizard), and a window closed inside a modal
#    with main shown once the dialog is answered, both used to leave app_run
#    ended with a window still on screen. Expected: each loop ends only when
#    its last window closes, at the tick the program says.
#  - ROUND 7 (2026-10-11): a window leaving the screen (closed or freed) asks
#    app_run, which ends only if no TOP-LEVEL window is shown once every handler
#    has returned -- agembed, agorder, agfree, agtray, aghidden -- and the
#    in-modal flush frees only what was born inside the session (agradio). The
#    twin block in scripts/test.sh carries each case's expected value and why.
#  - ROUND 8 (2026-10-11): every door that makes a form a window, or stops it
#    being one, asks app_run the same question -- agembfree, agembpanel,
#    agembhidden, agvisible, agvisset; the expected values and why are in
#    the twin block in scripts/test.sh.
#  - ROUND 9 (2026-10-11): a move lands at once unless a walk may stand on
#    the list it leaves, and every rule reads the parent asked --
#    agmovefree, agmoveheld, agtrayembed, agreshow, agtrayheld, agviewleave;
#    the expected values and why are in the twin block in scripts/test.sh.
#  - ROUND 10 (2026-10-11): a radio choice the program makes while a dialog
#    is hidden is the choice once it is shown again -- agradioshow (two
#    modal sessions), agradioplain (form_show@ again, and a radio made while
#    it was hidden); the expected values and why are in the twin block in
#    scripts/test.sh.
$agDir = Join-Path $tmp 'ag'
New-Item -ItemType Directory -Force $agDir | Out-Null
function Invoke-AG([string] $name, [string[]] $lines) {
    $bas = Join-Path $agDir ($name + '.bas')
    [IO.File]::WriteAllText($bas, (($lines -join "`n") + "`n"), $utf8)
    $out = Join-Path $agDir ($name + '.out'); $err = Join-Path $agDir ($name + '.err')
    $agProc = Start-Process -FilePath $exe -ArgumentList "`"$bas`"" -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $agProc.Handle
    $ended = $agProc.WaitForExit(60000)
    if (-not $ended) { $agProc.Kill() }
    $agProc.WaitForExit()
    return @($ended, $agProc.ExitCode, ([IO.File]::ReadAllText($out) -replace "`r", '').TrimEnd("`n"), [IO.File]::ReadAllText($err))
}
$okAG = $true
$ag = Invoke-AG 'ag' @('main@ = form@("AG", 200, 100)', 'dlg@ = form@("AG dialog", 200, 100)', 'ok@ = button@(dlg@)', 'button_modalresult@(ok@, 1)', 'opened = 0', 't@ = timer@()', 'timer_interval@(t@, 50)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 't3@ = timer@()', 'timer_interval@(t3@, 300)', 'timer_ontimer@(t3@, "on_t3")', 'timer_enabled@(t3@, 1)', 'tw@ = timer@()', 'timer_interval@(tw@, 8000)', 'timer_ontimer@(tw@, "on_watchdog")', 'timer_enabled@(tw@, 1)', 'form_show@(main@)', 'app_run()', 'println "ended"', 'end', 'function on_t(s@)', '  if opened = 1 then return 0', '  opened = 1', '  r = form_showmodal(dlg@)', '  zero = 0', '  x = 1 / zero', '  return 0', 'end function', 'function on_t3(s@)', '  if form_visible(dlg@) = 0 then return 0', '  control_free(t@)', '  form_close@(main@)', '  button_click@(ok@)', '  return 0', 'end function', 'function on_watchdog(s@)', '  println "watchdog: app_run still running with no window"', '  app_quit()', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq 'ended' -and $ag[3].Contains('in the event handler on_t;'))) {
    $okAG = $false; Write-Host ("FAIL  AG:the sender freed inside its modal: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agend' @('dlg@ = form@("AG end", 200, 100)', 'form_onclosequery@(dlg@, "q?")', 'form_onclose@(dlg@, "c")', 't@ = timer@()', 'timer_interval@(t@, 200)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'println "before"', 'r = form_showmodal(dlg@)', 'end', 'function on_t(s@)', '  end', '  return 0', 'end function', 'function q?(s@)', '  return true', 'end function', 'function c(s@)', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq 'before' -and -not $ag[3].Contains('carries on'))) {
    $okAG = $false; Write-Host ("FAIL  AG:END inside a modal with close handlers: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agwiz' @('a@ = form@("A", 200, 100)', 'b@ = form@("B", 200, 100)', 'phase = 0', 't@ = timer@()', 'timer_interval@(t@, 200)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'tw@ = timer@()', 'timer_interval@(tw@, 8000)', 'timer_ontimer@(tw@, "on_wd")', 'timer_enabled@(tw@, 1)', 'form_show@(a@)', 'app_run()', 'println "app_run ended; phase " + str$(phase) + ", B visible " + str$(form_visible(b@))', 'end', 'function on_t(s@)', '  phase = phase + 1', '  if phase = 1 then', '    form_close@(a@)', '    form_show@(b@)', '  end if', '  if phase = 6 then form_close@(b@)', '  return 0', 'end function', 'function on_wd(s@)', '  println "watchdog"', '  app_quit()', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended; phase 6, B visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:close one window, show the next: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'aglatch' @('main@ = form@("Main", 200, 100)', 'dlg@ = form@("Login", 200, 100)', 'ok@ = button@(dlg@)', 'button_modalresult@(ok@, 1)', 'details@ = form@("Details", 200, 100)', 'opened = 0', 'phase = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 't2@ = timer@()', 'timer_interval@(t2@, 250)', 'timer_ontimer@(t2@, "on_t2")', 'timer_enabled@(t2@, 1)', 'tw@ = timer@()', 'timer_interval@(tw@, 8000)', 'timer_ontimer@(tw@, "on_wd")', 'timer_enabled@(tw@, 1)', 'app_run()', 'println "app_run ended; phase " + str$(phase) + ", main visible " + str$(form_visible(main@))', 'end', 'function on_t(s@)', '  if opened = 1 then return 0', '  opened = 1', '  r = form_showmodal(dlg@)', '  println "dialog answered " + str$(r)', '  form_show@(main@)', '  return 0', 'end function', 'function on_t2(s@)', '  phase = phase + 1', '  if phase = 1 then form_show@(details@)', '  if phase = 2 then form_close@(details@)', '  if phase = 3 then button_click@(ok@)', '  if phase = 8 then form_close@(main@)', '  return 0', 'end function', 'function on_wd(s@)', '  println "watchdog"', '  app_quit()', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "dialog answered 1`napp_run ended; phase 8, main visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:a window closed inside a modal: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agembed' @('main@ = form@("Main", 300, 200)', 'inner@ = form@("Inner", 100, 60)', 'control_parent@(inner@, main@)', 'control_visible@(inner@, 1)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then form_close@(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2, inner visible 1")) {
    $okAG = $false; Write-Host ("FAIL  AG:agembed -- a window leaving the screen ends app_run only when none is left: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agorder' @('a@ = form@("A", 200, 100)', 'b@ = form@("B", 200, 100)', 'form_show@(a@)', 'form_show@(b@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then', '    form_close@(a@)', '    control_visible@(b@, 0)', '  end if', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2")) {
    $okAG = $false; Write-Host ("FAIL  AG:agorder -- a window leaving the screen ends app_run only when none is left: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agfree' @('main@ = form@("Main", 200, 100)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then control_free(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2")) {
    $okAG = $false; Write-Host ("FAIL  AG:agfree -- a window leaving the screen ends app_run only when none is left: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agtray' @('main@ = form@("Main", 200, 100)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then control_visible@(main@, 0)', '  if ticks = 10 then app_quit()', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 10")) {
    $okAG = $false; Write-Host ("FAIL  AG:agtray -- a window leaving the screen ends app_run only when none is left: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'aghidden' @('settings@ = form@("Settings", 200, 100)', 'form_onclose@(settings@, "on_close")', 'closes = 0', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", onclose ran " + str$(closes)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 3 then form_close@(settings@)', '  if ticks = 10 then app_quit()', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function', 'function on_close(s@)', '  closes = closes + 1', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 10, onclose ran 1")) {
    $okAG = $false; Write-Host ("FAIL  AG:aghidden -- a window leaving the screen ends app_run only when none is left: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agradio' @('main@ = form@("main", 300, 200)', 'pnl@ = panel@(main@)', 'r1@ = radiobutton@(pnl@)', 'r2@ = radiobutton@(pnl@)', 'r3@ = radiobutton@(pnl@)', 'radio_checked@(r2@, 1)', 'radio_onchange@(r2@, "on_r2")', 'dlg@ = form@("dlg", 200, 100)', 'ok@ = button@(dlg@)', 'button_modalresult@(ok@, 1)', 'phase = 0', 'r = -1', 't@ = timer@()', 'timer_interval@(t@, 150)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'radio_checked@(r1@, 1)', 'timer_enabled@(t@, 0)', 'println "after: r2 " + str$(radio_checked(r2@)) + ", modal answered " + str$(r)', 'end', 'function on_r2(s@)', '  r = form_showmodal(dlg@)', '  return 0', 'end function', 'function on_t(s@)', '  phase = phase + 1', '  if phase = 1 then', '    control_free(r1@)', '    control_free(r3@)', '  end if', '  if phase = 3 then button_click@(ok@)', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "after: r2 0, modal answered 1")) {
    $okAG = $false; Write-Host ("FAIL  AG:agradio -- a modal session frees nothing born before it: ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agembfree' @('main@ = form@("Main", 300, 200)', 'inner@ = form@("Inner", 100, 60)', 'control_parent@(inner@, main@)', 'control_visible@(inner@, 1)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then x = control_free(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2, inner visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agembfree -- every door that makes or unmakes a window asks app_run (round 8): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agembpanel' @('main@ = form@("Main", 300, 200)', 'pnl@ = panel@(main@)', 'inner@ = form@("Inner", 100, 60)', 'control_parent@(inner@, pnl@)', 'control_visible@(inner@, 1)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", inner visible " + str$(form_visible(inner@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then x = control_free(pnl@)', '  if ticks = 4 then form_close@(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 4, inner visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agembpanel -- every door that makes or unmakes a window asks app_run (round 8): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agembhidden' @('main@ = form@("Main", 300, 200)', 'holder@ = form@("Holder", 300, 200)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then control_parent@(main@, holder@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2")) {
    $okAG = $false; Write-Host ("FAIL  AG:agembhidden -- every door that makes or unmakes a window asks app_run (round 8): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agvisible' @('main@ = form@("Main", 300, 200)', 'control_visible@(main@, 1)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then form_close@(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2, main visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agvisible -- every door that makes or unmakes a window asks app_run (round 8): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agvisset' @('main@ = form@("Main", 300, 200)', 'control_set@(main@, "Visible", true)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then form_close@(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2, main visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agvisset -- every door that makes or unmakes a window asks app_run (round 8): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agmovefree' @('main@ = form@("Main", 300, 200)', 'holder@ = form@("Holder", 300, 200)', 'pnl@ = panel@(holder@)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then', '    control_parent@(main@, pnl@)', '    x = control_free(pnl@)', '  end if', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2, main visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agmovefree -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agmoveheld' @('main@ = form@("Main", 300, 200)', 'mb@ = button@(main@)', 'button_onclick@(mb@, "on_mb")', 'holder@ = form@("Holder", 300, 200)', 'pnl@ = panel@(holder@)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", main visible " + str$(form_visible(main@))', 'end', 'function on_mb(s@)', '  control_parent@(main@, pnl@)', '  x = control_free(pnl@)', '  return 0', 'end function', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then button_click@(mb@)', '  if ticks = 5 then form_close@(main@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 5, main visible 0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agmoveheld -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agtrayembed' @('main@ = form@("main", 500, 400)', 'p@ = panel@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then', '    g@ = form@("page", 200, 100)', '    control_parent@(g@, p@)', '    control_visible@(g@, 1)', '  end if', '  if ticks = 10 then app_quit()', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 10")) {
    $okAG = $false; Write-Host ("FAIL  AG:agtrayembed -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agreshow' @('main@ = form@("Main", 300, 200)', 'pnl@ = panel@(main@)', 'inner@ = form@("Inner", 160, 90)', 'pb@ = paintbox@(inner@)', 'control_size@(pb@, 100, 50)', 'paintbox_onpaint@(pb@, "on_paint")', 'control_parent@(inner@, pnl@)', 'control_visible@(inner@, 1)', 'form_show@(main@)', 'paints = 0', 'painted = 0', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks) + ", painted " + str$(painted)', 'end', 'function on_paint(s@)', '  paints = paints + 1', '  return 0', 'end function', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then', '    x = control_free(pnl@)', '    form_show@(inner@)', '  end if', '  if ticks = 4 then form_close@(main@)', '  if ticks = 6 then', '    paints = 0', '    control_invalidate@(pb@)', '  end if', '  if ticks = 10 then', '    if paints > 0 then painted = 1', '    form_close@(inner@)', '  end if', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 10, painted 1")) {
    $okAG = $false; Write-Host ("FAIL  AG:agreshow -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agtrayheld' @('main@ = form@("main", 500, 400)', 'p@ = panel@(main@)', 'g@ = form@("page", 200, 100)', 'gb@ = button@(g@)', 'button_onclick@(gb@, "on_gb")', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_gb(s@)', '  control_parent@(g@, p@)', '  control_visible@(g@, 1)', '  return 0', 'end function', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then button_click@(gb@)', '  if ticks = 10 then app_quit()', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 10")) {
    $okAG = $false; Write-Host ("FAIL  AG:agtrayheld -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agviewleave' @('main@ = form@("Main", 300, 200)', 'pnl@ = panel@(main@)', 'pb@ = button@(pnl@)', 'button_onclick@(pb@, "on_pb")', 'inner@ = form@("Inner", 160, 90)', 'control_parent@(inner@, pnl@)', 'control_visible@(inner@, 1)', 'holder@ = form@("Holder", 300, 200)', 'hp@ = panel@(holder@)', 'form_show@(main@)', 'ticks = 0', 't@ = timer@()', 'timer_interval@(t@, 100)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'app_run()', 'println "app_run ended at tick " + str$(ticks)', 'end', 'function on_pb(s@)', '  x = control_free(pnl@)', '  form_show@(inner@)', '  control_visible@(main@, 0)', '  control_parent@(inner@, hp@)', '  return 0', 'end function', 'function on_t(s@)', '  ticks = ticks + 1', '  if ticks = 2 then button_click@(pb@)', '  if ticks = 30 then', '    println "watchdog: app_run still running at tick 30"', '    app_quit()', '  end if', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "app_run ended at tick 2")) {
    $okAG = $false; Write-Host ("FAIL  AG:agviewleave -- a move lands at once unless a walk may stand on it, and every rule reads the parent asked (round 9): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agradioshow' @('main@ = form@("main", 300, 200)', 'dlg@ = form@("options", 300, 200)', 'dp@ = panel@(dlg@)', 'd1@ = radiobutton@(dp@)', 'd2@ = radiobutton@(dp@)', 'radio_checked@(d1@, 1)', 'sess = 0', 't@ = timer@()', 'timer_interval@(t@, 200)', 'timer_ontimer@(t@, "on_t")', 'timer_enabled@(t@, 1)', 'tw@ = timer@()', 'timer_interval@(tw@, 8000)', 'timer_ontimer@(tw@, "on_wd")', 'timer_enabled@(tw@, 1)', 'form_show@(main@)', 'r = form_showmodal(dlg@)', 'radio_checked@(d2@, 1)', 'r = form_showmodal(dlg@)', 'println "after: d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@))', 'end', 'function on_t(s@)', '  if form_visible(dlg@) = 0 then return 0', '  sess = sess + 1', '  println "session " + str$(sess) + ": d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@))', '  form_modalresult@(dlg@, 1)', '  return 0', 'end function', 'function on_wd(s@)', '  println "watchdog"', '  end', '  return 0', 'end function')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "session 1: d1=1 d2=0`nsession 2: d1=0 d2=1`nafter: d1=0 d2=1")) {
    $okAG = $false; Write-Host ("FAIL  AG:agradioshow -- a radio choice made while a dialog is hidden is the choice once it is shown again (round 10): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
$ag = Invoke-AG 'agradioplain' @('dlg@ = form@("options", 300, 200)', 'dp@ = panel@(dlg@)', 'd1@ = radiobutton@(dp@)', 'd2@ = radiobutton@(dp@)', 'radio_checked@(d1@, 1)', 'form_show@(dlg@)', 'x = app_processmessages()', 'form_close@(dlg@)', 'x = app_processmessages()', 'radio_checked@(d2@, 1)', 'd3@ = radiobutton@(dp@)', 'radio_checked@(d3@, 1)', 'radio_checked@(d2@, 1)', 'form_show@(dlg@)', 'x = app_processmessages()', 'println "re-shown: d1=" + str$(radio_checked(d1@)) + " d2=" + str$(radio_checked(d2@)) + " d3=" + str$(radio_checked(d3@))', 'form_close@(dlg@)', 'x = app_processmessages()', 'end')
if (-not ($ag[0] -and $ag[1] -eq 0 -and $ag[2] -eq "re-shown: d1=0 d2=1 d3=0")) {
    $okAG = $false; Write-Host ("FAIL  AG:agradioplain -- a radio choice made while a dialog is hidden is the choice once it is shown again (round 10): ended={0} exit={1}, got '{2}', stderr '{3}'" -f $ag[0], $ag[1], $ag[2], $ag[3]) -ForegroundColor Red }
if ($okAG) { Write-Host 'PASS  AG:a modal session frees nothing its opener stands on, ends with the last window, and END reports no fault' -ForegroundColor Green }

# --- AH: ROUND 7, WHAT A WINDOWS PROCESS IS HANDED IN UTF-16 ---------------------
# Two readers took UTF-16 one piece at a time and lost what did not fit the
# piece: getkey$/inkey$ (a character outside the BMP is two key events; each
# half converted alone answered '', and the keystroke vanished) and INPUT at a
# console (one 8192-unit read taken for the whole line, so a longer line was two
# lines and a pair cut at the boundary two U+FFFD). Neither runs unless stdin IS
# a console, so tests/console_input_test.py types into a new one; its header
# carries the measurements and the expected values. Like block V it opens a
# console window, by necessity, once per case.
# ROUND 8 (2026-10-11) put the keyboard MODEL in the same script, every case a
# measured defect: INPUT after a key function answered part of a line (raw
# mode left on for the read), a modifier alone was a key, Alt+numpad entry was
# lost, a repeat count was one key, keypressed() went blind behind 32 events
# that are not keys, an emoji written in two halves was two U+FFFD, and a
# Ctrl+Z in a long line's first read left the tail for the next INPUT. The
# Linux half of the same script runs from block AH of scripts/test.sh.
# ROUND 10 (2026-10-11): the unanswered presses of a held Tab or Ctrl chord
# begin the next INPUT's line, as the same keys tapped do (they were dropped:
# only presses from ' ' up were kept), and a held Backspace's erase nothing.
$ahOut = Join-Path $tmp 'phosphor_coninput.out'
cmd /c "python `"$root\tests\console_input_test.py`" `"$exe`" > `"$ahOut`" 2>&1"
$ahCode = $LASTEXITCODE
$ahText = Get-Content -Raw $ahOut
if ($null -eq $ahText) { $ahText = '' }
$okAH = ($ahCode -eq 0)
if ($okAH) { Write-Host 'PASS  AH:typed keys follow one keyboard model, and a typed line is one line' -ForegroundColor Green }
else {
    Write-Host ("FAIL  AH:console input (exit {0})" -f $ahCode) -ForegroundColor Red
    $ahText -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}
# And cfg_path$'s APPLICATION NAME, which came from the LCL's Application.Title
# (ParamStrUTF8, which drops an unpaired surrogate): phosphor.exe copied as
# ph<D800>x.exe answered phx.exe's own directory. The name is now read from the
# wide module name, and one that cannot be spelled names no directory of its
# own: cfg_path$ answers what it answers when the platform names none, the temp
# directory (config.md). Expected: <local app data>\ph<C3 A9>x\ for a name that
# CAN be spelled -- the folder from .NET, the name's UTF-8 written out -- and
# temppath$ for the one that cannot; never <local app data>\phx\.
$ahDir = Join-Path $tmp 'ah'
New-Item -ItemType Directory -Force $ahDir | Out-Null
$ahBas = Join-Path $ahDir 'cfg.bas'
[IO.File]::WriteAllText($ahBas, ('println hex_encode$(cfg_path$())' + "`n" + 'println hex_encode$(temppath$())' + "`n"), $utf8)
function Invoke-AH([string] $name) {
    $copy = Join-Path $ahDir $name
    [IO.File]::Copy($exe, $copy, $true)
    $o = Join-Path $ahDir 'cfg.out'
    $p = Start-Process -FilePath $copy -ArgumentList "`"$ahBas`"" -PassThru -NoNewWindow `
         -RedirectStandardOutput $o -RedirectStandardError (Join-Path $ahDir 'cfg.err')
    $null = $p.Handle
    if (-not $p.WaitForExit(30000)) { $p.Kill(); $null = $p.WaitForExit(5000) }
    $code = $p.ExitCode
    [IO.File]::Delete($copy)
    return @($code, @(([IO.File]::ReadAllText($o) -replace "`r", '').Trim().ToLower() -split "`n"))
}
function Hex-AH([string] $s) { return (($utf8.GetBytes($s) | ForEach-Object { $_.ToString('x2') }) -join '') }
$ahLocal = [Environment]::GetFolderPath('LocalApplicationData').TrimEnd('\') + '\'
$okAH2 = $true
$ah = Invoke-AH ('ph' + [char]0xE9 + 'x.exe')
if (-not ($ah[0] -eq 0 -and $ah[1][0] -eq (Hex-AH ($ahLocal + 'ph' + [char]0xE9 + 'x\')))) {
    $okAH2 = $false; Write-Host ("FAIL  AH:cfg_path$ of ph<e-acute>x.exe: exit {0}, got {1}" -f $ah[0], ($ah[1] -join ' / ')) -ForegroundColor Red }
$ah = Invoke-AH ('ph' + [char]0xD800 + 'x.exe')
if (-not ($ah[0] -eq 0 -and $ah[1].Count -ge 2 -and $ah[1][0] -eq $ah[1][1] -and $ah[1][0] -ne (Hex-AH ($ahLocal + 'phx\')))) {
    $okAH2 = $false; Write-Host ("FAIL  AH:cfg_path$ of ph<D800>x.exe: exit {0}, got {1}" -f $ah[0], ($ah[1] -join ' / ')) -ForegroundColor Red }
if ($okAH2) { Write-Host 'PASS  AH:cfg_path$ names the application from its wide name, and never another application' -ForegroundColor Green }
$okAH = $okAH -and $okAH2

# --- AI: ROUND 9, THE CONTACT MANAGER THROUGH REAL SYMBOLIC LINKS ---------------
# The twin of block AI in scripts/test.sh, whose comment carries the reason. A
# BASIC program cannot make a link; this block makes two that lead to no file
# yet -- tojournal.db -> other.db-journal and tohot.db -> hot.db -- and runs
# examples/contact_manager.bas's self-test WITHOUT a sandbox, with
# PHOSPHOR_SELFTEST_LINKS naming their folder. Round 9 measured the defect it
# pins on Windows: a backup to tojournal.db said "Backed up" and was written into
# other.db-journal (SQLite's full name of a link is the link's own), where the
# next open of other.db deleted it. Expected: every check passes, and the count
# is the golden's plus the seven checks the self-test runs only when that
# variable is set. mklink makes a file link without elevation where Developer
# Mode is on, as on this machine; where it cannot, the block FAILS, saying so --
# a link check that quietly did not run is the defect class this block exists for.
# ROUND 10 added what a name-reading check cannot see, all of it in the same
# folder: longlinkname.database -> victim.db-journal (a link to no file) and
# toown.db -> own.db (the self-test leaves its own crashed file there), and an
# empty truncvictim.db-journal. The 8.3 short names Windows gives the first and
# the last -- LONGLI~1.DAT and TRUNCV~1.DB- -- are what the self-test opens and
# backs up to: round 10 measured both past the round-9 checks, one writing a
# backup into victim.db-journal and one building a database inside a journal.
# Whether a volume makes 8.3 names is a setting, so `dir /x` is asked for both;
# a folder without them FAILS here rather than letting the checks pass on names
# that alias nothing.
$aiDir = Join-Path $tmp 'ai'
New-Item -ItemType Directory -Force $aiDir | Out-Null
$aiTemp = Join-Path $aiDir 'temp'
New-Item -ItemType Directory -Force $aiTemp | Out-Null
cmd /c "mklink `"$aiDir\tojournal.db`" `"$aiDir\other.db-journal`" > nul 2>&1"
cmd /c "mklink `"$aiDir\tohot.db`" `"$aiDir\hot.db`" > nul 2>&1"
cmd /c "mklink `"$aiDir\longlinkname.database`" `"$aiDir\victim.db-journal`" > nul 2>&1"
cmd /c "mklink `"$aiDir\toown.db`" `"$aiDir\own.db`" > nul 2>&1"
[IO.File]::WriteAllText((Join-Path $aiDir 'truncvictim.db-journal'), '')
$aiLinks = @(Get-ChildItem $aiDir | Where-Object { $_.LinkType -eq 'SymbolicLink' }).Count
$aiShort = (cmd /c "dir /x `"$aiDir`"") -join "`n"
$aiAliases = ($aiShort -match 'LONGLI~1\.DAT +longlinkname\.database') -and ($aiShort -match 'TRUNCV~1\.DB- +truncvictim\.db-journal')
$aiGolden = ([IO.File]::ReadAllText((Join-Path $root 'examples\contact_manager.expected')) -replace "`r", '').Trim()
$aiWant = ''
if ($aiGolden -match '^passed: (\d+)\nfailed: 0$') { $aiWant = "passed: $([int]$Matches[1] + 7)`nfailed: 0" }
$okAI = $false
if ($aiLinks -ne 4) {
    Write-Host ("FAIL  AI:the contact manager through real links: mklink made {0} of 4 symbolic links in {1}" -f $aiLinks, $aiDir) -ForegroundColor Red
} elseif (-not $aiAliases) {
    Write-Host ("FAIL  AI:the volume of {0} did not give the 8.3 names LONGLI~1.DAT and TRUNCV~1.DB- (dir /x below)" -f $aiDir) -ForegroundColor Red
    $aiShort -split "`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
} elseif ($aiWant -eq '') {
    Write-Host ("FAIL  AI:examples\contact_manager.expected is not 'passed: N / failed: 0': '{0}'" -f $aiGolden) -ForegroundColor Red
} else {
    $aiSave = @($env:TEMP, $env:TMP, $env:PHOSPHOR_SELFTEST, $env:PHOSPHOR_SELFTEST_LINKS)
    $env:TEMP = $aiTemp; $env:TMP = $aiTemp; $env:PHOSPHOR_SELFTEST = '1'; $env:PHOSPHOR_SELFTEST_LINKS = $aiDir
    $aiIn = Join-Path $aiDir 'empty.in'
    [IO.File]::WriteAllText($aiIn, '')
    $aiOut = Join-Path $aiDir 'cm.out'
    $aiP = Start-Process -FilePath $exe -ArgumentList 'run', "`"$(Join-Path $root 'examples\contact_manager.bas')`"" -PassThru -NoNewWindow `
           -RedirectStandardOutput $aiOut -RedirectStandardError (Join-Path $aiDir 'cm.err') -RedirectStandardInput $aiIn
    $null = $aiP.Handle
    $aiEnded = $aiP.WaitForExit(300000)
    if (-not $aiEnded) { $aiP.Kill() }
    $aiP.WaitForExit()
    $env:TEMP = $aiSave[0]; $env:TMP = $aiSave[1]; $env:PHOSPHOR_SELFTEST = $aiSave[2]; $env:PHOSPHOR_SELFTEST_LINKS = $aiSave[3]
    $aiGot = ([IO.File]::ReadAllText($aiOut) -replace "`r", '').Trim()
    $okAI = $aiEnded -and ($aiP.ExitCode -eq 0) -and ($aiGot -eq $aiWant)
    if ($okAI) { Write-Host 'PASS  AI:the contact manager refuses a backup or a database through a real link or an 8.3 alias onto a journal, and judges and opens a file reached through a link by its own name' -ForegroundColor Green }
    else {
        Write-Host ("FAIL  AI:the contact manager through real links: ended={0} exit={1}, want '{2}'" -f $aiEnded, $aiP.ExitCode, ($aiWant -replace "`n", ' / ')) -ForegroundColor Red
        $aiGot -split "`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
    }
}

# --- AJ: include, THROUGH THE HOST ----------------------------------------------
# Which file a message names, a .pbc and a packed program without the sources, the
# REPL, and both debuggers. tests/suite/110_include.bas pins the language side.
$ajOut = Join-Path $tmp 'aj.out'
cmd /c "python `"$root\tests\include_host_test.py`" `"$exe`" > `"$ajOut`" 2>&1"
$okAJ = ($LASTEXITCODE -eq 0)
if ($okAJ) { Write-Host 'PASS  AJ:a program of several files runs, compiles, packs and debugs, each line named by its own file' -ForegroundColor Green }
else {
    Write-Host 'FAIL  AJ:include through the host' -ForegroundColor Red
    (Read-Text $ajOut) -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

# --- AK: phosphor profile -------------------------------------------------------
$akOut = Join-Path $tmp 'ak.out'
cmd /c "python `"$root\tests\profile_test.py`" `"$exe`" > `"$akOut`" 2>&1"
$okAK = ($LASTEXITCODE -eq 0)
if ($okAK) { Write-Host 'PASS  AK:phosphor profile counts what each line ran, and leaves the output alone' -ForegroundColor Green }
else {
    Write-Host 'FAIL  AK:phosphor profile' -ForegroundColor Red
    (Read-Text $akOut) -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

# --- AL: phosphor serve ---------------------------------------------------------
$alOut = Join-Path $tmp 'al.out'
cmd /c "python `"$root\tests\serve_test.py`" `"$exe`" > `"$alOut`" 2>&1"
$okAL = ($LASTEXITCODE -eq 0)
if ($okAL) { Write-Host 'PASS  AL:phosphor serve answers requests, refuses malformed ones, and outlives its programs and clients' -ForegroundColor Green }
else {
    Write-Host 'FAIL  AL:phosphor serve' -ForegroundColor Red
    (Read-Text $alOut) -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

# --- AM: a server that hangs up -------------------------------------------------
# Unix ends a process for it (SIGPIPE); asked here too, for the same answer.
$amOut = Join-Path $tmp 'am.out'
cmd /c "python `"$root\tests\http_hangup_test.py`" `"$exe`" > `"$amOut`" 2>&1"
$okAM = ($LASTEXITCODE -eq 0)
if ($okAM) { Write-Host 'PASS  AM:a server that hangs up mid-upload is an http_status of 0, not the end of the program' -ForegroundColor Green }
else {
    Write-Host 'FAIL  AM:a server that hangs up mid-upload' -ForegroundColor Red
    (Read-Text $amOut) -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

# --- AO: phosphor look ----------------------------------------------------------
$aoOut = Join-Path $tmp 'ao.out'
cmd /c "python `"$root\tests\look_test.py`" `"$exe`" > `"$aoOut`" 2>&1"
$okAO = ($LASTEXITCODE -eq 0)
if ($okAO) {
    Write-Host 'PASS  AO:phosphor look pictures a game and a window that nobody sees, and ends them' -ForegroundColor Green
    (Read-Text $aoOut) -split "`r?`n" | Where-Object { $_ -like 'SKIP*' } | ForEach-Object { Write-Host $_ -ForegroundColor Yellow }
} else {
    Write-Host 'FAIL  AO:phosphor look' -ForegroundColor Red
    (Read-Text $aoOut) -split "`r?`n" | ForEach-Object { if ($_) { Write-Host "        $_" -ForegroundColor DarkGray } }
}

if ($okAO -and $okAM -and $okA -and $okB -and $okC -and $okD -and $okE -and $okF -and $okG -and $okR1a -and $okR1b -and
    $okH -and $okI -and $okJ -and $okK -and $okL -and $okM -and $okN -and $okO -and
    $okP -and $okQ -and $okR -and $okS -and $okT -and $okU -and $okV -and $okW -and
    $okX -and $okY -and $okZ -and $okAA -and $okAB -and $okAC -and $okAD -and $okAE -and $okAF -and $okAG -and $okAH -and $okAI -and $okAJ -and $okAK -and $okAL) { exit 0 } else { exit 1 }
