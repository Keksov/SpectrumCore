<#
  run-parity-tests.ps1 — SpectrumCore CLI acceptance-harness orchestrator.

  Suites:
    ledger      validate showspectrum-cli-progress.json shape + acyclic dependsOn DAG,
                print the next actionable step (resume protocol, plan §1.1).
    unit        build + run the Free Pascal CLI unit tests (added in S0.2).
    golden      fixture × parameter outputs vs committed cli/tests/golden (added in S0.2).
    structural  structural checks vs ffmpeg/Audacity references (added in S0.2; non-blocking).
    contract    worker JSON-contract regression vs fftw-worker-probe-contract.md (added in S0.2).
    all         run every implemented suite.

  Flags:
    -Step <id>       limit to the suites a step needs (advisory; recorded in results).
    -Suite <name>    one of ledger|unit|golden|structural|contract|all (default: all).
    -UpdateGolden    (re)generate goldens; never use inside a "done" gate.

  Paths are derived from $PSScriptRoot (no hardcoded absolute paths). Results are written
  under cli/tmp/parity/<timestamp>/ (gitignored). Exit code is non-zero on any suite failure.

  NOTE: This S0.1 revision implements the `ledger` suite. The unit/golden/structural/contract
  suites are filled in by step S0.2.
#>
[CmdletBinding()]
param(
    [string]$Step = '',
    [ValidateSet('ledger','unit','golden','structural','contract','all')]
    [string]$Suite = 'all',
    [switch]$UpdateGolden
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# --- Path anchors (relative to this script) ---
$ScriptDir    = $PSScriptRoot
$CliDir       = Split-Path -Parent $ScriptDir
$RepoRoot     = Split-Path -Parent $CliDir
$SpecDir      = Join-Path $CliDir 'spec'
$ProgressJson = Join-Path $SpecDir 'showspectrum-cli-progress.json'
$ResultsRoot  = Join-Path $CliDir 'tmp/parity'
$Stamp        = (Get-Date -Format 'yyyyMMdd-HHmmss')
$ResultsDir   = Join-Path $ResultsRoot $Stamp

function Write-Head([string]$m) { Write-Host ''; Write-Host ('=== ' + $m + ' ===') }
function Write-Info([string]$m) { Write-Host $m }

function New-SuiteResult([string]$name, [string]$status, [int]$pass, [int]$total, $failures, $extra) {
    [pscustomobject]@{
        suite    = $name
        status   = $status
        pass     = $pass
        total    = $total
        failures = @($failures)
        extra    = $extra
    }
}

# --- ledger suite -----------------------------------------------------------
function Invoke-LedgerSuite {
    Write-Head 'suite: ledger'
    $fail = New-Object System.Collections.Generic.List[string]
    $total = 0

    if (-not (Test-Path -LiteralPath $ProgressJson)) {
        $fail.Add("progress ledger not found: $ProgressJson")
        return (New-SuiteResult 'ledger' 'fail' 0 1 $fail $null)
    }

    $ledger = Get-Content -LiteralPath $ProgressJson -Raw | ConvertFrom-Json

    # 1) has steps[]
    $total++
    $hasSteps = ($ledger.PSObject.Properties.Name -contains 'steps') -and ($ledger.steps.Count -gt 0)
    if (-not $hasSteps) { $fail.Add('ledger has no steps[]') }

    $ids = @()
    if ($hasSteps) { $ids = @($ledger.steps | ForEach-Object { $_.id }) }

    # 2) every step has the required fields
    $total++
    $shapeOk = $true
    if ($hasSteps) {
        foreach ($s in $ledger.steps) {
            foreach ($k in @('id','status','dependsOn')) {
                if (-not ($s.PSObject.Properties.Name -contains $k)) {
                    $shapeOk = $false
                    $fail.Add("step '$($s.id)' missing field '$k'")
                }
            }
        }
    }

    # 3) every dependsOn references an existing step id
    $total++
    if ($hasSteps) {
        foreach ($s in $ledger.steps) {
            foreach ($d in @($s.dependsOn)) {
                if ($d -and ($ids -notcontains $d)) {
                    $fail.Add("step '$($s.id)' dependsOn unknown step '$d'")
                }
            }
        }
    }

    # 4) dependency DAG is acyclic (Kahn topological sort)
    $total++
    if ($hasSteps) {
        $depMap = @{}
        $dependents = @{}
        $indeg = @{}
        foreach ($id in $ids) {
            $depMap[$id] = @()
            $dependents[$id] = New-Object System.Collections.Generic.List[string]
        }
        foreach ($s in $ledger.steps) {
            $depMap[$s.id] = @(@($s.dependsOn) | Where-Object { $_ })
        }
        foreach ($id in $ids) { $indeg[$id] = @($depMap[$id]).Count }
        foreach ($id in $ids) {
            foreach ($d in $depMap[$id]) {
                if ($dependents.ContainsKey($d)) { $dependents[$d].Add($id) }
            }
        }
        $queue = New-Object System.Collections.Generic.Queue[string]
        foreach ($id in $ids) { if ($indeg[$id] -eq 0) { $queue.Enqueue($id) } }
        $processed = 0
        while ($queue.Count -gt 0) {
            $n = $queue.Dequeue(); $processed++
            foreach ($m in $dependents[$n]) {
                $indeg[$m]--
                if ($indeg[$m] -eq 0) { $queue.Enqueue($m) }
            }
        }
        if ($processed -ne $ids.Count) {
            $fail.Add("dependency DAG has a cycle (sorted $processed of $($ids.Count) steps)")
        }
    }

    # next actionable step (resume protocol)
    $next = $null
    if ($hasSteps) {
        $resume = $ledger.steps | Where-Object { $_.status -in @('in-progress','blocked') } | Select-Object -First 1
        if ($resume) {
            $next = $resume
        } else {
            $doneIds = @($ledger.steps | Where-Object { $_.status -eq 'done' } | ForEach-Object { $_.id })
            $next = $ledger.steps | Where-Object {
                ($_.status -ne 'done') -and
                (@(@($_.dependsOn) | Where-Object { $_ -and ($doneIds -notcontains $_) }).Count -eq 0)
            } | Select-Object -First 1
        }
    }

    if ($next) {
        Write-Info ("next actionable step: [{0}] {1}  (status={2})" -f $next.id, $next.title, $next.status)
    } else {
        Write-Info 'next actionable step: <none - all steps done>'
    }

    $status = if ($fail.Count -eq 0) { 'pass' } else { 'fail' }
    Write-Info ("ledger validations: {0}/{1} passed" -f ($total - $fail.Count), $total)
    $nextObj = if ($next) { [pscustomobject]@{ id = $next.id; title = $next.title; status = $next.status } } else { $null }
    return (New-SuiteResult 'ledger' $status ($total - $fail.Count) $total $fail $nextObj)
}

function Invoke-PendingSuite([string]$name) {
    Write-Head "suite: $name"
    Write-Info "(pending - implemented in step S0.2)"
    return (New-SuiteResult $name 'pending' 0 0 @() $null)
}

# --- dispatch ---------------------------------------------------------------
$results = New-Object System.Collections.Generic.List[object]

switch ($Suite) {
    'ledger'     { $results.Add((Invoke-LedgerSuite)) }
    'unit'       { $results.Add((Invoke-PendingSuite 'unit')) }
    'golden'     { $results.Add((Invoke-PendingSuite 'golden')) }
    'structural' { $results.Add((Invoke-PendingSuite 'structural')) }
    'contract'   { $results.Add((Invoke-PendingSuite 'contract')) }
    'all' {
        $results.Add((Invoke-LedgerSuite))
        $results.Add((Invoke-PendingSuite 'unit'))
        $results.Add((Invoke-PendingSuite 'golden'))
        $results.Add((Invoke-PendingSuite 'structural'))
        $results.Add((Invoke-PendingSuite 'contract'))
    }
}

# --- write results ----------------------------------------------------------
New-Item -ItemType Directory -Force -Path $ResultsDir | Out-Null
$payload = [pscustomobject]@{
    timestamp = $Stamp
    suite     = $Suite
    step      = $Step
    results   = $results
}
$payload | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $ResultsDir 'results.json') -Encoding UTF8

$summary = New-Object System.Collections.Generic.List[string]
$summary.Add("SpectrumCore parity harness — $Stamp (suite=$Suite)")
foreach ($r in $results) {
    $summary.Add(('{0,-11} {1,-8} {2}/{3}' -f $r.suite, $r.status, $r.pass, $r.total))
}
$summaryText = ($summary -join [Environment]::NewLine)
Set-Content -LiteralPath (Join-Path $ResultsDir 'summary.txt') -Value $summaryText -Encoding UTF8

Write-Head 'summary'
Write-Info $summaryText
Write-Info ''
Write-Info "results: $ResultsDir"

$failed = @($results | Where-Object { $_.status -eq 'fail' })
if ($failed.Count -gt 0) { exit 1 } else { exit 0 }
