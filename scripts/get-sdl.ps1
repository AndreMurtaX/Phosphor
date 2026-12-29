<#
.SYNOPSIS
  Puts the SDL libraries a game needs into bin\, beside phosphor.exe: SDL3,
  SDL3_ttf and SDL3_mixer, each a fixed version with a known SHA-256, from libsdl-org's releases.

.PARAMETER Downloads
  A folder that has the archives already, instead of the network.
#>
param([string] $Downloads)

. (Join-Path $PSScriptRoot 'lib/runner.ps1')
Assert-RunnerArgs 'get-sdl.ps1' noprove $args

$ErrorActionPreference = 'Stop'
$bin  = Join-Path (Split-Path -Parent $PSScriptRoot) 'bin'
$work = Join-Path $bin 'sdl'
New-Item -ItemType Directory -Force $work | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem

$parts = @(
    @{ Project = 'SDL';     Name = 'SDL3';     Version = '3.4.22'
       Sha = '274a51d063f1e66dc4a529af80e52e5f9de382be3f045b84f0560d76b277f417' },
    @{ Project = 'SDL_ttf'; Name = 'SDL3_ttf'; Version = '3.2.2'
       Sha = '13455007029cf487c5aacaa6ff84406be78ffdbed08f933aba3668680ff245f8' },
    @{ Project = 'SDL_mixer'; Name = 'SDL3_mixer'; Version = '3.2.6'
       Sha = '7248d1c57d62655b798d05f81bd39a8a8b6ff99ab5df272c16b3e34a42f43d89' })
foreach ($p in $parts) {
    $file = "$($p.Name)-$($p.Version)-win32-x64.zip"
    $zip = Join-Path $work $file
    if (-not (Test-Path $zip)) {
        if ($Downloads) { Copy-Item (Join-Path $Downloads $file) "$zip.part" }
        else {
            curl.exe -fsSL --retry 5 --retry-delay 10 -o "$zip.part" "https://github.com/libsdl-org/$($p.Project)/releases/download/release-$($p.Version)/$file"
            if ($LASTEXITCODE -ne 0) { throw "$file did not come (curl exit $LASTEXITCODE)" }
        }
        Move-Item "$zip.part" $zip
    }
    $got = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
    if ($got -ne $p.Sha) { throw "$file is not the file this script knows: SHA-256 $got" }
    $open = [System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entry = $open.GetEntry("$($p.Name).dll")
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $bin "$($p.Name).dll"), $true)
    } finally { $open.Dispose() }
}
Write-Host 'SDL3 3.4.22, SDL3_ttf 3.2.2 and SDL3_mixer 3.2.6 are in' $bin
