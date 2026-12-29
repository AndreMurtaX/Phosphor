<#
.SYNOPSIS
  Builds the runner of the game package (phosphorgametest) and runs it over
  tests/games, byte-comparing each summary to its golden.

.DESCRIPTION
  Nothing shows: SDL draws in memory, with the same pixels on every machine.
  -ProveFailure corrupts one golden and wants to see the failure.
#>
param([string] $Fpc, [switch] $ProveFailure)

. (Join-Path $PSScriptRoot 'lib/runner.ps1')
Assert-RunnerArgs 'test-games.ps1' prove $args
$prove = $ProveFailure -or $script:RunnerProve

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

$env:SDL_AUDIO_DRIVER = 'dummy'
$env:SDL_VIDEO_DRIVER = 'dummy'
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
    if ($prove) { Write-Host 'PROVE FAILURE FAILED: nothing ran' -ForegroundColor Red; exit 1 }
    exit 0
}

Set-Location $root
$allOk = $true
$corrupt = $prove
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

# --- a packed game takes its pictures and SDL with it -------------------------------
# Built here, or the case would judge an old phosphor.
if (-not $prove) {
    $b = powershell -NoProfile -File (Join-Path $PSScriptRoot 'build.ps1') 2>&1
    if ($LASTEXITCODE -ne 0) { $b | Select-Object -Last 12 | Write-Host; $allOk = $false }
    $ph = Join-Path $binDir 'phosphor.exe'
    $away = Join-Path $tmp 'packed'
    New-Item -ItemType Directory -Force $away | Out-Null
    cmd /c "`"$ph`" compile tests/games/pack/packed.bas `"$away\g.pbc`" > `"$err`" 2>&1 < NUL"
    cmd /c "`"$ph`" pack --assets tests/games/pack/art `"$away\g.pbc`" `"$away\game.exe`" >> `"$err`" 2>&1 < NUL"
    cmd /c "cd /d C:\ && `"$away\game.exe`" > `"$out`" 2>> `"$err`" < NUL"
    $act = [System.IO.File]::ReadAllText($out).Trim()
    if ($act -ceq "game true `npicture 12 by 5 `nsound true `nfont true") {
        Write-Host 'PASS  pack: a game goes with its pictures and SDL' -ForegroundColor Green
    } else {
        Write-Host "FAIL  pack: a game goes with its pictures and SDL: $act" -ForegroundColor Red
        Get-Content $err | ForEach-Object { Write-Host "    $_" }
        $allOk = $false
    }
    New-Item -ItemType Directory -Force (Join-Path $away 'other\art') | Out-Null
    cmd /c "`"$ph`" pack --assets tests/games/pack/art --assets `"$away\other\art`" `"$away\g.pbc`" `"$away\two.exe`" > `"$out`" 2> `"$err`" < NUL"
    $code = $LASTEXITCODE
    if ($code -eq 2 -and [System.IO.File]::ReadAllText($err).Contains('are called "art"') -and
        -not (Test-Path (Join-Path $away 'two.exe'))) {
        Write-Host 'PASS  pack: two folders of one name are refused' -ForegroundColor Green
    } else {
        Write-Host "FAIL  pack: two folders of one name (exit $code)" -ForegroundColor Red
        $allOk = $false
    }
}

Write-Host ''
if ($prove) {
    if (-not $allOk) { Write-Host 'PROVE FAILURE OK: the corrupted golden was caught' -ForegroundColor Green; exit 0 }
    Write-Host 'PROVE FAILURE FAILED: a corrupted golden passed' -ForegroundColor Red; exit 1
}
if ($allOk) { Write-Host 'GAMES OK' -ForegroundColor Green; exit 0 }
Write-Host 'GAMES FAILED' -ForegroundColor Red; exit 1
