<#
  WP1.2: bundle the SpectrumCore worker + its uos decoder DLLs into the MindWave
  app tree (folder-copy distribution, WP-D8) and write a sha256 manifest.

  Binaries are SYNC-ONLY (WP-D3): they are gitignored in the destination; only the
  manifest is committed. Re-run after rebuilding the worker.

  Default source: SpectrumCore/build/<platform>  (build it first via
  scripts/build_fftw_worker_probe_x64.bat).
  Default dest:   MindWaveCore/server/vendor/spectrumcore/<platform>
#>
[CmdletBinding()]
param(
  [string]$Platform = 'win64',
  [string]$SourceDir,
  [string]$DestDir,
  [int]$WorkerProtocol = 1
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot  # SpectrumCore
if (-not $SourceDir) { $SourceDir = Join-Path $repoRoot ("build/{0}" -f $Platform) }
if (-not $DestDir) {
  $DestDir = Join-Path $repoRoot ("../MindWaveCore/server/vendor/spectrumcore/{0}" -f $Platform)
}

$exeName = if ($Platform -like 'win*') { 'SpectrumCoreFftwWorkerProbe.exe' } else { 'SpectrumCoreFftwWorkerProbe' }
$files = @(
  $exeName,
  'LibSndFile-64.dll',
  'LibMpg123-64.dll',
  'LibOpusFile-64.dll',
  'libopus.dll',
  'libogg.dll'
)

if (-not (Test-Path -LiteralPath $SourceDir)) {
  throw "source dir not found: $SourceDir (build the worker first: scripts/build_fftw_worker_probe_x64.bat)"
}
New-Item -ItemType Directory -Force -Path $DestDir | Out-Null

$manifestFiles = @()
foreach ($file in $files) {
  $src = Join-Path $SourceDir $file
  if (-not (Test-Path -LiteralPath $src)) { throw "missing artifact: $src" }
  Copy-Item -LiteralPath $src -Destination (Join-Path $DestDir $file) -Force
  $hash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLower()
  $bytes = (Get-Item -LiteralPath $src).Length
  $manifestFiles += [ordered]@{ name = $file; bytes = $bytes; sha256 = $hash }
  Write-Host ("  bundled {0} ({1} bytes)" -f $file, $bytes)
}

$manifest = [ordered]@{
  schemaVersion  = 1
  platform       = $Platform
  workerProtocol = $WorkerProtocol
  generatedAtUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  sourceDir      = (Resolve-Path -LiteralPath $SourceDir).Path
  files          = $manifestFiles
}
$manifestPath = Join-Path $DestDir 'manifest.json'
($manifest | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $manifestPath -Encoding utf8
Write-Host ("Wrote manifest: {0}" -f $manifestPath)
Write-Host 'Done. The server resolver will now find the bundled worker (no ENV / dev checkout needed).'
