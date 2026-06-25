<#
.SYNOPSIS
  Reproducibly extract the Audacity 3.7.8 reference sources that the Audacity-parity
  plan (cli/spec/audacity-parity-plan.md, decision DA2) ports into SpectrumCore.

  These are verbatim, read-only copies kept for provenance + audit: the Pascal ports
  (NumberScale formulas, the EAC algorithm) cite them. We PORT the algorithm/formulas
  onto our single FFT (FFTW) -- we do NOT compile or link AU3 code (decision DA1).

  Re-running is idempotent: identical source bytes -> identical copies -> identical
  SHA-256 manifest. Audacity 3.7.8 is GPL; SpectrumCore is GPL (attribution in MANIFEST).

  Relative paths only (project convention).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Au3Root  = Join-Path $RepoRoot 'lib\vendor\audacity\3.7.8'
$DestDir  = Join-Path $RepoRoot 'cli\spec\au3-reference'

if (-not (Test-Path -LiteralPath $Au3Root)) {
    throw "Audacity 3.7.8 source not found at: $Au3Root"
}

# Source files to extract. role: 'ported' = we reimplement it in Pascal;
# 'reference' = context for the port (conventions / parameter model).
$Files = @(
    [ordered]@{ src = 'libraries/lib-screen-geometry/NumberScale.h';                    role = 'ported';    note = 'mel/bark/erb/period closed-form math (B1)' },
    [ordered]@{ src = 'libraries/lib-fft/Spectrum.cpp';                                 role = 'ported';    note = 'Pitch (EAC) autocorrelation algorithm (B2)' },
    [ordered]@{ src = 'libraries/lib-fft/Spectrum.h';                                   role = 'reference'; note = 'ComputeSpectrum signature (B2)' },
    [ordered]@{ src = 'libraries/lib-fft/FFT.cpp';                                      role = 'ported';    note = 'Gaussian(a=2.5/3.5/4.5) window formulas (B4.2)' },
    [ordered]@{ src = 'libraries/lib-fft/FFT.h';                                        role = 'reference'; note = 'WindowFunc / RealFFT / PowerSpectrum conventions (B2/B4)' },
    [ordered]@{ src = 'libraries/lib-wave-track-settings/SpectrogramSettings.h';        role = 'reference'; note = 'parameter model: scaleType / algorithm / zeroPaddingFactor (B1/B2/B3)' }
)

if (-not (Test-Path -LiteralPath $DestDir)) {
    New-Item -ItemType Directory -Path $DestDir | Out-Null
}

$entries = @()
foreach ($f in $Files) {
    $srcPath = Join-Path $Au3Root ($f.src -replace '/', '\')
    if (-not (Test-Path -LiteralPath $srcPath)) {
        throw "Missing AU3 source: $($f.src)"
    }
    $destName = Split-Path -Leaf $f.src
    $destPath = Join-Path $DestDir $destName
    Copy-Item -LiteralPath $srcPath -Destination $destPath -Force
    $sha = (Get-FileHash -LiteralPath $destPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $bytes = (Get-Item -LiteralPath $destPath).Length
    $entries += [ordered]@{
        file       = $destName
        sourcePath = $f.src
        role       = $f.role
        note       = $f.note
        bytes      = $bytes
        sha256     = $sha
    }
    Write-Host ("  extracted {0,-26} {1,8} B  {2}  [{3}]" -f $destName, $bytes, $sha.Substring(0, 12), $f.role)
}

# Deterministic manifest (entries sorted by file name).
$entries = $entries | Sort-Object -Property file
$manifest = [ordered]@{
    schemaVersion   = 1
    note            = 'Verbatim Audacity 3.7.8 reference sources for the SpectrumCore Audacity-parity port (DA2). Read-only provenance; ported (not linked) onto FFTW (DA1). GPL; (c) the Audacity Team. Regenerate with cli/scripts/extract-au3-reference.ps1.'
    audacityVersion = '3.7.8'
    sourceRoot      = 'lib/vendor/audacity/3.7.8'
    files           = @($entries)
}
$manifestPath = Join-Path $DestDir 'MANIFEST.json'
($manifest | ConvertTo-Json -Depth 6) -replace "`r`n", "`n" |
    Set-Content -LiteralPath $manifestPath -NoNewline -Encoding utf8
Add-Content -LiteralPath $manifestPath -Value "`n" -NoNewline -Encoding utf8

$readme = @"
# AU3 reference sources (provenance)

Verbatim, **read-only** copies of Audacity 3.7.8 sources that the SpectrumCore
Audacity-parity plan ports. Do **not** edit these files; regenerate with:

    pwsh -NoProfile cli/scripts/extract-au3-reference.ps1

We **port** the algorithm/formulas onto our single FFT (FFTW) and do **not** compile or
link AU3 code (plan decisions DA1/DA2). Integrity is tracked in ``MANIFEST.json`` (SHA-256).

Audacity is licensed GPL; SpectrumCore is GPL. (c) The Audacity Team. The Pascal ports
cite these files and the Tolonen & Karjalainen (2000) reference for the EAC algorithm.
"@
$readmePath = Join-Path $DestDir 'README.md'
($readme -replace "`r`n", "`n") | Set-Content -LiteralPath $readmePath -NoNewline -Encoding utf8
Add-Content -LiteralPath $readmePath -Value "`n" -NoNewline -Encoding utf8

Write-Host ("MANIFEST: {0} ({1} files)" -f $manifestPath, $entries.Count)
