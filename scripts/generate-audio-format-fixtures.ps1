<#
  WA3.1: regenerate the encoded audio fixtures (flac/ogg/mp3/opus) from the WAV
  fixture, for the unified-audio-reader + worker format tests.

  flac is lossless (decodes bit-exact to the source 16-bit WAV); ogg/mp3/opus are
  lossy (decoder-version-dependent), so the committed copies are the source of
  truth for tests and this script just documents how they were produced.

  Requires ffmpeg on PATH (or pass -FfmpegExe). Run from anywhere.
#>
[CmdletBinding()]
param(
    [string]$FfmpegExe = 'ffmpeg',
    [string]$SourceWav,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $SourceWav) { $SourceWav = Join-Path $repoRoot 'tests/fixtures/sine440_1s_mono_44k.wav' }
if (-not $OutDir)    { $OutDir    = Join-Path $repoRoot 'tests/fixtures' }

if (-not (Test-Path -LiteralPath $SourceWav)) { throw "source WAV not found: $SourceWav" }
$base = [System.IO.Path]::GetFileNameWithoutExtension($SourceWav)

$targets = @(
    @{ ext = 'flac'; args = @('-c:a', 'flac') },                       # lossless
    @{ ext = 'ogg';  args = @('-c:a', 'libvorbis') },                  # lossy (vorbis)
    @{ ext = 'mp3';  args = @('-c:a', 'libmp3lame', '-b:a', '192k') }, # lossy
    @{ ext = 'opus'; args = @('-c:a', 'libopus', '-b:a', '96k') }      # lossy (48 kHz)
)

foreach ($t in $targets) {
    $out = Join-Path $OutDir ("{0}.{1}" -f $base, $t.ext)
    & $FfmpegExe -v error -y -i $SourceWav @($t.args) $out
    if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed for $($t.ext) (exit $LASTEXITCODE)" }
    Write-Host ("  wrote {0}" -f $out)
}

Write-Host 'Done. Re-run scripts/run-parity-tests.ps1 -Suite all to verify.'
