<#
.SYNOPSIS
  Builds the runner of the game package (phosphorgametest) and runs it over
  tests/games, byte-comparing each summary to its golden.

.DESCRIPTION
  Nothing shows: SDL draws in memory, with the same pixels on every machine.
  -ProveFailure corrupts one golden and wants to see the failure.
#>
param([string] $Fpc)

. (Join-Path $PSScriptRoot 'lib/runner.ps1')
Assert-RunnerArgs 'test-games.ps1' prove $args

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Fpc) {
    $Fpc = 'C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe'
    if (-not (Test-Path $Fpc)) { $Fpc = (Get-Command fpc -ErrorAction Stop).Source }
}
$binDir   = Join-Path $root 'bin'
$unitsDir = Join-Path $binDir 'game-units\x86_64-win64'
$exe      = Join-Path $binDir 'phosphorgametest.exe'
New-Item -ItemType Directory -Force $unitsDir | Out-Null
if (Test-Path $exe) { Remove-Item $exe -Force }
$blog = & $Fpc -Mobjfpc -Scghi -O2 -vewn "-TWin64" `
    "-Fu$(Join-Path $root 'engine')" "-Fu$(Join-Path $root 'engine\libs')" `
    "-Fu$(Join-Path $root 'tests')" "-Fu$(Join-Path $root 'host\packages')" `
    "-FU$unitsDir" "-FE$binDir" "-o$exe" `
    (Join-Path $root 'host\packages\phosphorgametest.lpr') 2>&1
Assert-CleanBuild $blog 'phosphorgametest'
if (-not (Test-Path $exe)) { throw "phosphorgametest did not build (fpc exit $LASTEXITCODE)" }
Write-Host "game runner built: $exe" -ForegroundColor DarkGray
Write-Host ''

$env:SDL_VIDEO_DRIVER = 'offscreen'
$env:SDL_RENDER_DRIVER = 'software'
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "phosphor-run-$PID"
if (-not (Test-Path $tmp)) { New-Item -ItemType Directory -Path $tmp | Out-Null }
$out = Join-Path $tmp 'phosphorgametest.out'
$err = Join-Path $tmp 'phosphorgametest.err'

# Asked of the runner, as for SQLite: it is what has to load them.
cmd /c "`"$exe`" --sdl-check > NUL 2> `"$err`" < NUL"
if ($LASTEXITCODE -ne 0) {
    Write-Host 'SKIP  games  (the SDL libraries are not in bin\: scripts\get-sdl.ps1)' -ForegroundColor Yellow
    Get-Content $err | ForEach-Object { Write-Host "    $_" }
    if ($script:RunnerProve) { Write-Host 'PROVE FAILURE FAILED: nothing ran' -ForegroundColor Red; exit 1 }
    exit 0
}

Set-Location $root
$allOk = $true
$corrupt = $script:RunnerProve
$names = Get-Content 'tests\games\manifest.txt' |
    ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }
foreach ($name in $names) {
    $want = [System.IO.File]::ReadAllText((Join-Path $root "tests\games\$name.expected"))
    if ($corrupt) { $want = $want.Replace('passed: ', 'passed: 9'); $corrupt = $false }
    $p = Start-Process -FilePath $exe -ArgumentList "tests/games/$name.bas" -NoNewWindow -PassThru `
        -WorkingDirectory $root -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle          # without it ExitCode is empty
    if ($p.WaitForExit(30000)) { $p.WaitForExit(); $code = $p.ExitCode }
    else { $p.Kill(); $p.WaitForExit(); $code = 124 }
    $act = [System.IO.File]::ReadAllText($out)
    if (($act -ceq $want) -and ($code -eq 0)) {
        Write-Host ("PASS  {0}  ({1} B, exit 0)" -f $name, $act.Length) -ForegroundColor Green
    } else {
        Write-Host ("FAIL  {0}  (exit {1})" -f $name, $code) -ForegroundColor Red
        Write-Host ("  expected: {0}" -f ($want -replace "`n", '\n'))
        Write-Host ("  actual:   {0}" -f ($act -replace "`n", '\n'))
        Get-Content $err | ForEach-Object { Write-Host "    $_" }
        $allOk = $false
    }
}

Write-Host ''
if ($script:RunnerProve) {
    if (-not $allOk) { Write-Host 'PROVE FAILURE OK: the corrupted golden was caught' -ForegroundColor Green; exit 0 }
    Write-Host 'PROVE FAILURE FAILED: a corrupted golden passed' -ForegroundColor Red; exit 1
}
if ($allOk) { Write-Host 'GAMES OK' -ForegroundColor Green; exit 0 }
Write-Host 'GAMES FAILED' -ForegroundColor Red; exit 1
