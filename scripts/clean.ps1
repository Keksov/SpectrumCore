<#
.SYNOPSIS
  List (default) or remove (-Force) the regenerable build caches / artifacts of the
  SpectrumCore tree (plan: repo-structure-cleanup, decision DC2). Reclaims ~16-18 GB.

  Dry-run by default: prints each target dir + size. Pass -Force to delete.
  Only touches regenerable caches/outputs -- never src/, spec/, research/ docs, patches/,
  or the reproducible-import scripts.

  Relative paths only (resolved from the repo root = two levels up from this script).
#>
[CmdletBinding()]
param([switch]$Force)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# Regenerable caches / build outputs (some may not exist).
$Targets = @(
    'lib\b',                          # conan home cache
    'lib\build',                      # ffmpeg / fftw / audacity build trees
    'lib\vendor',                     # full third-party source (re-fetched by build scripts)
    'lib\audacity\master\build',      # audacity build tree
    'cli\tmp',                        # one-shot scratch
    'cli\build',                      # compiled outputs (legacy location)
    'build'                           # compiled outputs (target location)
)

function Get-DirSizeGB([string]$p) {
    try {
        $b = (Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue |
              Measure-Object -Property Length -Sum).Sum
        if (-not $b) { return 0.0 }
        return [math]::Round($b / 1GB, 2)
    } catch { return 0.0 }
}

$total = 0.0
foreach ($t in $Targets) {
    $p = Join-Path $RepoRoot $t
    if (Test-Path -LiteralPath $p) {
        $gb = Get-DirSizeGB $p
        $total += $gb
        if ($Force) {
            Write-Host ("  removing {0,-30} {1,7:n2} GB" -f $t, $gb)
            Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
        } else {
            Write-Host ("  {0,-30} {1,7:n2} GB" -f $t, $gb)
        }
    }
}
$verb = if ($Force) { 'removed' } else { 'reclaimable (dry-run; pass -Force to remove)' }
Write-Host ("total: {0:n2} GB {1}" -f $total, $verb)
