<#
  parity-common.ps1 — helpers shared by the SpectrumCore acceptance scripts.

  Dot-source it:  . (Join-Path $PSScriptRoot 'lib/parity-common.ps1')

  Single home of the get-tile blob decoder. Since SF11.6 the worker answers get-tile
  with "binsB64" (base64, little-endian Float32, row-major [emittedFrameCount][binCount])
  and no per-frame JSON arrays; readers that still index tile.frames[0].bins compare
  nothing (F-0053). There were already two decoders in the tree — this one (moved out of
  probe-bin-mapping.ps1) and tileBinsFloat32 in GnauralCore/ui/composables/spectrogram-render.ts
  — so a third is never written: run-parity-tests.ps1 and probe-bin-mapping.ps1 share this.

  Contract of the decoder (CT-D2): an absent/empty blob, an empty tile or a changed layout
  is an ERROR, never a silently empty array. A check that got nothing must go red, not pass
  by comparing null with null (the F-0012 family).
#>

# Decode a get-tile "binsB64" blob into a flat single[] of frameCount*binCount values
# (row-major: value(frame f, bin b) = flat[f * binCount + b]).
function Decode-BinsB64([string]$b64, [int]$frameCount, [int]$binCount) {
    if ([string]::IsNullOrWhiteSpace($b64)) { throw 'binsB64 is absent or empty' }
    if ($frameCount -le 0) { throw "emittedFrameCount $frameCount is not > 0" }
    if ($binCount -le 0) { throw "binCount $binCount is not > 0" }
    $bytes = [Convert]::FromBase64String($b64)
    if ($bytes.Length -ne $frameCount * $binCount * 4) {
        throw "binsB64 length $($bytes.Length) != $frameCount x $binCount x 4"
    }
    $vals = New-Object 'single[]' ($frameCount * $binCount)
    [Buffer]::BlockCopy($bytes, 0, $vals, 0, $bytes.Length)
    return $vals
}

# Decode a whole get-tile response into rows: .rows[f] is a single[] of .binCount values.
# Throws (never returns an empty shape) when the response is not a well-formed tile.
function Get-TileMatrix($tile, [string]$ctx) {
    if ($null -eq $tile) { throw "${ctx}: no tile response" }
    $props = $tile.PSObject.Properties.Name
    if (-not ($props -contains 'ok')) { throw "${ctx}: tile response has no 'ok'" }
    if (-not $tile.ok) {
        $err = if ($props -contains 'error') { $tile.error } else { '<none>' }
        throw "${ctx}: tile ok != true (error=$err)"
    }
    foreach ($k in @('binsB64', 'emittedFrameCount', 'binCount')) {
        if (-not (($props -contains $k) -and ($null -ne $tile.$k))) {
            throw "${ctx}: tile response missing '$k'"
        }
    }
    $fc = [int]$tile.emittedFrameCount
    $bc = [int]$tile.binCount
    $flat = Decode-BinsB64 ([string]$tile.binsB64) $fc $bc
    $rows = New-Object 'object[]' $fc
    for ($f = 0; $f -lt $fc; $f++) {
        $row = New-Object 'single[]' $bc
        [System.Array]::Copy($flat, $f * $bc, $row, 0, $bc)
        $rows[$f] = $row
    }
    return [pscustomobject]@{
        ctx        = $ctx
        frameCount = $fc
        binCount   = $bc
        rows       = $rows
        flat       = $flat
    }
}

# Get-TileMatrix, but a malformed tile becomes ONE red check instead of aborting the suite.
# Returns $null after appending the reason to $failList.
function Read-TileMatrix($tile, [string]$ctx, $failList) {
    try {
        return (Get-TileMatrix $tile $ctx)
    } catch {
        $failList.Add($_.Exception.Message)
        return $null
    }
}

# Largest absolute difference between two decoded bin rows; -1 when the shapes differ.
function Get-MaxAbsDiff($a, $b) {
    if ($a.Count -ne $b.Count) { return -1.0 }
    $maxd = 0.0
    for ($i = 0; $i -lt $a.Count; $i++) {
        $d = [math]::Abs([double]$a[$i] - [double]$b[$i])
        if ($d -gt $maxd) { $maxd = $d }
    }
    return $maxd
}

# --- executed-block accounting (CT-D10) -------------------------------------
# A suite whose checks never run reports "pass": status is derived from the number of
# failures alone, so 0 executed checks = 0 failures = green (the engine behind F-0012 and
# F-0053). The cure is not a magic minimum count but a declaration: a suite lists the check
# blocks it is supposed to run, each block marks itself when it reaches a verdict, and any
# divergence between the two lists fails the suite.

function New-BlockLedger([string[]]$declared) {
    return [pscustomobject]@{
        declared = @($declared)
        executed = (New-Object 'System.Collections.Generic.HashSet[string]')
    }
}

# Called by a block once it has produced a verdict (green OR red) — never on the way in.
function Complete-Block($ledger, [string]$id) { [void]$ledger.executed.Add($id) }

function Assert-BlocksExecuted($ledger, $failList) {
    if (@($ledger.declared).Count -eq 0) {
        $failList.Add('block accounting: the declared block list is empty')
        return
    }
    $missing = @($ledger.declared | Where-Object { -not $ledger.executed.Contains($_) })
    $unknown = @($ledger.executed | Where-Object { $ledger.declared -notcontains $_ })
    if ($missing.Count -gt 0) {
        $failList.Add("block accounting: declared but never executed: $($missing -join ', ')")
    }
    if ($unknown.Count -gt 0) {
        $failList.Add("block accounting: executed but not declared: $($unknown -join ', ')")
    }
    if (($missing.Count -eq 0) -and ($unknown.Count -eq 0)) {
        Write-Host ("  blocks executed: {0}/{1} declared ({2})" -f `
            $ledger.executed.Count, @($ledger.declared).Count, (@($ledger.declared) -join ', '))
    }
}
