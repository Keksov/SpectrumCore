<#
  Puts the worker and its decoder libraries into the hosts of the workspace; the work and its description are in
  bundle-worker.ts (plan linux-macos, LMX8.3). A failure is thrown with the last line of its output, which names every
  destination that failed: run-parity-tests.ps1 turns it into its WARN (CBW-D2).
#>
[CmdletBinding()]
param(
  [string]$Platform,
  [string]$SourceDir,
  [string]$DestDir,
  [int]$WorkerProtocol
)

$ErrorActionPreference = 'Stop'
$options = @()
if ($Platform) { $options += '--platform', $Platform }
if ($SourceDir) { $options += '--source-dir', $SourceDir }
if ($DestDir) { $options += '--dest-dir', $DestDir }
if ($WorkerProtocol) { $options += '--worker-protocol', $WorkerProtocol }

$last = ''
& (Join-Path $PSScriptRoot 'run-ts.bat') (Join-Path $PSScriptRoot 'bundle-worker.ts') @options | ForEach-Object { Write-Host $_; $last = $_ }
if ($LASTEXITCODE -ne 0) { throw $last }
