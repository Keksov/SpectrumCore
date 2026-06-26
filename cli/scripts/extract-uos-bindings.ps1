<#
.SYNOPSIS
  Reproducibly import the uos decoder BINDINGS (and their win64 runtime DLLs) that
  SpectrumCore uses for flac/ogg/wav/mp3/opus decode, into lib/uos/.

  These are the subset we actually compile against -- part of our library (tracked,
  alongside lib/src), not a full third-party tree (those live under vendor/, ignored).

  Only the standalone binding units are vendored (they depend solely on FPC RTL:
  dynlibs/classes/ctypes/sysutils/pipes) -- NOT the uos engine or portaudio. This makes
  the SpectrumCore build self-contained (no cross-repo -Fu into GnauralCore).

  Source: GnauralCore/cli/vendor/uos (fredvs/uos, modified LGPL). Re-running is
  idempotent: identical bytes -> identical SHA-256 manifest. uos is modifiedLGPL;
  libsndfile/mpg123/opusfile are LGPL -- GPL-compatible. Relative paths only.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$UosRoot  = Join-Path $RepoRoot '..\GnauralCore\cli\vendor\uos'
$DestRoot = Join-Path $RepoRoot 'src\bindings\uos'

if (-not (Test-Path -LiteralPath $UosRoot)) {
    throw "uos source not found at: $UosRoot"
}

# src: binding units (compiled).  lib: win64 runtime DLLs (dev-only runtime).
$Items = @(
    [ordered]@{ src = 'src/uos_libsndfile.pas';                        dst = 'uos_libsndfile.pas';        role = 'binding'; note = 'libsndfile: flac/ogg/wav' },
    [ordered]@{ src = 'src/uos_mpg123.pas';                            dst = 'uos_mpg123.pas';            role = 'binding'; note = 'mpg123: mp3' },
    [ordered]@{ src = 'src/uos_opusfile.pas';                          dst = 'uos_opusfile.pas';          role = 'binding'; note = 'opusfile: opus files' },
    [ordered]@{ src = 'src/uos_opus.pas';                              dst = 'uos_opus.pas';              role = 'binding'; note = 'opus codec (companion of opusfile)' },
    [ordered]@{ src = 'examples/lib/Windows/64bit/LibSndFile-64.dll';  dst = 'win64/LibSndFile-64.dll';   role = 'dll';     note = 'libsndfile win64 runtime' },
    [ordered]@{ src = 'examples/lib/Windows/64bit/LibMpg123-64.dll';   dst = 'win64/LibMpg123-64.dll';    role = 'dll';     note = 'mpg123 win64 runtime' },
    [ordered]@{ src = 'examples/lib/Windows/64bit/LibOpusFile-64.dll'; dst = 'win64/LibOpusFile-64.dll';  role = 'dll';     note = 'opusfile win64 runtime' }
)

$null = New-Item -ItemType Directory -Force -Path $DestRoot
$null = New-Item -ItemType Directory -Force -Path (Join-Path $DestRoot 'win64')

$entries = @()
foreach ($it in $Items) {
    $srcPath = Join-Path $UosRoot ($it.src -replace '/', '\')
    if (-not (Test-Path -LiteralPath $srcPath)) { throw "Missing uos source: $($it.src)" }
    $dstPath = Join-Path $DestRoot ($it.dst -replace '/', '\')
    Copy-Item -LiteralPath $srcPath -Destination $dstPath -Force
    $sha = (Get-FileHash -LiteralPath $dstPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $bytes = (Get-Item -LiteralPath $dstPath).Length
    $entries += [ordered]@{ file = $it.dst; sourcePath = $it.src; role = $it.role; note = $it.note; bytes = $bytes; sha256 = $sha }
    Write-Host ("  vendored {0,-34} {1,9} B  {2}  [{3}]" -f $it.dst, $bytes, $sha.Substring(0, 12), $it.role)
}

$entries = $entries | Sort-Object -Property file
$manifest = [ordered]@{
    schemaVersion = 1
    note          = 'Vendored uos decoder bindings + win64 runtime DLLs for SpectrumCore audio input (flac/ogg/wav/mp3/opus). Bindings only (no uos engine/portaudio). Source: fredvs/uos (modified LGPL); libsndfile/mpg123/opusfile LGPL. Regenerate with cli/scripts/extract-uos-bindings.ps1.'
    sourceRoot    = 'GnauralCore/cli/vendor/uos'
    files         = @($entries)
}
$manifestPath = Join-Path $DestRoot 'MANIFEST.json'
($manifest | ConvertTo-Json -Depth 6) -replace "`r`n", "`n" | Set-Content -LiteralPath $manifestPath -NoNewline -Encoding utf8
Add-Content -LiteralPath $manifestPath -Value "`n" -NoNewline -Encoding utf8

$readme = @"
# Vendored uos decoder bindings (provenance)

uos decoder **bindings** (and their win64 runtime DLLs) used by SpectrumCore to decode
flac/ogg/wav/mp3/opus. Only the standalone binding units are vendored (FPC RTL deps only);
the uos engine and portaudio are **not** used. Do not edit; regenerate with:

    pwsh -NoProfile cli/scripts/extract-uos-bindings.ps1

Source: ``GnauralCore/cli/vendor/uos`` (fredvs/uos). uos is modified LGPL; libsndfile /
mpg123 / opusfile are LGPL -- GPL-compatible. Integrity in ``MANIFEST.json`` (SHA-256).
"@
$readmePath = Join-Path $DestRoot 'README.md'
($readme -replace "`r`n", "`n") | Set-Content -LiteralPath $readmePath -NoNewline -Encoding utf8
Add-Content -LiteralPath $readmePath -Value "`n" -NoNewline -Encoding utf8

Write-Host ("MANIFEST: {0} ({1} files)" -f $manifestPath, $entries.Count)
