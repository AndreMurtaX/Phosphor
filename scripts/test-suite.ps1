<#
.SYNOPSIS
  Builds the headless suite runner (phosphortest) and runs it over the phase-1
  oracle files, byte-comparing each summary to its golden and checking exit code.

.DESCRIPTION
  The engine's real acceptance test. For each .bas file the runner prints a
  byte-exact summary (passed:/failed:) to stdout; this script captures it with
  Start-Process file redirection (so bytes are not re-encoded) under a per-test
  bound, and compares to <file>.expected. A test that outlives the bound is
  killed and reported as a FAIL; the run goes on.

  Discipline: -ProveFailure corrupts one expected value in 00_harness and
  confirms the runner reports a failure and exits non-zero -- the check is seen
  failing before it is trusted.
#>
# [CmdletBinding()] WAS HERE AND IS DELIBERATELY GONE. It does refuse an unknown
# named parameter, but with PowerShell's own wording and EXIT 1 -- the same code a
# genuinely failed suite uses, so a caller cannot tell "you typed the flag wrong"
# from "the tests failed". Without it the stragglers land in $args and the shared
# helper answers exit 2 with the same sentence its bash twin says. Measured
# 2026-09-15; see scripts/lib/runner.sh for the defect this pair exists to stop.
param(
    [switch] $ProveFailure,
    [string] $Fpc
)

. (Join-Path $PSScriptRoot 'lib/runner.ps1')
Assert-RunnerArgs 'test-suite.ps1' prove $args


$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

# Every scratch path in this script hangs off $tmp, and $tmp is a per-PROCESS
# directory rather than the shared user TEMP. Fixed names directly under TEMP
# meant two runs at once -- two worktrees, two agents -- clobbered each other's
# output and died on a file lock, which reads exactly like a test failure. The
# bash twin has always used mktemp.
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "phosphor-run-$PID"
if (-not (Test-Path $tmp)) { New-Item -ItemType Directory -Path $tmp | Out-Null }

# NOT removed at the end, and that is a decision rather than an oversight. Emptying
# it would take a recursive removal, which this tree forbids outright -- it lost
# thirteen working copies to one. Three cleanups were written and measured here on
# 2026-09-11: one sat after `exit` and was dead code; one used Remove-Item, which
# PROMPTS on a non-empty directory and hung a run for an hour with no console to
# answer it; one used Directory.Delete, which is correct rmdir and therefore
# removed nothing, because this directory always holds the run's scratch. A few
# kilobytes under TEMP is the operating system's to reclaim. The directory earns
# its keep by isolating concurrent runs, which is what it was added for.

function Resolve-Fpc {
    if ($Fpc) { return $Fpc }
    $c = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
    if (Test-Path $c) { return $c }
    (Get-Command fpc -ErrorAction Stop).Source
}

# --- boundary check: the engine must not reach a host/GUI unit ---------------
# ONE COPY, in scripts/lib/boundary.ps1, with its bash twin beside it. There were
# four, they disagreed, and on 2026-09-15 they were scored for the first time
# against tests/boundary: the PowerShell halves 10/11, the bash halves 8/11. Both
# stripped // before the block forms, which lets a brace comment lose its
# terminator to a // on the same line and then swallow a real uses clause.
# scripts/check-boundary.py now runs both halves over those fixtures.
. (Join-Path $PSScriptRoot 'lib/boundary.ps1')
Assert-EngineBoundary (Join-Path $root 'engine')

# --- build the runner --------------------------------------------------------
$fpcExe   = Resolve-Fpc
$binDir   = Join-Path $root 'bin'
$unitsDir = Join-Path $binDir 'units\x86_64-win64'
$exe      = Join-Path $binDir 'phosphortest.exe'
$suiteDirForStale = Join-Path $root 'tests\suite'
New-Item -ItemType Directory -Force $unitsDir | Out-Null
if (Test-Path $exe) { Remove-Item $exe -Force }

$blog = & $fpcExe -Mobjfpc -Scghi -O2 -vewn "-TWin64" `
    "-Fu$(Join-Path $root 'engine')" "-Fu$(Join-Path $root 'engine\libs')" "-Fu$(Join-Path $root 'tests')" `
    "-FU$unitsDir" "-FE$binDir" "-o$exe" `
    (Join-Path $root 'host\console\phosphortest.lpr')
Assert-CleanBuild $blog 'phosphortest'
if (-not (Test-Path $exe)) { throw "phosphortest did not build (fpc exit $LASTEXITCODE)" }
Write-Host "runner built: $exe" -ForegroundColor DarkGray

# EVERY PROGRAM THIS SCRIPT HANDS TO phosphortest RUNS UNDER A BOUND. There was
# none until 2026-10-07, when a compiler mutation (FLocalIdx.Clear() removed from
# ParseFunction) made phosphortest spin on 60_stack_operands for eight minutes and
# more, and the suite said nothing at all -- a hang reads as "still running", never
# as FAIL, the same tell as the REPL and app_run traps in CLAUDE.md. The bound is
# MEASURED, not chosen: the slowest suite file that day was 60_stack_operands, at
# 0.35 s on Windows (ten runs) and 0.36 s on the Linux VM, and 30 s is about
# eighty-five times that -- room for a machine loaded by other sessions' suites,
# and a hang now costs half a minute instead of the run. Re-measure before you
# lower it. test-suite.sh holds the same number and check-crossrefs.py demands
# that the two agree.
$TestTimeoutS = 30

# Runs phosphortest on one program, stdout and stderr to the two files, and
# answers its exit code -- or $null when it outlived the bound and was killed.
# Start-Process hands the files to CreateProcess as raw handles, so the bytes
# are not re-encoded (the job `cmd /c` redirection did before 2026-10-07). Only the process
# started HERE is killed, by its own object: other sessions run phosphortest
# too, and a kill by name would end their runs. The twin of run_bounded in
# test-suite.sh.
function Invoke-Bounded([string] $basPath, [string] $out, [string] $err, [int] $seconds) {
    $p = Start-Process -FilePath $exe -ArgumentList "`"$basPath`"" -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    # Taking the handle now is what makes ExitCode readable after the wait --
    # without it Windows PowerShell 5.1 answers $null for a process that exited.
    $null = $p.Handle
    if ($p.WaitForExit($seconds * 1000)) { $p.WaitForExit(); return $p.ExitCode }
    $p.Kill()
    $p.WaitForExit()   # the output files stay locked until it is really gone
    return $null
}

function Write-TimedOut([string] $label, [int] $seconds) {
    Write-Host ("FAIL  {0}  timed out after {1} s -- killed, the run goes on" -f $label, $seconds) -ForegroundColor Red
}

# THE RUNNER MUST REFUSE TO ANSWER WHEN IT IS OLDER THAN THE ENGINE, and this is
# where that gets proved, because this is the one moment we know the binary IS
# fresh. build.ps1 does not build this file; running it after an engine edit ran
# old code and answered confidently with it, four times in one session and once
# more on 2026-09-10. RefuseIfStale in phosphortest.lpr turns that into exit 3.
#
# The BINARY's timestamp is moved back, never a source file's: bin/ is a build
# artifact and the next compile overwrites it, so an interruption here cannot
# leave anything tracked changed. Restored immediately either way.
# It is moved to just BEFORE the newest source that guard actually reads,
# computed here rather than by a fixed offset. The four sets below mirror
# RefuseIfStale's four NewestIn calls exactly, and non-recursively, because it
# scans each directory and not its children.
#
# A fixed -2h fired only when the runner happened to be built within two hours of
# an engine edit -- which is to say only when nobody needs the guard. On 2026-09-11
# the Linux tree's newest .pas was SIXTEEN hours old (a git pull that changes no
# .pas leaves every source stamped at the previous checkout), the back-dated binary
# stayed newer than all of them, and the check declared the guard broken; it had
# never once run there. Windows passed the same morning by a one-minute margin,
# which is luck, not a test.
$srcNewest = Get-ChildItem -Path (Join-Path $root 'engine\*.pas'),
                                 (Join-Path $root 'engine\libs\*.pas'),
                                 (Join-Path $root 'tests\*.pas'),
                                 (Join-Path $root 'host\console\*.lpr') |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $srcNewest) {
    throw "cannot read the source timestamps the staleness guard compares against; the proof cannot run, and a check that silently does not run is worse than none"
}
$stampWas = (Get-Item $exe).LastWriteTime
try {
    (Get-Item $exe).LastWriteTime = $srcNewest.LastWriteTime.AddSeconds(-60)
    # Both streams go to FILES, through Invoke-Bounded like every other run, never
    # through PowerShell's own pipes: PowerShell 5.1 wraps a native command's stderr
    # in ErrorRecords and reads $? as false even on exit 0, so `2>&1` here turned a
    # working guard into a NativeCommandError that killed the run.
    $staleRc = Invoke-Bounded (Join-Path $suiteDirForStale '00_harness.bas') (Join-Path $tmp 'ph_stale.out') (Join-Path $tmp 'ph_stale.err') $TestTimeoutS
} finally {
    (Get-Item $exe).LastWriteTime = $stampWas
}
if ($staleRc -ne 3) {
    throw "phosphortest ran with a back-dated binary (exit $staleRc, expected 3) -- the staleness guard is not working, so a stale runner would answer silently again"
}
# And the other direction, because a guard that refused EVERYTHING would also have
# passed the check above. With its own timestamp restored the runner must answer.
$freshRc = Invoke-Bounded (Join-Path $suiteDirForStale '00_harness.bas') (Join-Path $tmp 'ph_fresh.out') (Join-Path $tmp 'ph_fresh.err') $TestTimeoutS
if ($freshRc -eq 3) {
    throw "phosphortest refused its own freshly built binary (exit 3) -- the guard refuses everything, which would pass the stale check above while testing nothing"
}
Write-Host "runner refuses when stale (exit 3), answers when fresh (exit $freshRc)" -ForegroundColor DarkGray
Write-Host ''

# --- run the manifest --------------------------------------------------------
$suite = Join-Path $root 'tests\suite'
$negDir = Join-Path $root 'tests\negative'
# Single-source manifest, shared with test-suite.sh so Windows/Linux never drift.
$manifest = Get-Content (Join-Path $suite 'manifest.txt') |
    ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }

# `Get-Content -Raw` answers $null for an EMPTY file, and $null.Trim() throws a
# null-reference that $ErrorActionPreference = 'Stop' turns into a dead run. Both
# callers below read the stderr of something that has ALREADY failed, so the crash
# lands exactly where the harness was about to say what broke: a reviewer met it as
# `FAIL  probe: probe_value ()` with an empty summary and spent the time deciding
# whether the probe or the runner was at fault. Read a maybe-empty file through here.
function Read-Text([string] $path) {
    if (-not (Test-Path $path)) { return '' }
    $raw = Get-Content -Raw $path
    if ($null -eq $raw) { return '' }
    return $raw.Trim()
}

# The stderr of a FAILED probe, indented, at most 40 lines -- probe_sweep can name a
# hundred programs, and one screen of them is the diagnosis. The twin of
# show_probe_err in test-suite.sh; keep the cap and the wording equal.
function Get-ProbeErr([string] $path) {
    $text = Read-Text $path
    if (-not $text) { return @('         (the probe wrote nothing to stderr)') }
    $lines = @($text -split "`r?`n")
    $shown = @($lines | Select-Object -First 40 | ForEach-Object { "         $_" })
    if ($lines.Count -gt 40) { $shown += ("         ... {0} more stderr lines" -f ($lines.Count - 40)) }
    return $shown
}
function Show-ProbeErr([string] $path) {
    foreach ($l in (Get-ProbeErr $path)) { Write-Host $l -ForegroundColor DarkGray }
}

function Run-One([string] $basPath, [byte[]] $expected, [int] $wantExit, [string] $label) {
    $out = Join-Path $tmp 'phosphortest.out'
    $err = Join-Path $tmp 'phosphortest.err'
    $code = Invoke-Bounded $basPath $out $err $TestTimeoutS
    if ($null -eq $code) { Write-TimedOut $label $TestTimeoutS; return $false }
    $act = [System.IO.File]::ReadAllBytes($out)
    $same = ($act.Length -eq $expected.Length)
    if ($same) { for ($i=0; $i -lt $act.Length; $i++) { if ($act[$i] -ne $expected[$i]) { $same=$false; break } } }
    $okExit = ($code -eq $wantExit)
    if ($same -and $okExit) {
        Write-Host ("PASS  {0}  ({1} B, exit {2})" -f $label, $act.Length, $code) -ForegroundColor Green
        return $true
    }
    Write-Host ("FAIL  {0}" -f $label) -ForegroundColor Red
    if (-not $same) {
        Write-Host ("  expected: {0}" -f ([Text.Encoding]::ASCII.GetString($expected) -replace "`n","\n"))
        Write-Host ("  actual:   {0}" -f ([Text.Encoding]::ASCII.GetString($act) -replace "`n","\n"))
    }
    if (-not $okExit) { Write-Host ("  exit {0}, wanted {1}" -f $code, $wantExit) }
    return $false
}

# A NEGATIVE IS REJECTED FOR ITS OWN REASON, OR IT IS NOT A TEST (ledger d53).
# This used to accept any non-zero exit. phosphortest exits 1 on a failed assert
# and 2 on a compile or runtime error, so a negative that merely contained a
# failing assert read as a correct rejection -- and so did one rejected by some
# OTHER rule than the one it was written for, which is what 10_ turned out to be.
# Exit 2 and the diagnostic carrying the reason tests/negative/manifest.txt
# records for the file -- a reason derived from the file's own rem header.
$negManifest = Join-Path $negDir 'manifest.txt'
function Read-NegReasons([string] $path) {
    $map = @{}
    if (-not (Test-Path $path)) { return $map }
    foreach ($line in Get-Content $path) {
        $t = $line.Split('#')[0].Trim()
        if (-not $t) { continue }
        $k = $t.IndexOf('|')
        if ($k -lt 1) { continue }
        $map[$t.Substring(0, $k).Trim()] = $t.Substring($k + 1).Trim()
    }
    return $map
}
function Judge-Negative([string] $basPath, [string] $reason, [string] $label) {
    $out = Join-Path $tmp 'phosphortest.out'
    $err = Join-Path $tmp 'phosphortest.err'
    $code = Invoke-Bounded $basPath $out $err $TestTimeoutS
    if ($null -eq $code) { Write-TimedOut ("reject: {0}" -f $label) $TestTimeoutS; return $false }
    $why = Read-Text $err
    if (($code -eq 2) -and $reason -and $why.Contains($reason)) {
        Write-Host ("PASS  reject: {0}  (exit 2)" -f $label) -ForegroundColor Green
        Write-Host ("         {0}" -f $why) -ForegroundColor DarkGray
        return $true
    }
    if ($code -eq 0) {
        Write-Host ("FAIL  reject: {0}  ran instead of being rejected" -f $label) -ForegroundColor Red
    } elseif ($code -ne 2) {
        Write-Host ("FAIL  reject: {0}  exit {1}, wanted 2 -- that is not a rejection (1 is a failed assert)" -f $label, $code) -ForegroundColor Red
    } elseif (-not $reason) {
        Write-Host ("FAIL  reject: {0}  has no reason in tests\negative\manifest.txt, so nothing says WHICH rule rejected it" -f $label) -ForegroundColor Red
    } else {
        Write-Host ("FAIL  reject: {0}  rejected, but not for its reason" -f $label) -ForegroundColor Red
        Write-Host ("  wanted: {0}" -f $reason)
        Write-Host ("  said:   {0}" -f $why)
    }
    return $false
}

$allOk = $true

if ($ProveFailure) {
    # Corrupt one expected value so an assertion fails; the summary must change
    # (failed:1) and the exit code become 1.
    $bad = Join-Path $tmp 'harness_broken.bas'
    (Get-Content -Raw (Join-Path $suite '00_harness.bas')) -replace 'assert_eq\(2 \+ 3, 5\)', 'assert_eq(2 + 3, 6)' |
        Set-Content -LiteralPath $bad -NoNewline -Encoding utf8
    $goodGolden = [System.IO.File]::ReadAllBytes((Join-Path $suite '00_harness.expected'))
    Write-Host 'ProveFailure: one expected value corrupted' -ForegroundColor Yellow
    # Against the GOOD golden this must FAIL (bytes differ) and exit 1, so a PASS
    # here would itself be the bug. We assert the run FAILs the comparison.
    $detected = -not (Run-One $bad $goodGolden 0 '00_harness (corrupted, expect mismatch)')
    if ($detected) { Write-Host 'ProveFailure: mismatch correctly detected' -ForegroundColor Green }
    else { Write-Host 'ProveFailure: NOT detected -- the check is broken' -ForegroundColor Red; $allOk = $false }

    # AND THE NEGATIVE JUDGE, both of its halves (d53). First a real negative
    # judged against a reason its diagnostic does not carry: the REASON half.
    # Then a program that is not rejected at all but fails an assert -- exit 1 --
    # judged with a reason its output DOES carry, so only the EXIT half can catch
    # it. Each must be judged a failure.
    Write-Host 'ProveFailure: one negative reason corrupted' -ForegroundColor Yellow
    $wrong = Judge-Negative (Join-Path $negDir '02_fabricated_array_handle.bas') 'a reason this diagnostic does not carry' '02_fabricated_array_handle (corrupted reason)'
    if (-not $wrong) { Write-Host 'ProveFailure: wrong reason correctly detected' -ForegroundColor Green }
    else { Write-Host 'ProveFailure: wrong reason NOT detected -- the negative judge is broken' -ForegroundColor Red; $allOk = $false }
    $asserts = Join-Path $tmp 'negative_by_assert.bas'
    Set-Content -LiteralPath $asserts -NoNewline -Encoding ascii -Value "test_case(`"prove`")`nassert_eq(1, 2, `"only an assert fails here`")`n"
    $byAssert = Judge-Negative $asserts 'expected 2, got 1' 'a failing assert (exit 1)'
    if (-not $byAssert) { Write-Host 'ProveFailure: a failed assert correctly not taken for a rejection' -ForegroundColor Green }
    else { Write-Host 'ProveFailure: a failed assert WAS taken for a rejection -- the negative judge is broken' -ForegroundColor Red; $allOk = $false }
    Remove-Item -LiteralPath $asserts

    # AND THE BOUND. A program that never ends, under a two-second bound instead of
    # the real one so the proof is cheap: it must come back as timed out, and the
    # process must be gone -- a kill that missed would leave it spinning.
    Write-Host 'ProveFailure: one program never ends' -ForegroundColor Yellow
    $hang = Join-Path $tmp 'never_ends.bas'
    Set-Content -LiteralPath $hang -NoNewline -Encoding ascii -Value "test_case(`"hang`")`nwhile 1 = 1`nwend`n"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $hcode = Invoke-Bounded $hang (Join-Path $tmp 'phosphortest.out') (Join-Path $tmp 'phosphortest.err') 2
    $clock.Stop()
    if ($null -eq $hcode) {
        Write-TimedOut 'never_ends (a bound of 2 s, for this proof only)' 2
        Write-Host ("ProveFailure: a hang correctly ended as a FAIL after {0:N1} s" -f $clock.Elapsed.TotalSeconds) -ForegroundColor Green
    } else {
        Write-Host ("ProveFailure: a hang was NOT bounded (exit {0}) -- the timeout is broken" -f $hcode) -ForegroundColor Red; $allOk = $false
    }
    Remove-Item -LiteralPath $hang
}
else {
    # THE MANIFEST MUST COVER THE DIRECTORY, BOTH WAYS. Nothing used to check this. A
    # .bas dropped into tests\suite and never listed simply did not run -- on either
    # OS -- while scripts\coverage.py still counted it as "exercised by a test",
    # because that gate globs tests\**\*.bas rather than reading the manifest. The
    # two checks then agreed on a green nobody had earned.
    $onDisk = @(Get-ChildItem $suite -Filter *.bas | ForEach-Object { $_.BaseName })
    if ($onDisk.Count -eq 0) {
        Write-Host 'FAIL  manifest: tests\suite holds no .bas files at all' -ForegroundColor Red
        $allOk = $false
    }
    foreach ($b in $onDisk) {
        if ($manifest -notcontains $b) {
            Write-Host ("FAIL  manifest: {0}.bas is in tests\suite but not in manifest.txt -- it never runs" -f $b) -ForegroundColor Red
            $allOk = $false
        }
    }
    foreach ($name in $manifest) {
        if (-not (Test-Path (Join-Path $suite "$name.bas"))) {
            Write-Host ("FAIL  manifest: {0} is listed but {0}.bas is missing" -f $name) -ForegroundColor Red
            $allOk = $false
        }
        if (-not (Test-Path (Join-Path $suite "$name.expected"))) {
            Write-Host ("FAIL  manifest: {0} is listed but {0}.expected is missing" -f $name) -ForegroundColor Red
            $allOk = $false
        }
    }

    foreach ($name in $manifest) {
        $bas = Join-Path $suite "$name.bas"
        $expPath = Join-Path $suite "$name.expected"
        # A manifest entry with no file was already reported above. Skipping it here
        # is what lets the run reach its SUMMARY: ReadAllBytes on a missing golden
        # throws under ErrorActionPreference=Stop, and the script died mid-run --
        # printing the diagnosis and then never printing SUITE FAILED.
        if (-not (Test-Path $bas) -or -not (Test-Path $expPath)) { continue }
        $exp = [System.IO.File]::ReadAllBytes($expPath)
        if (-not (Run-One $bas $exp 0 $name)) { $allOk = $false }
    }

    # Negatives: each MUST be rejected (non-zero exit). A negative that RUNS is
    # a failure of the language, so this is a real gate, not decoration.
    # A missing directory used to be skipped in silence and an empty one produced an
    # empty loop -- either way the suite stayed green while proving nothing about
    # rejection. (On Linux the same emptiness printed "PASS  reject: *.bas", the
    # unexpanded glob reading as a correct rejection.) Both are failures now.
    $negFiles = @()
    if (Test-Path $negDir) { $negFiles = @(Get-ChildItem $negDir -Filter *.bas | Sort-Object Name) }
    if ($negFiles.Count -eq 0) {
        Write-Host ''
        Write-Host 'FAIL  negatives: no .bas files found in tests\negative -- the suite proves nothing about rejection' -ForegroundColor Red
        $allOk = $false
    }
    if ($negFiles.Count -gt 0) {
        Write-Host ''
        if (-not (Test-Path $negManifest)) {
            Write-Host 'FAIL  negatives: tests\negative\manifest.txt is missing -- no negative has a reason to be judged against' -ForegroundColor Red
            $allOk = $false
        }
        $reasons = Read-NegReasons $negManifest
        foreach ($neg in $negFiles) {
            if (-not (Judge-Negative $neg.FullName $reasons[$neg.BaseName] $neg.Name)) { $allOk = $false }
        }
    }

    # Pascal probes + the embed host: host-facing programs a .bas file cannot
    # express (the value kernel, the execution limits, the embedding API). Each
    # prints ok:/fail: and exits non-zero on a failure.
    Write-Host ''
    $hostProbes = @(
        @{ name='probe_value';    src='tests\probe_value.lpr' },
        @{ name='probe_handles'; src='tests\probe_handles.lpr' },
        @{ name='probe_limits';   src='tests\probe_limits.lpr' },
        @{ name='probe_bytecode'; src='tests\probe_bytecode.lpr' },
        @{ name='probe_sandbox';  src='tests\probe_sandbox.lpr' },
        @{ name='probe_registry'; src='tests\probe_registry.lpr' },
        @{ name='probe_debug';    src='tests\probe_debug.lpr' },
        # The debug seam, the hook and the step state machine. A scripted host
        # drives a whole debugging session from Pascal, which no .bas file can
        # express: the seam is a CALLBACK the engine waits on, so the test has to
        # be the thing on the other end of it.
        @{ name='probe_step';     src='tests\probe_step.lpr' },
        # The OTHER half of the stepper's proof: probe_step pins named cases from
        # fixtures whose traces are derived by hand, and this one generates
        # program shapes it has never seen and judges every step against a rule
        # stated in its own header. It exists because four sweeps shipped with
        # the seam and every one of them measured an UNATTACHED engine -- a sweep
        # that measures the OFF state of a feature has not measured the feature,
        # and the one defect that mattered lived on the axis none of them crossed.
        # The same sentence one level down: its first round only ever called
        # eng.Run, so every generated program with functions is now ALSO debugged
        # through a host Prepare + CallFunction, which is the door a GUI uses and
        # where two more defects were living.
        # It is also where THE DIFFERENTIAL lives, and that is the half that
        # re-runs for ever. docs/proof-axes.md section 5: for one source,
        # detached, attached-and-continuing and attached-and-stepping must be
        # byte-identical on exit code, stdout, error line and error message. All
        # three legs run on every generated program at both doors. The detached
        # one -- no seam installed, nothing armed -- was missing for three rounds,
        # and it is the only leg that can see a defect caused by the PRESENCE of a
        # debugger rather than by its answers.
        @{ name='probe_sweep';    src='tests\probe_sweep.lpr' },
        # The WORDING of the abandoned-activation diagnostics. tests\negative
        # compares exit codes only and tests\classic discards stderr, so without
        # this nothing in the tree would notice either message being garbled.
        @{ name='probe_onerror';  src='tests\probe_onerror.lpr' },
        # A console INPUT$ costs what it reads. It drives OnInput itself, because
        # no runner hands a test program console input; the channel twin is
        # tests\suite\81_chan_read_linear.bas. Judged against a linear control.
        @{ name='probe_readcost'; src='tests\probe_readcost.lpr' },
        # MaxMemoryBytes charges a session for what its SCRIPT adds, across all
        # its calls, and not for what the HOST allocates between them -- both
        # halves, through CallFunction and through ReplRun. A host question, so a
        # host answers it.
        @{ name='probe_hostmem';  src='tests\probe_hostmem.lpr' },
        # An engine that is freed gives back every handle its scripts made --
        # after a one-shot Run too, which it did not until 2026-10-09 -- and
        # never one another engine's live session still holds.
        @{ name='probe_engfree';  src='tests\probe_engfree.lpr' },
        # The COST of the seam, committed rather than quoted. Three review rounds
        # disagreed about one cell of docs/embedding.md's table and none could
        # settle it, because each ran a bench that lived in a scratch directory
        # and went away with it. Here it judges only the DIFFERENTIAL -- attached
        # and stepping change nothing a program prints or answers -- and prints
        # its timings without a threshold, because a fixed millisecond bar on an
        # unknown machine is red at random. `--full` is the real measurement.
        @{ name='bench_debug';    src='tests\bench_debug.lpr' },
        @{ name='probe_budget';   src='scripts\probe_budget.lpr' },
        @{ name='probe_crt';      src='tests\probe_crt.lpr' },
        # sin and cos, bit for bit against a copy of the round-11 definition:
        # the fast path (2026-10-12) claims the same bits for every Double, and
        # rests that claim on an error bound this measures. `--full` sweeps 16
        # million arguments; `--bench` prints the timings.
        @{ name='probe_trig';     src='tests\probe_trig.lpr' },
        # The in-place arms of the VM (2026-12-28) answer what the ordinary ones
        # answer: a grid of operands, generated programs, the whole suite and
        # every step budget, each run both ways. Checks the benchmarks' answers.
        @{ name='probe_fast';     src='tests\probe_fast.lpr' },
        @{ name='phosphorembed';  src='host\embed\phosphorembed.lpr' },
        # The Lazarus demo's scripting, which has no LCL in it precisely so that
        # something other than a person can run it. See lazarus/demo/demo_smoke.lpr.
        @{ name='probe_demo';     src='lazarus\demo\demo_smoke.lpr' }
    )
    foreach ($hp in $hostProbes) {
        $psrc = Join-Path $root $hp.src
        # A probe whose SOURCE has gone missing used to be skipped in silence, so
        # deleting tests\probe_bytecode.lpr or host\embed\phosphorembed.lpr still
        # printed SUITE OK. Not running is not passing.
        if (-not (Test-Path $psrc)) {
            Write-Host ("FAIL  probe: {0}  source {1} is missing" -f $hp.name, $hp.src) -ForegroundColor Red
            $allOk = $false
            continue
        }
        $pexe = Join-Path $binDir ($hp.name + '.exe')
        if (Test-Path $pexe) { Remove-Item $pexe -Force }
        $plog = & $fpcExe -Mobjfpc -Scghi -O2 -vewn "-TWin64" `
            "-Fu$(Join-Path $root 'engine')" "-Fu$(Join-Path $root 'engine\libs')" `
            "-Fu$(Join-Path $root 'host\packages')" `
            "-Fu$(Join-Path $root 'lazarus\demo')" `
            "-FU$unitsDir" "-FE$binDir" "-o$pexe" $psrc
        Assert-CleanBuild $plog ("probe " + $hp.name)
        if (-not (Test-Path $pexe)) { Write-Host ("FAIL  probe: {0}  did not build" -f $hp.name) -ForegroundColor Red; $allOk = $false; continue }
        $pout = Join-Path $tmp 'probe.out'
        $perr = Join-Path $tmp 'probe.err'
        cmd /c "`"$pexe`" > `"$pout`" 2> `"$perr`""
        $pcode = $LASTEXITCODE
        $psum = (((Get-Content -Raw $pout) -split "`r?`n" | Where-Object { $_ -match '^(ok|fail|skip):' }) -join ' ').Trim()
        if ($pcode -eq 0) { Write-Host ("PASS  probe: {0}  ({1})" -f $hp.name, $psum) -ForegroundColor Green }
        else {
            Write-Host ("FAIL  probe: {0}  ({1})" -f $hp.name, $psum) -ForegroundColor Red
            # Every probe writes its `FAIL: <check>` lines to STDERR. This printed
            # them as ONE string with only its first line indented; the bash twin
            # printed nothing at all, so a one-off probe_step failure on the VM on
            # 2026-10-06 could not be read from the run that had it.
            Show-ProbeErr $perr
            $allOk = $false
        }
    }

    # AND THE DETAIL IS SEEN BEING PRINTED. A path that runs only when a probe
    # fails is a path no green run exercises, so it is exercised here on purpose:
    # probe_value --fail corrupts one expectation (never the engine), and the lines
    # this runner would print for it must name the failed check. The twin of the
    # same block in test-suite.sh.
    $pv = Join-Path $binDir 'probe_value.exe'
    if (Test-Path $pv) {
        $pout = Join-Path $tmp 'probe.out'
        $perr = Join-Path $tmp 'probe.err'
        cmd /c "`"$pv`" --fail > `"$pout`" 2> `"$perr`""
        $pcode = $LASTEXITCODE
        $shown = @(Get-ProbeErr $perr)
        if (($pcode -ne 0) -and (@($shown | Where-Object { $_ -match '^\s+FAIL: ' }).Count -gt 0)) {
            Write-Host ("PASS  probe detail: probe_value --fail exits {0} and the runner prints:" -f $pcode) -ForegroundColor Green
            foreach ($l in $shown) { Write-Host $l -ForegroundColor DarkGray }
        } else {
            Write-Host ("FAIL  probe detail: probe_value --fail exited {0} and the runner would print no FAIL: line" -f $pcode) -ForegroundColor Red
            foreach ($l in $shown) { Write-Host $l -ForegroundColor DarkGray }
            $allOk = $false
        }
    } else {
        Write-Host 'FAIL  probe detail: bin\probe_value.exe was not built, so the failure path went unseen' -ForegroundColor Red
        $allOk = $false
    }

    # AND NO ASSERTION RUNS UNDER A LIVE ERROR TRAP (2026-10-08). A file that
    # armed `on error goto` for its whole length SKIPPED every assertion whose own
    # argument raised -- `resume next` stepped over it, neither pass nor fail --
    # so tests/PhosphorTestLib.pas now fails an assertion that runs while the VM
    # would catch a fault. Nothing in a green corpus reaches that refusal, so it
    # is reached here, BOTH ways: one assertion under a live trap must fail and
    # say why, and the same file disarmed -- plus one assertion inside the handler,
    # where no trap is live -- must pass both. A guard that refused everything
    # would pass the first half alone. The twin of the same block in
    # test-suite.sh.
    $tgArmed = Join-Path $tmp 'trapguard_armed.bas'
    $tgClear = Join-Path $tmp 'trapguard_clear.bas'
    Set-Content -LiteralPath $tgArmed -NoNewline -Encoding ascii -Value "test_case(`"guard`")`non error goto h`nassert_eq(1, 1, `"under a live trap`")`non error goto 0`nend`nh:`nresume next`n"
    Set-Content -LiteralPath $tgClear -NoNewline -Encoding ascii -Value "test_case(`"guard`")`non error goto h`nx = 1 / 0`non error goto 0`nassert_eq(x, 0, `"disarmed first`")`nend`nh:`nassert_eq(err(), 2, `"inside the handler`")`nresume next`n"
    $tgOut = Join-Path $tmp 'phosphortest.out'
    $tgErr = Join-Path $tmp 'phosphortest.err'
    $aCode = Invoke-Bounded $tgArmed $tgOut $tgErr $TestTimeoutS
    $aText = (Read-Text $tgOut) -replace "`r", ''
    $aWhy  = Read-Text $tgErr
    $cCode = Invoke-Bounded $tgClear $tgOut $tgErr $TestTimeoutS
    $cText = (Read-Text $tgOut) -replace "`r", ''
    if (($aCode -eq 1) -and ($aText -eq "passed: 0`nfailed: 1") -and ($aWhy -match 'while an ON ERROR trap was armed') -and
        ($cCode -eq 0) -and ($cText -eq "passed: 2`nfailed: 0")) {
        Write-Host 'PASS  trap guard: an assertion under a live trap fails, one outside it or in the handler passes' -ForegroundColor Green
    } else {
        Write-Host ("FAIL  trap guard: armed exit {0} [{1}], clear exit {2} [{3}] -- wanted 1 [passed: 0 failed: 1] naming the trap, and 0 [passed: 2 failed: 0]" -f $aCode, ($aText -replace "`n",' '), $cCode, ($cText -replace "`n",' ')) -ForegroundColor Red
        $allOk = $false
    }
    Remove-Item -LiteralPath $tgArmed, $tgClear
}

# --- source-level gates -------------------------------------------------------
# The invariants no compiler can check and no golden happens to cover:
#   check-codepage.py  no Char is concatenated into a code-page string (bytes >= 128
#                      are silently destroyed; the class has been swept three times)
#   coverage.py        every registered built-in is exercised by a test AND listed in
#                      the function reference
#   check-sandbox.py   every routine a script can reach that touches the filesystem
#                      asks the sandbox gate first (or is exempt, by name, with a
#                      reason) -- the rule that would otherwise rot one new function
#                      at a time
#   check-seams.py     every host either fills each engine seam (OnOutput, OnInput,
#                      OnBreakpoint, HostServices) or records why it is right to
#                      leave it nil -- a nil seam answers silently, which is how
#                      the GUI host of the day shipped answering every INPUT with an
#                      empty line; it has since been merged into phosphor
#   check-budget.py    every library loop or allocation over a quantity the VM cannot
#                      see -- a count from a script, a directory, a decompressed
#                      stream, a wait, a regex -- consults engine/PhosphorBudget.pas
#                      (or is exempt, by name, with a reason). The three execution
#                      ceilings are tested BETWEEN instructions and a library call is
#                      one instruction, so without this rule a single regex_find$,
#                      string$ or pause ran for ever with every ceiling set
#   check-suffix.py    a registered name's type SUFFIX is the kind its body returns.
#                      The suffix is the whole return-type system for built-ins and
#                      nothing enforced it: fifteen registrations lied, across three
#                      unrelated libraries, and each one aborted a caller at run time
#                      with "cannot store X into Y variable"
#   check-examples.py  every ```basic block in the docs COMPILES. coverage.py already
#                      refuses a block that calls a function which does not exist; it
#                      cannot refuse one whose functions are all real and whose syntax
#                      is wrong, and on 2026-09-06 four such blocks were in the tree,
#                      including the worked example a reader is most likely to copy
# They are run HERE, in the acceptance gate, rather than in the build: building
# should not need Python, but passing the suite should mean the invariants hold.
# A missing interpreter is a FAILURE, not a skip -- a gate that quietly does not run
# is worse than no gate, because it reads as a pass.
Write-Host ''
$py = (Get-Command python -ErrorAction SilentlyContinue)
if (-not $py) { $py = (Get-Command python3 -ErrorAction SilentlyContinue) }
if (-not $py) {
    Write-Host 'FAIL  gates: no python interpreter found (needed by the source checks)' -ForegroundColor Red
    $allOk = $false
} else {
    # Python writes to this pipe in the console's old code page and DIES at a letter it
    # does not have, the message lost with it: such a letter is written as \uNNNN instead.
    $env:PYTHONIOENCODING = ':backslashreplace'
    foreach ($gate in @('check-codepage.py', 'coverage.py', 'check-sandbox.py', 'check-seams.py', 'check-examples.py', 'check-suffix.py', 'check-budget.py', 'check-manifests.py', 'check-crossrefs.py', 'check-boundary.py')) {
        $gp = Join-Path $here $gate
        # The comment above says a gate that quietly does not run is worse than no
        # gate, and then this line skipped a gate whose FILE was missing -- exactly
        # the case that sentence was written about.
        if (-not (Test-Path $gp)) {
            Write-Host ("FAIL  gate: {0} is missing from scripts/" -f $gate) -ForegroundColor Red
            $allOk = $false
            continue
        }
        $gout = & $py.Source $gp 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host ("PASS  gate: {0}" -f $gate) -ForegroundColor Green
        } else {
            Write-Host ("FAIL  gate: {0}" -f $gate) -ForegroundColor Red
            $gout | ForEach-Object { Write-Host ("         {0}" -f $_) -ForegroundColor DarkGray }
            $allOk = $false
        }
    }

    # THE GENERATED NUMBER TEXT SWEEP (tests/number_text_sweep.py, 2026-10-09):
    # about 300000 strings -- random digits and exponents, exact midpoints between
    # adjacent Doubles written out past 255 bytes, the subnormal and DBL_MAX
    # boundaries, text that is not a number -- read through every door the engine
    # reads number text by (val/isnumeric, input #, literals), each answer judged
    # against Python's float(), which is correctly rounded; and str$ of 100000+
    # Doubles read back by float() and by val(). tests/suite/84_number_text.bas
    # is the readable half; this is the grid. It runs bin\phosphor.exe, which
    # this script does not build: check-examples.py above already fails the run
    # when that binary is older than the engine, so a stale sweep cannot pass.
    # Under -ProveFailure it corrupts one expectation per door and must see each.
    $sweepArgs = @((Join-Path $root 'tests\number_text_sweep.py'), (Join-Path $binDir 'phosphor.exe'))
    if ($ProveFailure) { $sweepArgs += '--prove-failure' }
    $sout = & $py.Source -I @sweepArgs 2>&1
    $scode = $LASTEXITCODE
    foreach ($l in $sout) { Write-Host $l }
    if ($scode -ne 0) {
        Write-Host ("  (number_text_sweep.py exit {0})" -f $scode) -ForegroundColor Red
        $allOk = $false
    }
}

Write-Host ''
if ($allOk) { Write-Host 'SUITE OK' -ForegroundColor Green; exit 0 }
else { Write-Host 'SUITE FAILED' -ForegroundColor Red; exit 1 }
