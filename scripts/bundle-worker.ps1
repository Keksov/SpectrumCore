<#
  WP1.2: bundle the SpectrumCore worker + its uos decoder DLLs into a host's app tree
  (folder-copy distribution, WP-D8) and write a sha256 manifest.

  Binaries are SYNC-ONLY (WP-D3): they are gitignored in the destination; only the
  manifest is committed. Invoked automatically at the end of
  scripts/build_fftw_worker_probe_x64.bat; safe to re-run by hand any time.

  Default source: SpectrumCore/build/<platform>  (build it first via
  scripts/build_fftw_worker_probe_x64.bat).

  Destinations (GCY5.3, plan gnauralcity, GCY-D36 -- every host of the workspace gets the worker):
    -DestDir <dir>      exactly that folder, nothing else (as before GCY5.3);
    SPECTRUMCORE_BUNDLE_DESTDIR=<dir>
                        (no -DestDir; plan contract-bundle-warn, CBW-D3) exactly that folder, labelled
                        SPECTRUMCORE_BUNDLE_DESTDIR; hosts.json is not read. An explicit -DestDir wins;
                        an empty value counts as unset. The override is announced by a NOTE line, so a
                        value left behind in a developer's environment does not redirect a sync silently;
    no -DestDir         <serverDir>/vendor/spectrumcore/<platform> of EVERY host listed in the
                        workspace's host registry ../hosts.json (GCY-D32); a host whose server folder
                        is not there (its repo not cloned) is skipped with a NOTE line;
    no hosts.json       (SpectrumCore cloned on its own) the single pre-GCY5.3 destination
                        ../MindWaveCore/server/vendor/spectrumcore/<platform>, when MindWaveCore/server
                        is there; otherwise nothing is synced (NOTE, exit 0).
  A host whose copy fails (e.g. its running server holds the worker exe) does not stop the others;
  the script fails at the end, naming every failed destination.
  The dev fallback stays: GnauralCore's resolver still finds SpectrumCore/build/<platform> when a host
  has no bundled copy (GnauralCore/server/spectrogram-bridge.ts, resolveSpectrogramWorkerExe).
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
$workspaceRoot = Split-Path -Parent $repoRoot  # the KKMindWave workspace (when SpectrumCore is in one)
if (-not $SourceDir) { $SourceDir = Join-Path $repoRoot ("build/{0}" -f $Platform) }

# --- destinations ----------------------------------------------------------------------------------
# Each: @{ label; dir }. Resolved before anything is copied, so a broken registry copies nothing.
$destinations = @()
$envDestDir = $env:SPECTRUMCORE_BUNDLE_DESTDIR
if ($DestDir) {
  $destinations += @{ label = 'explicit -DestDir'; dir = $DestDir }
} elseif ($envDestDir) {
  Write-Host ("NOTE: SPECTRUMCORE_BUNDLE_DESTDIR is set - syncing only into {0}; the host registry is not read" -f $envDestDir)
  $destinations += @{ label = 'SPECTRUMCORE_BUNDLE_DESTDIR'; dir = $envDestDir }
} else {
  $hostsPath = Join-Path $workspaceRoot 'hosts.json'
  if (Test-Path -LiteralPath $hostsPath -PathType Leaf) {
    try {
      $registry = [System.IO.File]::ReadAllText($hostsPath) | ConvertFrom-Json
    } catch {
      throw "hosts.json is not valid JSON: $hostsPath ($($_.Exception.Message))"
    }
    $hostList = @($registry.hosts)
    if ($hostList.Count -eq 0) { throw "hosts.json lists no host: $hostsPath" }
    Write-Host ("Host registry: {0} ({1} host(s))" -f $hostsPath, $hostList.Count)
    for ($i = 0; $i -lt $hostList.Count; $i++) {
      $h = $hostList[$i]
      if (-not ($h.id -is [string]) -or -not ($h.serverDir -is [string]) -or $h.id.Trim() -eq '' -or $h.serverDir.Trim() -eq '') {
        throw ("hosts.json: hosts[{0}] has no id/serverDir string ({1})" -f $i, $hostsPath)
      }
      $serverDir = [System.IO.Path]::GetFullPath((Join-Path $workspaceRoot $h.serverDir))
      if (-not (Test-Path -LiteralPath $serverDir -PathType Container)) {
        Write-Host ("NOTE: host {0}: server folder {1} not found (repo not cloned?) - skipped" -f $h.id, $serverDir)
        continue
      }
      $destinations += @{ label = ("host {0}" -f $h.id); dir = (Join-Path $serverDir ("vendor/spectrumcore/{0}" -f $Platform)) }
    }
  } else {
    $legacyServer = Join-Path $workspaceRoot 'MindWaveCore/server'
    Write-Host ("NOTE: no host registry at {0} (SpectrumCore outside a KKMindWave workspace?) - falling back to the single pre-GCY5.3 destination under MindWaveCore/server" -f $hostsPath)
    if (Test-Path -LiteralPath $legacyServer -PathType Container) {
      $destinations += @{ label = 'MindWaveCore (no registry)'; dir = (Join-Path $legacyServer ("vendor/spectrumcore/{0}" -f $Platform)) }
    } else {
      Write-Host ("NOTE: {0} not found either - bundled copy NOT synced anywhere." -f $legacyServer)
    }
  }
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
if ($destinations.Count -eq 0) {
  Write-Host 'Done. Nothing to sync.'
  exit 0
}

# --- the manifest: one per source build, identical in every destination ----------------------------
$manifestFiles = @()
foreach ($file in $files) {
  $src = Join-Path $SourceDir $file
  if (-not (Test-Path -LiteralPath $src)) { throw "missing artifact: $src" }
  $hash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLower()
  $bytes = (Get-Item -LiteralPath $src).Length
  $manifestFiles += [ordered]@{ name = $file; bytes = $bytes; sha256 = $hash }
}

$manifest = [ordered]@{
  schemaVersion  = 1
  platform       = $Platform
  workerProtocol = $WorkerProtocol
  generatedAtUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  sourceDir      = (Resolve-Path -LiteralPath $SourceDir).Path
  files          = $manifestFiles
}
# The manifest is the one COMMITTED part of this sync, so its formatting has to be stable: raw
# ConvertTo-Json emits a BOM, 4-space indent and doubled spaces after colons, which rewrites every
# line of the committed file on each run and buries the one line that actually changed (the hash).
# Normalize to the committed convention — no BOM, 2-space indent, CRLF.
# Written out by hand rather than via ConvertTo-Json: its layout varies by PowerShell version (BOM,
# 4-space indent, extra padding inside arrays), which rewrote every line of the committed file on
# each run and buried the one line that actually changed. The shape here is fixed and small.
$esc = { param($s) ($s -replace '\\', '\\' -replace '"', '\"') }
$lines = @('{')
$lines += '  "schemaVersion": {0},' -f $manifest.schemaVersion
$lines += '  "platform": "{0}",' -f (& $esc $manifest.platform)
$lines += '  "workerProtocol": {0},' -f $manifest.workerProtocol
$lines += '  "generatedAtUtc": "{0}",' -f $manifest.generatedAtUtc
$lines += '  "sourceDir": "{0}",' -f (& $esc $manifest.sourceDir)
$lines += '  "files": ['
for ($i = 0; $i -lt $manifestFiles.Count; $i++) {
  $entry = $manifestFiles[$i]
  $lines += '    {'
  $lines += '      "name": "{0}",' -f (& $esc $entry.name)
  $lines += '      "bytes": {0},' -f $entry.bytes
  $lines += '      "sha256": "{0}"' -f $entry.sha256
  $lines += if ($i -lt $manifestFiles.Count - 1) { '    },' } else { '    }' }
}
$lines += '  ]'
$lines += '}'
$json = $lines -join "`r`n"

# --- copy into every destination; one failure does not stop the others -----------------------------
$failed = @()
foreach ($dest in $destinations) {
  Write-Host ("Bundling into {0}: {1}" -f $dest.label, $dest.dir)
  try {
    New-Item -ItemType Directory -Force -Path $dest.dir | Out-Null
    foreach ($entry in $manifestFiles) {
      Copy-Item -LiteralPath (Join-Path $SourceDir $entry.name) -Destination (Join-Path $dest.dir $entry.name) -Force
      Write-Host ("  bundled {0} ({1} bytes)" -f $entry.name, $entry.bytes)
    }
    $manifestPath = Join-Path $dest.dir 'manifest.json'
    [System.IO.File]::WriteAllText($manifestPath, $json + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("  wrote manifest: {0}" -f $manifestPath)
  } catch {
    Write-Host ("  FAILED: {0}" -f $_.Exception.Message)
    $failed += ("{0} ({1})" -f $dest.label, $dest.dir)
  }
}
if ($failed.Count -gt 0) {
  throw ("bundle sync failed for: {0} (a running server of that host may hold the worker exe - stop it and re-run)" -f ($failed -join '; '))
}
Write-Host ("Done. Synced {0} destination(s); the server resolver of each will find its bundled worker (no ENV / dev checkout needed)." -f $destinations.Count)
