<#
  run-ensure-range-locks.ps1 — regression locks for F-0054 / F-0055 (QA-I60).

  The lazy magnitude/phase buffers of TFftwAnalysis (Opt C) are valid only after
  EnsureRange. Both external consumers that read them crashed with EAccessViolation
  (exit 217) because nothing rebuilt-and-ran them after the buffers became lazy:
    - tests/SpectrumCoreStreamTests.pas   (F-0054, fixed in e56d9c7 — test-side EnsureRange
                                           + explicit phase mode for the phase comparison)
    - src/apps/SpectrumCore.pas one-shot  (F-0055, fixed in ea5afdd — EnsureRange guard
                                           in ComputeFrameBins for non-eager modes)

  A stale pre-lazy exe is exactly the failure mode that hid both findings, so this
  lock always builds from source first (both .bat scripts recompile unconditionally),
  then requires:
    1. SpectrumCoreStreamTests green on the sine fixture (exit 0);
    2. the one-shot CLI to finish every LAZY data mode (magnitude, phase, uphase, pitch)
       with exit 0, exactly one footer, and frameCount matching frame lines.
       (pitch is lazy since F-0163; the reassignment store is eager — out of scope here.)
  Exit code is non-zero if any section is broken.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ScriptDir = $PSScriptRoot
$RepoRoot  = Split-Path -Parent $ScriptDir
$BuildDir  = Join-Path $RepoRoot 'build/win64'
$Fixture   = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'

$failures = New-Object System.Collections.Generic.List[string]

function Write-Head([string]$m) { Write-Host ''; Write-Host ('=== ' + $m + ' ===') }

if (-not (Test-Path -LiteralPath $Fixture)) {
    Write-Host "FAIL: fixture missing: $Fixture"
    exit 1
}
$FixtureAbs = (Resolve-Path -LiteralPath $Fixture).Path

# --- F-0054: streaming-vs-batch test reads lazy buffers via EnsureRange ------
Write-Head 'lock F-0054: SpectrumCoreStreamTests'
& (Join-Path $ScriptDir 'build_stream_tests_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
if ($LASTEXITCODE -ne 0) {
    $failures.Add("stream test build failed (exit $LASTEXITCODE)")
} else {
    $exe = Join-Path $BuildDir 'SpectrumCoreStreamTests.exe'
    if (-not (Test-Path -LiteralPath $exe)) {
        $failures.Add('stream test exe not produced')
    } else {
        & $exe $FixtureAbs 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $failures.Add("SpectrumCoreStreamTests failed (exit $LASTEXITCODE)") }
        else { Write-Host 'ok: streaming-vs-batch green' }
    }
}

# --- F-0055: one-shot CLI survives every lazy data mode ----------------------
Write-Head 'lock F-0055: one-shot CLI lazy data modes'
& (Join-Path $RepoRoot 'cli/build_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
if ($LASTEXITCODE -ne 0) {
    $failures.Add("one-shot build failed (exit $LASTEXITCODE)")
} else {
    $osExe = Join-Path $BuildDir 'SpectrumCore.exe'
    if (-not (Test-Path -LiteralPath $osExe)) {
        $failures.Add('one-shot exe not produced')
    } else {
        foreach ($mode in @('magnitude', 'phase', 'uphase', 'pitch')) {
            $cliArgs = @('--input', $FixtureAbs)
            if ($mode -ne 'magnitude') { $cliArgs += @('--data', $mode) }
            $out = & $osExe @cliArgs 2>$null
            $code = $LASTEXITCODE
            if ($code -ne 0) { $failures.Add("one-shot --data ${mode}: exit $code (expected 0)"); continue }
            $frameLines = @($out | Where-Object { $_ -match '"type":"frame"' }).Count
            $footerLine = @($out | Where-Object { $_ -match '"type":"footer"' })
            if ($footerLine.Count -ne 1) { $failures.Add("one-shot --data ${mode}: footer lines $($footerLine.Count) != 1"); continue }
            $footer = $footerLine[0] | ConvertFrom-Json
            if ([int]$footer.frameCount -lt 1) { $failures.Add("one-shot --data ${mode}: footer frameCount $($footer.frameCount) < 1"); continue }
            if ($frameLines -ne [int]$footer.frameCount) { $failures.Add("one-shot --data ${mode}: $frameLines frame lines != footer frameCount $($footer.frameCount)"); continue }
            Write-Host ("ok: --data {0} -> {1} frames + footer, exit 0" -f $mode, $frameLines)
        }
    }
}

Write-Host ''
if ($failures.Count -gt 0) {
    foreach ($f in $failures) { Write-Host ("FAIL: " + $f) }
    Write-Host ("ensure-range locks: RED ({0} failure(s))" -f $failures.Count)
    exit 1
}
Write-Host 'ensure-range locks: green (stream test + one-shot magnitude/phase/uphase)'
exit 0
