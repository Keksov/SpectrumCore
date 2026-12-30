<#
  run-parity-tests.ps1 — SpectrumCore CLI acceptance-harness orchestrator.

  Suites:
    ledger      validate showspectrum-cli-progress.json shape + acyclic dependsOn DAG,
                print the next actionable step (resume protocol, plan §1.1).
    unit        check the build flags of both fpc-x64.cfg, build + run the Free Pascal unit tests (tests).
    golden      fixture × parameter outputs vs committed cli/tests/golden within tolerance.
    structural  structural checks vs ffmpeg/Audacity references (non-blocking: its failures
                do not change the exit code). NOT empty — see Invoke-StructuralSuite.
    contract    worker JSON-contract regression vs fftw-worker-probe-contract.md. Declares
                the cross-check blocks it must run and fails if any of them did not run
                (CT-D10) — a suite that executes nothing must never report "pass".
    all         run every suite.

  Flags:
    -Step <id>       advisory; recorded in results.json.
    -Suite <name>    one of ledger|unit|golden|structural|contract|all (default: all).
    -UpdateGolden    (re)generate goldens for matrix cases; never use inside a "done" gate.

  Paths are derived from $PSScriptRoot (no hardcoded absolute paths). Results are written
  under cli/tmp/parity/<timestamp>/ (gitignored). Exit code is non-zero if any *blocking*
  suite fails (structural is non-blocking).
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
$RepoRoot     = Split-Path -Parent $ScriptDir
$KkRoot       = Split-Path -Parent $RepoRoot
$BuildDir     = Join-Path $RepoRoot 'build/win64'
$CliDir       = Join-Path $RepoRoot 'cli'
$SpecDir      = Join-Path $RepoRoot 'spec'
$ProgressJson = Join-Path $SpecDir 'showspectrum-cli-progress.json'
$ResultsRoot  = Join-Path $RepoRoot 'build/parity'
$Stamp        = (Get-Date -Format 'yyyyMMdd-HHmmss')
$ResultsDir   = Join-Path $ResultsRoot $Stamp
$FpcBin       = Join-Path $KkRoot 'VendorsCore/fpc/fpc-main/bin/x86_64-win64'
$FpcExe       = Join-Path $FpcBin 'fpc.exe'

# get-tile blob decoder, shared with probe-bin-mapping.ps1 (CT-D8): since SF11.6 tiles carry
# binsB64, not per-frame JSON arrays. Never re-implement it here.
. (Join-Path $ScriptDir 'lib/parity-common.ps1')

function Write-Head([string]$m) { Write-Host ''; Write-Host ('=== ' + $m + ' ===') }
function Write-Info([string]$m) { Write-Host $m }

function New-SuiteResult([string]$name, [string]$status, [int]$pass, [int]$total, $failures, $extra, [bool]$blocking = $true) {
    [pscustomobject]@{
        suite    = $name
        status   = $status
        pass     = $pass
        total    = $total
        blocking = $blocking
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

    $total++
    $hasSteps = ($ledger.PSObject.Properties.Name -contains 'steps') -and ($ledger.steps.Count -gt 0)
    if (-not $hasSteps) { $fail.Add('ledger has no steps[]') }

    $ids = @()
    if ($hasSteps) { $ids = @($ledger.steps | ForEach-Object { $_.id }) }

    $total++
    if ($hasSteps) {
        foreach ($s in $ledger.steps) {
            foreach ($k in @('id','status','dependsOn')) {
                if (-not ($s.PSObject.Properties.Name -contains $k)) {
                    $fail.Add("step '$($s.id)' missing field '$k'")
                }
            }
        }
    }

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

# --- build flags (SWS-D3) ----------------------------------------------------
# A lost -O2 shows up only as time, a lost -B as a mixed binary: FPC does not recompile a ready .ppu
# when -O or -d changes (F-0060, QA-I64). Returns the list of problems, empty when all is well.
function Test-BuildFlags {
    $problems = New-Object System.Collections.Generic.List[string]
    foreach ($rel in 'scripts/fpc-x64.cfg', 'cli/fpc-x64.cfg', 'scripts/fpc-linux-x86_64.cfg', 'scripts/fpc-macos-arm64.cfg') {
        $flags = @(Get-Content -LiteralPath (Join-Path $RepoRoot $rel) | ForEach-Object { $_.Trim() } |
            Where-Object { $_ -cmatch '^-(O|B$)' })
        $levels = @($flags | Where-Object { $_ -cmatch '^-O' })
        if (($levels -join ' ') -cne '-O2') { $problems.Add("$($rel): expected exactly one optimization flag, -O2, got '$($levels -join ' ')'") }
        if ($flags -cnotcontains '-B') { $problems.Add("$($rel): -B is missing") }
    }
    foreach ($bat in Get-ChildItem -Path (Join-Path $RepoRoot 'scripts/*.bat'), (Join-Path $RepoRoot 'cli/*.bat')) {
        foreach ($line in Get-Content -LiteralPath $bat.FullName) {
            if ($line -cmatch '@fpc-x64\.cfg.*\s-(O|B-)') { $problems.Add("$($bat.Name): overrides the flags of fpc-x64.cfg") }
        }
    }
    return ,$problems
}

# --- unit suite -------------------------------------------------------------
function Invoke-UnitSuite {
    Write-Head 'suite: unit'
    $fail = New-Object System.Collections.Generic.List[string]
    $total = 0
    $exe = Join-Path $BuildDir 'SpectrumCoreCliTests.exe'

    $total++
    $flagProblems = Test-BuildFlags
    if ($flagProblems.Count -gt 0) { $fail.Add("build flags: $($flagProblems -join '; ')") }

    $total++
    if (-not (Test-Path -LiteralPath $FpcExe)) {
        $fail.Add("fpc compiler not found: $FpcExe")
    } else {
        New-Item -Force -ItemType Directory -Path (Join-Path $BuildDir 'dcu') | Out-Null
        $oldPath = $env:PATH
        $env:PATH = "$FpcBin;$env:PATH"
        $buildCode = 1
        Push-Location $ScriptDir
        try {
            & $FpcExe -n '@fpc-x64.cfg' '..\tests\SpectrumCoreCliTests.pas' 2>&1 | ForEach-Object { Write-Host $_ }
            $buildCode = $LASTEXITCODE
        } finally {
            Pop-Location
            $env:PATH = $oldPath
        }
        if ($buildCode -ne 0) {
            $fail.Add("unit test build failed (exit $buildCode)")
        } else {
            $total++
            if (-not (Test-Path -LiteralPath $exe)) {
                $fail.Add("unit test exe not produced: $exe")
            } else {
                & $exe 2>&1 | ForEach-Object { Write-Host $_ }
                $runCode = $LASTEXITCODE
                if ($runCode -ne 0) { $fail.Add("unit tests reported failures (exit $runCode)") }
            }
        }
    }

    # S4.1: FFTW-linked streaming-vs-batch integration test
    $total++
    $streamExe = Join-Path $BuildDir 'SpectrumCoreStreamTests.exe'
    $streamFx = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'
    & (Join-Path $ScriptDir 'build_stream_tests_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) {
        $fail.Add("stream test build failed (exit $LASTEXITCODE)")
    } elseif (-not (Test-Path -LiteralPath $streamExe)) {
        $fail.Add('stream test exe not produced')
    } elseif (-not (Test-Path -LiteralPath $streamFx)) {
        $fail.Add('stream test fixture missing')
    } else {
        & $streamExe (Resolve-Path -LiteralPath $streamFx).Path 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $fail.Add("streaming-vs-batch test failed (exit $LASTEXITCODE)") }
    }

    # WA3.1: unified audio-reader test (wav/flac/ogg/mp3/opus decode; flac == wav bit-exact)
    $total++
    $audioExe = Join-Path $BuildDir 'SpectrumCoreAudioReaderTests.exe'
    $audioFxDir = Join-Path $RepoRoot 'tests/fixtures'
    & (Join-Path $ScriptDir 'build_audio_reader_tests_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) {
        $fail.Add("audio-reader test build failed (exit $LASTEXITCODE)")
    } elseif (-not (Test-Path -LiteralPath $audioExe)) {
        $fail.Add('audio-reader test exe not produced')
    } else {
        & $audioExe (Resolve-Path -LiteralPath $audioFxDir).Path 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $fail.Add("audio-reader test failed (exit $LASTEXITCODE)") }
    }

    # BM1.2 (F-0052): frequency-axis mapping lock — every Hz->bin mapping must invert
    # BinHz (bin spacing = sampleRate/FftLength, not /windowSize) at zeroPad 1/2/4.
    $total++
    $bmExe = Join-Path $BuildDir 'SpectrumCoreBinMappingTests.exe'
    $bmFx = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'
    & (Join-Path $ScriptDir 'build_bin_mapping_tests_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) {
        $fail.Add("bin-mapping test build failed (exit $LASTEXITCODE)")
    } elseif (-not (Test-Path -LiteralPath $bmExe)) {
        $fail.Add('bin-mapping test exe not produced')
    } elseif (-not (Test-Path -LiteralPath $bmFx)) {
        $fail.Add('bin-mapping test fixture missing')
    } else {
        & $bmExe (Resolve-Path -LiteralPath $bmFx).Path 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $fail.Add("bin-mapping tests reported failures (exit $LASTEXITCODE)") }
    }

    # WMM1.1 (F-0138, QA-I115): WAV memory map — mapped samples == WavLoadChannel bit for bit on
    # synthesized PCM16/float32/EXTENSIBLE/odd-chunk/truncated WAVs; one mapping per file; an
    # analysis over the mapped WAV == the one over the decoded copy in every data mode and patch.
    $total++
    $wmExe = Join-Path $BuildDir 'SpectrumCoreWavMapTests.exe'
    $wmFxDir = Join-Path $RepoRoot 'tests/fixtures'
    & (Join-Path $ScriptDir 'build_wav_map_tests_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) {
        $fail.Add("wav-map test build failed (exit $LASTEXITCODE)")
    } elseif (-not (Test-Path -LiteralPath $wmExe)) {
        $fail.Add('wav-map test exe not produced')
    } else {
        & $wmExe (Resolve-Path -LiteralPath $wmFxDir).Path 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $fail.Add("wav-map tests reported failures (exit $LASTEXITCODE)") }
    }

    $status = if ($fail.Count -eq 0) { 'pass' } else { 'fail' }
    return (New-SuiteResult 'unit' $status ($total - $fail.Count) $total $fail $null)
}

# --- contract suite ---------------------------------------------------------
function Read-WorkerLine($proc, [int]$maxSkip = 12) {
    for ($i = 0; $i -le $maxSkip; $i++) {
        $line = $proc.StandardOutput.ReadLine()
        if ($null -eq $line) { return $null }
        $t = $line.Trim()
        if ($t -eq '') { continue }
        try { return ($t | ConvertFrom-Json) } catch { continue }
    }
    return $null
}

function Invoke-WorkerCmd($proc, $obj) {
    $line = ($obj | ConvertTo-Json -Compress -Depth 6)
    $proc.StandardInput.WriteLine($line)
    $proc.StandardInput.Flush()
    return (Read-WorkerLine $proc)
}

function Assert-WorkerResponse($resp, [string]$ctx, [string[]]$keys, $failList) {
    if ($null -eq $resp) { $failList.Add("${ctx}: no/invalid response"); return }
    $okOk = ($resp.PSObject.Properties.Name -contains 'ok') -and ($resp.ok -eq $true)
    if (-not $okOk) {
        $err = if ($resp.PSObject.Properties.Name -contains 'error') { $resp.error } else { '<none>' }
        $failList.Add("${ctx}: ok != true (error=$err)")
    }
    foreach ($k in $keys) {
        if (-not (($resp.PSObject.Properties.Name -contains $k) -and ($null -ne $resp.$k))) {
            $failList.Add("${ctx}: missing key '$k'")
        }
    }
}

# ADC1.1 (F-0180..F-0183, QA-I132): one worker process per batch — a line, then a ping after it. A worker
# that dies takes only its own batch down: writing into its stdin throws, and the shared process of the
# other blocks must not see that. Returns the exit code and the reply lines.
function Invoke-WorkerBatch([string]$exe, [string[]]$lines) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.WorkingDirectory = $ScriptDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $reader = $p.StandardOutput.ReadToEndAsync()
        try {
            foreach ($line in $lines) { $p.StandardInput.Write($line + "`n" + '{"cmd":"ping"}' + "`n") }
            $p.StandardInput.Write('{"cmd":"quit"}' + "`n")
            $p.StandardInput.Close()
        } catch [System.IO.IOException] { }   # the worker is gone: the missing replies say so
        $exited = $p.WaitForExit(60000)
        if (-not $exited) { $p.Kill(); $p.WaitForExit() }
        $replies = @($reader.Result -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
        return [pscustomobject]@{ code = $(if ($exited) { $p.ExitCode } else { 'timeout' }); replies = $replies }
    } finally { $p.Dispose() }
}

# Every line of the batch must have a JSON reply with the expected verdict and a ping after it.
# $cases: name, line, ok; optional outputs (count) and sameAs (index of the case with the same output).
function Test-WorkerBatch([string]$exe, [string]$block, $cases, $failList) {
    $r = Invoke-WorkerBatch $exe @($cases | ForEach-Object { $_.line })
    $parsed = @{}
    $bad = 0
    for ($i = 0; $i -lt $cases.Count; $i++) {
        $c = $cases[$i]; $why = $null; $o = $null; $ping = $null
        if ($r.replies.Count -gt 2 * $i) { try { $o = $r.replies[2 * $i] | ConvertFrom-Json } catch { $why = 'the reply is not JSON' } }
        if ($r.replies.Count -gt 2 * $i + 1) { try { $ping = $r.replies[2 * $i + 1] | ConvertFrom-Json } catch {} }
        if ($null -eq $why) {
            if ($null -eq $o) { $why = "no reply (worker exit $($r.code))" }
            elseif ($o.ok -ne $c.ok) { $why = "ok is $($o.ok), expected $($c.ok)" }
            elseif ((-not $c.ok) -and ([string]$o.error -eq '')) { $why = 'refused without a reason' }
            elseif ($c.ContainsKey('outputs') -and (@($o.output).Count -ne $c.outputs)) { $why = "$(@($o.output).Count) outputs, expected $($c.outputs)" }
            elseif ($c.ContainsKey('sameAs') -and ((@($o.output) -join ' ') -cne (@($parsed[$c.sameAs].output) -join ' '))) { $why = "output [$(@($o.output) -join ' ')], expected [$(@($parsed[$c.sameAs].output) -join ' ')]" }
            elseif (($null -eq $ping) -or ($ping.cmd -ne 'ping')) { $why = "no ping after it (worker exit $($r.code))" }
        }
        $parsed[$i] = $o
        if ($null -ne $why) { $bad++; $failList.Add("$block $($c.name): $why") }
    }
    if ($r.code -ne 0) { $bad++; $failList.Add("$($block): worker exit $($r.code)") }
    return $bad
}

# Returns how many checks ran: one per line and one per worker exit.
function Invoke-WorkerSurvivalBlocks([string]$exe, $blocks, $failList) {
    $checks = 0
    $aux = { param($op, $values, $extra) $o = [ordered]@{ cmd = 'aux-transform'; operation = $op; input = @($values) }; foreach ($k in $extra.Keys) { $o[$k] = $extra[$k] }; ConvertTo-Json $o -Compress }
    $wave = { param($n) @(for ($i = 0; $i -lt $n; $i++) { [math]::Round([math]::Sin($i * 0.7 + 1) * 3, 6) }) }

    # A1 (F-0180): every operation on lengths around the fast paths; MDCT forward takes even inputs only.
    $bad = 0; $ran = 0
    foreach ($op in 'mdct-forward', 'mdct-inverse', 'mdct-inverse-full', 'dct-forward', 'dct-inverse', 'dst-forward', 'dst-inverse') {
        $cases = @(foreach ($n in 7, 8, 9, 15, 16, 17, 64) {
            if (($op -eq 'mdct-forward') -and ($n % 2 -ne 0)) { continue }
            $out = switch ($op) { 'mdct-forward' { $n / 2 } 'mdct-inverse-full' { 2 * $n } default { $n } }
            @{ name = "$op of $n"; line = (& $aux $op (& $wave $n) @{}); ok = $true; outputs = $out }
        })
        $ran += $cases.Count
        $checks += $cases.Count + 1
        $bad += Test-WorkerBatch $exe 'A1' $cases $failList
    }
    if ($bad -eq 0) { Write-Host "  A1: $ran aux-transform requests answered, the worker alive after each" }
    Complete-Block $blocks 'A1'

    # A2 (F-0181, F-0182): logicalLength against the input, the output buffer against its index.
    $four = 1, 2, 3, 4
    $bad = Test-WorkerBatch $exe 'A2' @(
        @{ name = 'logicalLength 5 of 4'; line = (& $aux 'dct-forward' $four @{ logicalLength = 5 }); ok = $false }
        @{ name = 'logicalLength 1000000 of 4'; line = (& $aux 'dct-forward' $four @{ logicalLength = 1000000 }); ok = $false }
        @{ name = 'mdct-forward, 6 samples of 4'; line = (& $aux 'mdct-forward' $four @{ logicalLength = 3 }); ok = $false }
        @{ name = 'strided input too short'; line = (& $aux 'dct-forward' $four @{ logicalLength = 3; inputStrideBytes = 8 }); ok = $false }
        @{ name = 'the first 2 values alone'; line = (& $aux 'dct-forward' @(1, 2) @{}); ok = $true; outputs = 2 }
        @{ name = 'logicalLength 2 of 4'; line = (& $aux 'dct-forward' $four @{ logicalLength = 2 }); ok = $true; outputs = 2; sameAs = 4 }
    ) $failList
    $bad += Test-WorkerBatch $exe 'A2' @(@{ name = 'output buffer over 32 bits'; line = (& $aux 'dct-forward' (@(1) * 65537) @{ outputStrideBytes = 262144 }); ok = $false }) $failList
    $checks += 7 + 2
    if ($bad -eq 0) { Write-Host '  A2: requests that do not fit their input or index are refused, a shorter one takes the first values' }
    Complete-Block $blocks 'A2'

    # J1 (F-0183): nesting is refused before the recursive parser; brackets inside strings do not count.
    $deep = 200000
    $bad = 0
    foreach ($case in @(
        @{ name = 'open brackets'; line = ('[' * $deep); ok = $false }
        @{ name = 'open objects'; line = ('{"a":' * $deep); ok = $false }
        @{ name = 'a nested ignored field'; line = ('{"cmd":"ping","x":' + ('[' * $deep) + (']' * $deep) + '}'); ok = $false }
        @{ name = 'nesting behind an escaped quote'; line = ('{"cmd":"ping","s":"a\"","x":' + ('[' * $deep) + (']' * $deep) + '}'); ok = $false }
        @{ name = 'brackets in a string'; line = ('{"cmd":"ping","s":"\"' + ('[{' * 1000) + '"}'); ok = $true }
        @{ name = 'shallow nesting'; line = '{"cmd":"ping","x":[[1],{"y":[2]}]}'; ok = $true }
    )) { $bad += Test-WorkerBatch $exe 'J1' @($case) $failList; $checks += 2 }
    if ($bad -eq 0) { Write-Host "  J1: $deep levels of JSON are refused, brackets in strings are not counted" }
    Complete-Block $blocks 'J1'

    # L1 (F-0180, ADC-D4): one C runtime in the exe. Two of them mean two heaps, and that may not crash at once.
    $image = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($exe))
    if ($image.IndexOf('api-ms-win-crt-heap', [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        $failList.Add('L1: no UCRT heap import in the worker — the check does not see its imports')
    } elseif ($image.IndexOf('msvcrt.dll', [StringComparison]::OrdinalIgnoreCase) -ge 0) {
        $failList.Add('L1: the worker imports msvcrt.dll next to the UCRT — two C runtimes, two heaps')
    } else {
        Write-Host '  L1: one C runtime in the worker (UCRT)'
    }
    Complete-Block $blocks 'L1'
    return ($checks + 1)
}

function Invoke-ContractSuite {
    Write-Head 'suite: contract'
    $fail = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]
    $total = 0
    # CT-D10: every cross-check block this suite is supposed to run, declared up front.
    # Each block calls Complete-Block once it reaches a verdict; a block that silently stops
    # running (dead reader, commented out, skipped by an early continue) shows up as a
    # declared-but-never-executed failure instead of vanishing into a green "0 of 0".
    $blocks = New-BlockLedger @('S1.3', 'W2a', 'W2b', 'W3', 'W1', 'B1.2', 'B2.2', 'B3.2', 'B4', 'Z2', 'A1', 'A2', 'J1', 'L1')
    $exe = Join-Path $BuildDir 'SpectrumCoreFftwWorkerProbe.exe'
    $workerBuilt = $false
    $fixture = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'

    $total++
    if (-not (Test-Path -LiteralPath $fixture)) {
        $fail.Add("contract fixture missing: $fixture")
        return (New-SuiteResult 'contract' 'fail' 0 $total $fail $null)
    }

    $total++
    $bat = Join-Path $ScriptDir 'build_fftw_worker_probe_x64.bat'
    if (-not (Test-Path -LiteralPath $bat)) {
        $fail.Add("worker build script missing: $bat")
    } else {
        # CBW-D2 (plan contract-bundle-warn, F-0114): build and bundle are two outcomes. The batch file
        # only builds here; the sync into the hosts runs below and its failure (a host's server holding
        # its copy of the exe) is a WARN, never a failed suite — the blocks check build\win64, not a copy.
        $prevSkip = $env:SPECTRUMCORE_SKIP_BUNDLE
        $env:SPECTRUMCORE_SKIP_BUNDLE = '1'
        try {
            & $bat 2>&1 | ForEach-Object { Write-Host $_ }
            $bc = $LASTEXITCODE
        } finally {
            $env:SPECTRUMCORE_SKIP_BUNDLE = $prevSkip
        }
        if ($bc -ne 0) {
            $fail.Add("worker build failed (exit $bc)")
        } else {
            $workerBuilt = $true
            try {
                & (Join-Path $ScriptDir 'bundle-worker.ps1')
            } catch {
                $warnings.Add('WARN bundle sync failed: ' + ($_.Exception.Message -replace '^bundle sync failed for: ', ''))
            }
        }
    }

    if (($fail.Count -eq 0) -and (Test-Path -LiteralPath $exe)) {
        $abs = (Resolve-Path -LiteralPath $fixture).Path
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.WorkingDirectory = $ScriptDir
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.NewLine = "`n"
        try {
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'ping' })) 'ping' @('cmd') $fail

            $open = [ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $abs; window = 2048; hop = 512; channel = 0 }
            $openR = Invoke-WorkerCmd $proc $open
            $total++; Assert-WorkerResponse $openR 'open-analysis' @('sampleRate','frameCount','binCount','windowSize','hopSize','scale','saturation','mode') $fail

            $pq = [ordered]@{ cmd = 'point-query'; analysisId = 'c1'; timeSec = 0.5; frequencyHz = 440.0 }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $pq) 'point-query' @('value','magnitude','normalized','scaled','phase','unwrappedPhase','binHz','frameIndex') $fail

            $aq = [ordered]@{ cmd = 'area-query'; analysisId = 'c1'; timeStartSec = 0.45; timeEndSec = 0.55; freqStartHz = 400.0; freqEndHz = 500.0 }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $aq) 'area-query' @('peakValue','cellCount','peakFreqHz') $fail

            $gt = [ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 10; frameCount = 2; viewBinCount = 16 }
            # CT-D4: the tile payload is binsB64 (SF11.6); 'frames' is gone from the contract (CT-D9).
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $gt) 'get-tile' @('binsB64','emittedFrameCount','binFrequenciesHz','binCount') $fail

            # --- S1.3 cross-check: worker get-tile (raw magnitude, lin/full bins) == one-shot --scale linear frames.
            #     Proves the one-shot and the worker share one compute core (analysis 'c1' is open on the
            #     same fixture/window/hop with default fscale=lin, data=magnitude, range [0,Nyquist]). ---
            $osExe = Join-Path $BuildDir 'SpectrumCore.exe'
            & (Join-Path $CliDir 'build_x64.bat') 2>&1 | ForEach-Object { Write-Host $_ }
            if ($LASTEXITCODE -ne 0) {
                $total++; $fail.Add('crosscheck: one-shot build failed')
            } elseif (-not (Test-Path -LiteralPath $osExe)) {
                $total++; $fail.Add('crosscheck: one-shot exe missing')
            } else {
                $osOut = & $osExe --input $abs --window 2048 --hop 512 --scale linear 2>$null
                $osFrames = @{}
                foreach ($ln in $osOut) {
                    if ($ln -match '"type":"frame"') {
                        $o = $ln | ConvertFrom-Json
                        $osFrames[[int]$o.frameIndex] = $o.bins
                    }
                }
                $osCount = $osFrames.Count
                if ($osCount -lt 1) {
                    $total++; $fail.Add('crosscheck: no one-shot frames parsed')
                } else {
                    foreach ($k in @(0, [int]($osCount / 2), ($osCount - 1))) {
                        $total++
                        $tile = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = $k; frameCount = 1 })
                        $tm = Read-TileMatrix $tile "crosscheck frame ${k}" $fail
                        if ($null -eq $tm) { continue }
                        $wb = $tm.rows[0]
                        $ob = $osFrames[$k]
                        if ($wb.Count -ne $ob.Count) { $fail.Add("crosscheck frame ${k}: bin count $($wb.Count) vs $($ob.Count)"); continue }
                        $maxd = Get-MaxAbsDiff $wb $ob
                        if ($maxd -gt 1e-4) {
                            $fail.Add("crosscheck frame ${k}: worker tile vs one-shot max diff $maxd > 1e-4")
                        } else {
                            Write-Host ("  S1.3 crosscheck frame {0}: worker get-tile == one-shot frame ({1} bins compared, max diff {2:e2})" -f $k, $wb.Count, $maxd)
                        }
                        Complete-Block $blocks 'S1.3'
                    }
                }
            }

            # --- W2 cross-check: time/zoom addressing over the overview pyramid (additive) ---
            $tileF = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 0; frameCount = 8; viewBinCount = 24 })
            $total++
            $mF = Read-TileMatrix $tileF 'W2a: full-res tile' $fail
            if ($null -ne $mF) {
                # Tiles no longer carry per-frame timeSec (SF11.6), so the time axis is derived from
                # the worker's own formula frameTime(i) = (i*hop + window div 2) / sampleRate
                # (SpectrumCoreFftwAnalysis.pas:648) over the parameters the worker itself reported —
                # no hand-written numbers (CT-D3). The formula is cross-checked against the live
                # point-query below before it is used to address tiles.
                $sr  = [double]$openR.sampleRate
                $win = [int]$openR.windowSize
                $hop = [int]$openR.hopSize
                $frameTime = { param([int]$i) ((($i * $hop) + [int][math]::Floor($win / 2)) / $sr) }
                $total++
                $t3  = & $frameTime 3
                $pq3 = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'point-query'; analysisId = 'c1'; timeSec = $t3; frequencyHz = 440.0 })
                if (($null -eq $pq3) -or (-not $pq3.ok)) {
                    $fail.Add('W2a: frame-time formula check: point-query error')
                } elseif ([int]$pq3.frameIndex -ne 3) {
                    $fail.Add("W2a: frame-time formula: point-query at t=$t3 s -> frameIndex $($pq3.frameIndex) != 3")
                } elseif ([math]::Abs([double]$pq3.frameTimeSec - $t3) -gt 1e-6) {
                    $fail.Add("W2a: frame-time formula: worker frameTimeSec $($pq3.frameTimeSec) vs formula $t3 (delta $([math]::Abs([double]$pq3.frameTimeSec - $t3)))")
                } else {
                    Write-Host ("  W2a: frame-time formula (i*{0} + {1})/{2} agrees with the worker (frame 3 -> {3:f6} s, point-query frameIndex 3, delta {4:e2})" -f `
                        $hop, [int][math]::Floor($win / 2), $sr, $t3, [math]::Abs([double]$pq3.frameTimeSec - $t3))
                }
                Complete-Block $blocks 'W2a'
                # (a) zoom 0 addressed by the time range covering frames 0..7 == the frame-range tile.
                $total++
                $tStart = & $frameTime 0; $tEnd = & $frameTime 7
                $tileT = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; timeStartSec = $tStart; timeEndSec = $tEnd; zoom = 0; viewBinCount = 24 })
                $mT = Read-TileMatrix $tileT 'W2a: zoom0-by-time tile' $fail
                if ($null -eq $mT) { }
                elseif ($mT.frameCount -ne 8) {
                    $fail.Add("W2a: zoom0-by-time frame count $($mT.frameCount) != 8")
                } else {
                    $okEq = $true; $maxd = 0.0
                    for ($fi = 0; $fi -lt 8; $fi++) {
                        $d = Get-MaxAbsDiff $mF.rows[$fi] $mT.rows[$fi]
                        if ($d -lt 0) { $okEq = $false; break }
                        if ($d -gt $maxd) { $maxd = $d }
                    }
                    if (-not $okEq) { $fail.Add('W2a: zoom0-by-time bin shape mismatch') }
                    elseif ($maxd -gt 1e-6) { $fail.Add("W2a: zoom0-by-time != frame-range (max diff $maxd)") }
                    else { Write-Host ("  W2a: get-tile by time [{0:f6}..{1:f6}] s @zoom0 == frame-range tile (8 frames x {2} bins, max diff {3:e2})" -f $tStart, $tEnd, $mT.binCount, $maxd) }
                }
                Complete-Block $blocks 'W2a'
                # (b) zoom 1 max-pools adjacent frame pairs -> 4 frames; frame0 == max(full 0, full 1).
                $total++
                $tileZ = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 0; frameCount = 8; zoom = 1; viewBinCount = 24 })
                $mZ = Read-TileMatrix $tileZ 'W2b: zoom1 tile' $fail
                if ($null -eq $mZ) { }
                elseif ($mZ.frameCount -ne 4) { $fail.Add("W2b: zoom1 emittedFrameCount $($mZ.frameCount) != 4") }
                else {
                    $z0 = $mZ.rows[0]; $a0 = $mF.rows[0]; $a1 = $mF.rows[1]; $okPool = $true; $maxPoolD = 0.0
                    for ($bi = 0; $bi -lt $z0.Count; $bi++) {
                        $mx = [math]::Max([double]$a0[$bi], [double]$a1[$bi])
                        $d = [math]::Abs([double]$z0[$bi] - $mx)
                        if ($d -gt $maxPoolD) { $maxPoolD = $d }
                        if ($d -gt 1e-6) { $okPool = $false; break }
                    }
                    if (-not $okPool) { $fail.Add("W2b: zoom1 frame0 != max-pool(full frame0,frame1) (max diff $maxPoolD)") }
                    else { Write-Host ("  W2b: get-tile @zoom1 = max-pool pairs (4 frames; frame0 = max of full 0,1 over {0} bins, max diff {1:e2})" -f $z0.Count, $maxPoolD) }
                }
                Complete-Block $blocks 'W2b'
            }

            # --- W3 cross-check: budgeted whole-tile cache (hit / eviction / correctness) ---
            $reopen = [ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $abs; window = 2048; hop = 512; channel = 0; tileCacheBudgetBytes = 1024 }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $reopen) 'open-analysis' @('frameCount') $fail
            $req0 = [ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 0; frameCount = 4; viewBinCount = 32 }
            $m0 = Invoke-WorkerCmd $proc $req0   # cold: miss
            $h0 = Invoke-WorkerCmd $proc $req0   # warm: same key -> hit
            $total++
            if (($null -eq $m0) -or ($null -eq $h0) -or ($m0.tileCacheHit) -or (-not $h0.tileCacheHit)) {
                $fail.Add("W3: expected miss-then-hit (hit0=$($m0.tileCacheHit), hit1=$($h0.tileCacheHit))")
            } else { Write-Host '  W3: repeat get-tile -> tileCacheHit true' }
            Complete-Block $blocks 'W3'
            $mRef0 = Read-TileMatrix $h0 'W3: warm tile' $fail
            # churn distinct ranges to force evictions under the 1024-byte budget (512 B/tile)
            foreach ($fs in 8, 16, 24, 32, 40) { [void](Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = $fs; frameCount = 4; viewBinCount = 32 })) }
            $afterChurn = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 40; frameCount = 4; viewBinCount = 32 })
            $total++
            if (($null -eq $afterChurn) -or ([int]$afterChurn.tileCacheEvictions -le 0) -or ([int64]$afterChurn.tileCacheBytes -gt 1024)) {
                $fail.Add("W3: budget not enforced (evictions=$($afterChurn.tileCacheEvictions), bytes=$($afterChurn.tileCacheBytes), budget=1024)")
            } else { Write-Host ("  W3: budget enforced (evictions={0}, bytes={1} <= 1024)" -f $afterChurn.tileCacheEvictions, $afterChurn.tileCacheBytes) }
            Complete-Block $blocks 'W3'
            # frameStart 0 was evicted -> recomputed (miss) and bit-identical to the original
            $re0 = Invoke-WorkerCmd $proc $req0
            $total++
            if (($null -eq $re0) -or ($re0.tileCacheHit)) {
                $fail.Add("W3: evicted tile expected miss (hit=$($re0.tileCacheHit))")
            } else {
                $mRe0 = Read-TileMatrix $re0 'W3: recomputed tile' $fail
                if (($null -eq $mRef0) -or ($null -eq $mRe0)) { }
                elseif (($mRe0.frameCount -ne $mRef0.frameCount) -or ($mRe0.binCount -ne $mRef0.binCount)) {
                    $fail.Add("W3: recomputed tile shape $($mRe0.frameCount)x$($mRe0.binCount) != original $($mRef0.frameCount)x$($mRef0.binCount)")
                } else {
                    $maxd = Get-MaxAbsDiff $mRef0.flat $mRe0.flat
                    if ($maxd -lt 0) { $fail.Add('W3: recomputed tile shape mismatch') }
                    elseif ($maxd -gt 1e-6) { $fail.Add("W3: recomputed evicted tile != original (max diff $maxd)") }
                    else { Write-Host ("  W3: evicted tile recomputed identically ({0} frames x {1} bins compared, max diff {2:e2})" -f $mRe0.frameCount, $mRe0.binCount, $maxd) }
                }
            }
            Complete-Block $blocks 'W3'

            # --- W1 cross-check: worker export-matrix blob == one-shot --format binary --scale linear ---
            $osBase = Join-Path ([System.IO.Path]::GetTempPath()) ('sc_w1_os_' + [guid]::NewGuid().ToString('N'))
            $wkBase = Join-Path ([System.IO.Path]::GetTempPath()) ('sc_w1_wk_' + [guid]::NewGuid().ToString('N'))
            $total++
            & $osExe --input $abs --window 2048 --hop 512 --scale linear --format binary --out $osBase 2>$null | Out-Null
            if (-not (Test-Path -LiteralPath "$osBase.json")) { $fail.Add('W1: one-shot binary manifest missing') }
            else {
                $osSha = (Get-Content -Raw -LiteralPath "$osBase.json" | ConvertFrom-Json).sha256
                $ex = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'export-matrix'; analysisId = 'c1'; out = $wkBase })
                if (($null -eq $ex) -or (-not $ex.ok)) { $fail.Add('W1: export-matrix error') }
                elseif (-not (Test-Path -LiteralPath "$wkBase.bin")) { $fail.Add('W1: worker blob not written') }
                elseif ($ex.sha256 -ne $osSha) { $fail.Add("W1: sha256 mismatch worker=$($ex.sha256) one-shot=$osSha") }
                else { Write-Host ("  W1: export-matrix blob == one-shot binary (sha256 {0}..., {1} frames x {2} bins)" -f $ex.sha256.Substring(0, 12), $ex.frames, $ex.bins) }
            }
            Complete-Block $blocks 'W1'
            foreach ($p in "$osBase.bin", "$osBase.json", "$wkBase.bin", "$wkBase.json") { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue } }

            # --- B1.2 cross-check: worker honours Audacity fscale=mel (NumberScale map) ---
            $reMel = [ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $abs; window = 2048; hop = 512; channel = 0; fscale = 'mel'; startHz = 100; stopHz = 10000 }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $reMel) 'open-analysis' @('frameCount') $fail
            $tMel = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 0; frameCount = 1; viewBinCount = 33 })
            $total++
            if (($null -eq $tMel) -or (-not $tMel.ok)) { $fail.Add('B1.2: mel get-tile error') }
            else {
                $bf = @($tMel.binFrequenciesHz); $mono = $true
                for ($i = 1; $i -lt $bf.Count; $i++) { if ([double]$bf[$i] -le [double]$bf[$i - 1]) { $mono = $false; break } }
                $first = [double]$bf[0]; $last = [double]$bf[$bf.Count - 1]; $mid = [double]$bf[[int](($bf.Count - 1) / 2)]
                $linMid = ($first + $last) / 2.0
                if (-not $mono) { $fail.Add('B1.2: mel binFrequenciesHz not monotone') }
                elseif (($first -lt 95) -or ($first -gt 105)) { $fail.Add("B1.2: mel first bin $first not ~100") }
                elseif (($last -lt 9950) -or ($last -gt 10000)) { $fail.Add("B1.2: mel last bin $last not ~10000") }
                elseif ($mid -ge $linMid) { $fail.Add("B1.2: mel mid $mid not below linear mid $linMid") }
                else { Write-Host ("  B1.2: worker fscale=mel binFrequenciesHz monotone; mid {0:n0} Hz < linear mid {1:n0} Hz" -f $mid, $linMid) }
            }
            Complete-Block $blocks 'B1.2'

            # --- B2.2 cross-check: worker data=pitch (EAC) flows end-to-end ---
            $rePitch = [ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $abs; window = 2048; hop = 512; channel = 0; data = 'pitch' }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $rePitch) 'open-analysis' @('frameCount') $fail
            $tPitch = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'c1'; frameStart = 0; frameCount = 1; viewBinCount = 64 })
            $total++
            $mPitch = Read-TileMatrix $tPitch 'B2.2: pitch tile' $fail
            if ($null -ne $mPitch) {
                $pb = $mPitch.rows[0]; $pmax = -1e30; $psum = 0.0
                foreach ($v in $pb) { $dv = [double]$v; if ($dv -gt $pmax) { $pmax = $dv }; $psum += $dv }
                $pmean = $psum / $pb.Count
                if ($pmax -le 0.0) { $fail.Add('B2.2: pitch tile all-zero') }
                elseif ($pmax -lt (5.0 * $pmean)) { $fail.Add("B2.2: pitch tile no dominant peak (max $pmax, mean $pmean)") }
                else { Write-Host ("  B2.2: worker data=pitch EAC tile has a dominant peak over {0} bins (max {1:n3} >> mean {2:n3})" -f $pb.Count, $pmax, $pmean) }
            }
            Complete-Block $blocks 'B2.2'

            # --- B3.2 cross-check: worker zero-padding factor doubles FFT/bin resolution ---
            $reZp = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $abs; window = 2048; hop = 512; channel = 0; zeroPaddingFactor = 2 })
            $total++; Assert-WorkerResponse $reZp 'open-analysis' @('binCount', 'fftLength', 'zeroPaddingFactor') $fail
            $total++
            if (($null -eq $reZp) -or (-not $reZp.ok)) { $fail.Add('B3.2: zero-padding open error') }
            elseif ([int]$reZp.fftLength -ne 4096) { $fail.Add("B3.2: fftLength $($reZp.fftLength) != 4096 (window 2048 x pad 2)") }
            elseif ([int]$reZp.binCount -ne 2049) { $fail.Add("B3.2: binCount $($reZp.binCount) != 2049 (= 2N-1)") }
            else { Write-Host ("  B3.2: worker zeroPaddingFactor=2 -> fftLength {0}, binCount {1}" -f $reZp.fftLength, $reZp.binCount) }
            Complete-Block $blocks 'B3.2'

            # --- Z2 cross-check (F-0057): the WORKER TILE PATH at zeroPaddingFactor=2 ---
            #     B3.2 above only reads back metadata, and the one zero-padded value lock in the
            #     matrix (golden sine440-oneshot-zpad2-peak) is target=oneshot: until this block
            #     the tile path had no value lock at zpad>1 at all, which is why an axis defect
            #     of the F-0052 class could live in it. Every other live tile check runs at
            #     zpad=1, where fftLength == windowSize and dividing by the wrong one has no
            #     effect at all.
            $z2Open = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'open-analysis'; analysisId = 'z2'; input = $abs; window = 2048; hop = 512; channel = 0; zeroPaddingFactor = 2 })
            $total++; Assert-WorkerResponse $z2Open 'Z2 open-analysis' @('sampleRate', 'fftLength', 'binCount', 'frameCount') $fail
            if (($null -ne $z2Open) -and ($z2Open.ok -eq $true)) {
                $z2Sr    = [double]$z2Open.sampleRate
                $z2Fft   = [int]$z2Open.fftLength
                $z2Bins  = [int]$z2Open.binCount
                $z2Nyq   = $z2Sr / 2.0
                $z2Space = $z2Sr / $z2Fft          # Hz per bin AT THIS fftLength (not windowSize)
                # Acceptance numbers are derived, never written by hand: the axis is carried as
                # float32, so allow two mantissa steps at the top of the band; the tone may sit
                # anywhere inside its own bin, so allow one bin spacing around 440 Hz.
                $z2AxisTol = 2.0 * [math]::Pow(2, -23) * $z2Nyq
                $z2ToneTol = $z2Space

                # (a) the frequency axis is the zero-padded one: bin i == i * sampleRate / fftLength.
                #     Dividing by windowSize instead stretches it by exactly zeroPaddingFactor.
                $total++
                $z2Tile = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'z2'; frameStart = 0; frameCount = 1 })
                $mZ2 = Read-TileMatrix $z2Tile 'Z2: zpad2 tile' $fail
                if ($null -ne $mZ2) {
                    $z2Freqs = @($z2Tile.binFrequenciesHz)
                    if ($mZ2.binCount -ne $z2Bins) {
                        $fail.Add("Z2: tile binCount $($mZ2.binCount) != analysis binCount $z2Bins (the default view must carry the full zero-padded axis)")
                    } elseif ($z2Freqs.Count -ne $z2Bins) {
                        $fail.Add("Z2: binFrequenciesHz $($z2Freqs.Count) != $z2Bins")
                    } else {
                        $z2MaxAxis = 0.0; $z2WorstBin = -1
                        for ($i = 0; $i -lt $z2Bins; $i++) {
                            $d = [math]::Abs([double]$z2Freqs[$i] - ($i * $z2Space))
                            if ($d -gt $z2MaxAxis) { $z2MaxAxis = $d; $z2WorstBin = $i }
                        }
                        if ($z2MaxAxis -gt $z2AxisTol) {
                            $fail.Add("Z2: tile axis != i*sampleRate/fftLength (worst bin $z2WorstBin : $($z2Freqs[$z2WorstBin]) vs $($z2WorstBin * $z2Space) Hz, delta $z2MaxAxis > tol $z2AxisTol)")
                        } else {
                            Write-Host ("  Z2: zpad2 tile axis == i*{0}/{1} = {2:f6} Hz/bin over {3} bins (worst delta {4:e2} Hz <= tol {5:e2})" -f `
                                $z2Sr, $z2Fft, $z2Space, $z2Bins, $z2MaxAxis, $z2AxisTol)
                        }
                    }
                }

                # (b) the 440 Hz tone peaks at its own frequency ON THE TILE PATH (the golden
                #     BM3.2 sine440-oneshot-zpad2-peak proves this for the one-shot only).
                $total++
                $z2Mid = [int]([int]$z2Open.frameCount / 2)
                $z2TileM = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'z2'; frameStart = $z2Mid; frameCount = 1 })
                $mZ2M = Read-TileMatrix $z2TileM 'Z2: zpad2 tone tile' $fail
                if ($null -ne $mZ2M) {
                    $z2Row = $mZ2M.rows[0]; $z2FreqsM = @($z2TileM.binFrequenciesHz)
                    $z2Peak = 0
                    for ($i = 1; $i -lt $z2Row.Count; $i++) { if ([double]$z2Row[$i] -gt [double]$z2Row[$z2Peak]) { $z2Peak = $i } }
                    $z2PeakHz = [double]$z2FreqsM[$z2Peak]
                    $z2Off = [math]::Abs($z2PeakHz - 440.0)
                    if ($z2Off -gt $z2ToneTol) {
                        $fail.Add("Z2: zpad2 tile tone peak bin $z2Peak = $z2PeakHz Hz, off 440 by $z2Off > one bin ($z2ToneTol Hz)")
                    } else {
                        Write-Host ("  Z2: zpad2 tile tone peaks at bin {0} = {1:f3} Hz (off 440 by {2:f3} Hz <= one bin {3:f3} Hz)" -f `
                            $z2Peak, $z2PeakHz, $z2Off, $z2ToneTol)
                    }
                }

                # (c) tile values == one-shot --zero-padding 2 values, frame by frame.
                $total++
                $z2Os = & $osExe --input $abs --window 2048 --hop 512 --scale linear --zero-padding 2 2>$null
                $z2OsFrames = @{}
                foreach ($ln in $z2Os) {
                    if ($ln -match '"type":"frame"') {
                        $o = $ln | ConvertFrom-Json
                        $z2OsFrames[[int]$o.frameIndex] = $o.bins
                    }
                }
                if ($z2OsFrames.Count -lt 1) {
                    $fail.Add('Z2: no one-shot --zero-padding 2 frames parsed')
                } else {
                    $z2Cmp = 0; $z2MaxD = 0.0
                    foreach ($k in @(0, [int]($z2OsFrames.Count / 2), ($z2OsFrames.Count - 1))) {
                        $t = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = 'z2'; frameStart = $k; frameCount = 1 })
                        $m = Read-TileMatrix $t "Z2: zpad2 frame ${k}" $fail
                        if ($null -eq $m) { continue }
                        $ob = @($z2OsFrames[$k])
                        $d = Get-MaxAbsDiff $m.rows[0] $ob
                        if ($d -lt 0) { $fail.Add("Z2 frame ${k}: bin count $($m.binCount) vs one-shot $($ob.Count)"); continue }
                        $z2Cmp += $m.binCount
                        if ($d -gt $z2MaxD) { $z2MaxD = $d }
                    }
                    if ($z2Cmp -eq 0) {
                        $fail.Add('Z2: no zpad2 frame was compared against the one-shot')
                    } elseif ($z2MaxD -gt 1e-4) {
                        $fail.Add("Z2: worker tile vs one-shot --zero-padding 2 max diff $z2MaxD > 1e-4")
                    } else {
                        Write-Host ("  Z2: zpad2 worker tiles == one-shot --zero-padding 2 (3 frames, {0} bins compared, max diff {1:e2})" -f $z2Cmp, $z2MaxD)
                    }
                }
                Complete-Block $blocks 'Z2'
                $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'close-analysis'; analysisId = 'z2' })) 'Z2 close-analysis' @('analysisId') $fail
            }

            # --- B4 (WA3.1): non-WAV input formats decode in the worker (flac/mp3/opus) ---
            foreach ($fmt in @(@{ ext = 'flac' }, @{ ext = 'mp3' }, @{ ext = 'opus' })) {
                $ffile = Join-Path $RepoRoot ('tests/fixtures/sine440_1s_mono_44k.' + $fmt.ext)
                $total++
                if (-not (Test-Path -LiteralPath $ffile)) { $fail.Add("B4 $($fmt.ext): fixture missing"); continue }
                $fabs = (Resolve-Path -LiteralPath $ffile).Path
                $ofmt = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'open-analysis'; analysisId = 'c1'; input = $fabs; window = 2048; hop = 512; channel = 0 })
                $total++; Assert-WorkerResponse $ofmt ("open-" + $fmt.ext) @('sampleRate', 'frameCount', 'binCount') $fail
                $total++
                $aqf = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'area-query'; analysisId = 'c1'; timeStartSec = 0.4; timeEndSec = 0.6; freqStartHz = 380.0; freqEndHz = 520.0 })
                if (($null -ne $ofmt) -and ($ofmt.ok -eq $true) -and ([int]$ofmt.frameCount -gt 0) -and ($null -ne $aqf) -and ($aqf.ok -eq $true) -and ([math]::Abs([double]$aqf.peakFreqHz - 440.0) -le 25.0)) {
                    Write-Host ("  B4 {0}: open ok (rate {1}, {2} frames); 440 Hz tone peak {3:N1} Hz" -f $fmt.ext, $ofmt.sampleRate, $ofmt.frameCount, [double]$aqf.peakFreqHz)
                } else {
                    $pk = if ($null -ne $aqf) { $aqf.peakFreqHz } else { '<none>' }
                    $fail.Add("B4 $($fmt.ext): tone peak $pk not ~440 or open failed")
                }
                Complete-Block $blocks 'B4'
            }

            $cl = [ordered]@{ cmd = 'close-analysis'; analysisId = 'c1' }
            $total++; Assert-WorkerResponse (Invoke-WorkerCmd $proc $cl) 'close-analysis' @('analysisId') $fail

            [void](Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'quit' }))
        } finally {
            try { if (-not $proc.HasExited) { [void]$proc.WaitForExit(3000) } } catch {}
            try { if (-not $proc.HasExited) { $proc.Kill() } } catch {}
        }
    } elseif ($fail.Count -eq 0) {
        $fail.Add("worker exe not found after build: $exe")
    }

    # These have worker processes of their own and run whatever the blocks above said.
    if ($workerBuilt -and (Test-Path -LiteralPath $exe)) {
        $total += Invoke-WorkerSurvivalBlocks $exe $blocks $fail
    }

    # CT-D10: the declared blocks must match the executed ones, or the suite is not green —
    # otherwise a suite that ran nothing still reports pass ($status looks only at failures).
    $total++; Assert-BlocksExecuted $blocks $fail

    $status = if ($fail.Count -eq 0) { 'pass' } else { 'fail' }
    return (New-SuiteResult 'contract' $status ($total - $fail.Count) $total $fail ([pscustomobject]@{ warnings = @($warnings) }))
}

# --- golden suite -----------------------------------------------------------
function Compare-JsonValue($exp, $act, [double]$absTol, [double]$relTol, [string]$path, $diffs) {
    $expNum = ($exp -is [double]) -or ($exp -is [int]) -or ($exp -is [long]) -or ($exp -is [decimal]) -or ($exp -is [single])
    $actNum = ($act -is [double]) -or ($act -is [int]) -or ($act -is [long]) -or ($act -is [decimal]) -or ($act -is [single])
    if ($expNum -and $actNum) {
        $e = [double]$exp; $a = [double]$act
        $d = [math]::Abs($e - $a)
        $denom = [math]::Max([math]::Abs($e), [math]::Abs($a))
        if (($d -gt $absTol) -and (($denom -eq 0) -or (($d / $denom) -gt $relTol))) {
            $diffs.Add("$path : $e vs $a (delta $d)")
        }
        return
    }
    if (($exp -is [bool]) -or ($act -is [bool]) -or ($exp -is [string]) -or ($act -is [string])) {
        if ("$exp" -ne "$act") { $diffs.Add("$path : '$exp' vs '$act'") }
        return
    }
    if (($exp -is [System.Array]) -or ($act -is [System.Array])) {
        $ea = @($exp); $aa = @($act)
        if ($ea.Count -ne $aa.Count) { $diffs.Add("$path : array len $($ea.Count) vs $($aa.Count)"); return }
        for ($i = 0; $i -lt $ea.Count; $i++) { Compare-JsonValue $ea[$i] $aa[$i] $absTol $relTol "${path}[$i]" $diffs }
        return
    }
    if (($exp -is [psobject]) -and ($act -is [psobject])) {
        $names = @($exp.PSObject.Properties.Name)
        $anames = @($act.PSObject.Properties.Name)
        foreach ($n in $names) {
            # inputFile is an absolute path (location/OS-dependent metadata, not spectral
            # data) -> ignore so goldens stay portable across moves/machines/OSes.
            if ($n -eq 'inputFile') { continue }
            if ($anames -contains $n) { Compare-JsonValue $exp.$n $act.$n $absTol $relTol "$path.$n" $diffs }
            else { $diffs.Add("$path.$n : missing in actual") }
        }
        return
    }
    if ("$exp" -ne "$act") { $diffs.Add("$path : '$exp' vs '$act'") }
}

function Compare-Jsonl([string]$expText, [string]$actText, [double]$absTol, [double]$relTol, $diffs) {
    $eLines = @($expText -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $aLines = @($actText -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    if ($eLines.Count -ne $aLines.Count) { $diffs.Add("line count $($eLines.Count) vs $($aLines.Count)"); return }
    for ($i = 0; $i -lt $eLines.Count; $i++) {
        $e = $null; $a = $null
        try { $e = $eLines[$i] | ConvertFrom-Json } catch { $diffs.Add("line $i expected not JSON"); continue }
        try { $a = $aLines[$i] | ConvertFrom-Json } catch { $diffs.Add("line $i actual not JSON"); continue }
        Compare-JsonValue $e $a $absTol $relTol "L$i" $diffs
    }
}

function Invoke-GoldenSuite([bool]$Update) {
    Write-Head 'suite: golden'
    $fail = New-Object System.Collections.Generic.List[string]
    $total = 0
    $matrixPath = Join-Path $SpecDir 'parity-matrix.json'
    $tolPath = Join-Path $SpecDir 'parity-tolerances.json'
    $extra = [pscustomobject]@{ compared = 0; skipped = 0; updated = 0 }

    if (-not (Test-Path -LiteralPath $matrixPath)) {
        $fail.Add("parity matrix missing: $matrixPath")
        return (New-SuiteResult 'golden' 'fail' 0 1 $fail $extra)
    }
    $matrix = Get-Content -Raw -LiteralPath $matrixPath | ConvertFrom-Json
    $tol = if (Test-Path -LiteralPath $tolPath) { Get-Content -Raw -LiteralPath $tolPath | ConvertFrom-Json } else { $null }
    $cases = @($matrix.cases)
    if ($cases.Count -eq 0) {
        Write-Info 'no cases in matrix; nothing to do'
        return (New-SuiteResult 'golden' 'pass' 0 0 $fail $extra)
    }

    $oneShot = Join-Path $BuildDir 'SpectrumCore.exe'
    $anyGolden = @($cases | Where-Object { Test-Path -LiteralPath (Join-Path $RepoRoot (Join-Path $matrix.goldenDir $_.golden)) }).Count -gt 0
    if ($Update -or $anyGolden) {
        $total++
        $bat = Join-Path $CliDir 'build_x64.bat'
        & $bat 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { $fail.Add("one-shot build failed (exit $LASTEXITCODE)") }
    }

    foreach ($c in $cases) {
        $fixture = Join-Path $RepoRoot (Join-Path $matrix.fixturesDir $c.fixture)
        $goldenPath = Join-Path $RepoRoot (Join-Path $matrix.goldenDir $c.golden)
        if (-not (Test-Path -LiteralPath $fixture)) { $fail.Add("$($c.id): fixture missing $fixture"); continue }

        $goldenExists = Test-Path -LiteralPath $goldenPath
        if (-not $Update -and -not $goldenExists) {
            Write-Info ("  SKIP {0} (no golden; run -UpdateGolden to create)" -f $c.id)
            $extra.skipped++
            continue
        }
        if (-not (Test-Path -LiteralPath $oneShot)) { $fail.Add("$($c.id): one-shot exe unavailable"); continue }

        $tolProfile = if ($c.PSObject.Properties.Name -contains 'toleranceProfile') { $c.toleranceProfile } else { '' }
        $absTol = if ($tol) { $tol.default.abs } else { 1e-6 }
        $relTol = if ($tol) { $tol.default.rel } else { 1e-4 }
        if ($tol -and $tolProfile -and ($tol.profiles.PSObject.Properties.Name -contains $tolProfile)) {
            $absTol = $tol.profiles.$tolProfile.abs
            $relTol = $tol.profiles.$tolProfile.rel
        }
        $target = if ($c.PSObject.Properties.Name -contains 'target') { $c.target } else { 'oneshot' }

        if ($target -eq 'binary') {
            New-Item -Force -ItemType Directory -Path $ResultsDir | Out-Null
            $tmpBase = Join-Path $ResultsDir ("mtx_" + $c.id)
            $cliArgs = @('--input', (Resolve-Path -LiteralPath $fixture).Path) + @($c.args) + @('--format', 'binary', '--out', $tmpBase)
            & $oneShot @cliArgs 2>$null | Out-Null
            $manifestPath = "$tmpBase.json"
            if (-not (Test-Path -LiteralPath $manifestPath)) { $fail.Add("$($c.id): manifest not produced"); continue }
            if ($Update) {
                New-Item -Force -ItemType Directory -Path (Split-Path -Parent $goldenPath) | Out-Null
                Copy-Item -LiteralPath $manifestPath -Destination $goldenPath -Force
                Write-Info ("  UPDATED {0} -> {1}" -f $c.id, $c.golden); $extra.updated++; continue
            }
            $total++
            $goldObj = Get-Content -Raw -LiteralPath $goldenPath | ConvertFrom-Json
            $actObj = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
            $diffs = New-Object System.Collections.Generic.List[string]
            Compare-JsonValue $goldObj $actObj $absTol $relTol 'manifest' $diffs
            if ($diffs.Count -gt 0) {
                $fail.Add("$($c.id): $($diffs.Count) manifest diffs (first: $($diffs[0]))")
            } else {
                Write-Info ("  PASS {0} (manifest + sha256)" -f $c.id); $extra.compared++
            }
            continue
        }

        if ($target -ne 'oneshot') { $fail.Add("$($c.id): unsupported target '$target'"); continue }

        $cliArgs = @('--input', (Resolve-Path -LiteralPath $fixture).Path) + @($c.args)
        $out = & $oneShot @cliArgs 2>$null
        $outText = (@($out) -join [Environment]::NewLine)

        if ($Update) {
            New-Item -Force -ItemType Directory -Path (Split-Path -Parent $goldenPath) | Out-Null
            Set-Content -LiteralPath $goldenPath -Value $outText -Encoding UTF8
            Write-Info ("  UPDATED {0} -> {1}" -f $c.id, $c.golden)
            $extra.updated++
            continue
        }

        $total++
        $expText = Get-Content -Raw -LiteralPath $goldenPath
        $diffs = New-Object System.Collections.Generic.List[string]
        Compare-Jsonl $expText $outText $absTol $relTol $diffs
        if ($diffs.Count -gt 0) {
            $fail.Add("$($c.id): $($diffs.Count) diffs (first: $($diffs[0]))")
        } else {
            Write-Info ("  PASS {0}" -f $c.id)
            $extra.compared++
        }
    }

    # --- S3.2: JSONL <-> binary equivalence (same config, one projection path) ---
    if (($matrix.PSObject.Properties.Name -contains 'equivalence') -and (Test-Path -LiteralPath $oneShot)) {
        $eq = $matrix.equivalence
        $eqArgs = @($eq.args)
        foreach ($fx in @($eq.fixtures)) {
            $total++
            $fpath = Join-Path $RepoRoot (Join-Path $matrix.fixturesDir $fx)
            if (-not (Test-Path -LiteralPath $fpath)) { $fail.Add("equiv ${fx}: fixture missing"); continue }
            $abs = (Resolve-Path -LiteralPath $fpath).Path

            $jl = & $oneShot @(@('--input', $abs) + $eqArgs) 2>$null
            $jframes = New-Object System.Collections.Generic.List[object]
            foreach ($ln in $jl) {
                if ($ln -match '"type":"frame"') { $jframes.Add(($ln | ConvertFrom-Json).bins) }
            }

            New-Item -Force -ItemType Directory -Path $ResultsDir | Out-Null
            $tb = Join-Path $ResultsDir ('equiv_' + [System.IO.Path]::GetFileNameWithoutExtension($fx))
            & $oneShot @(@('--input', $abs) + $eqArgs + @('--format', 'binary', '--out', $tb)) 2>$null | Out-Null
            if (-not (Test-Path -LiteralPath "$tb.json")) { $fail.Add("equiv ${fx}: binary manifest not produced"); continue }
            $man = Get-Content -Raw -LiteralPath "$tb.json" | ConvertFrom-Json
            $bytes = [System.IO.File]::ReadAllBytes("$tb.bin")
            $bins = [int]$man.bins; $frames = [int]$man.frames

            if ($jframes.Count -ne $frames) { $fail.Add("equiv ${fx}: frame count jsonl $($jframes.Count) vs binary $frames"); continue }
            $maxd = 0.0
            for ($f = 0; $f -lt $frames; $f++) {
                $jb = $jframes[$f]
                for ($b = 0; $b -lt $bins; $b++) {
                    $bv = [System.BitConverter]::ToSingle($bytes, (($f * $bins) + $b) * 4)
                    $d = [math]::Abs([double]$jb[$b] - [double]$bv)
                    if ($d -gt $maxd) { $maxd = $d }
                }
            }
            if ($maxd -gt 1e-5) {
                $fail.Add("equiv ${fx}: max jsonl/binary diff $maxd > 1e-5")
            } else {
                Write-Info ("  EQUIV {0}: jsonl == binary (max diff {1:e2})" -f $fx, $maxd)
                $extra.compared++
            }
        }
    }

    $status = if ($fail.Count -eq 0) { 'pass' } else { 'fail' }
    return (New-SuiteResult 'golden' $status ($total - $fail.Count) $total $fail $extra)
}

# --- structural suite (non-blocking) ----------------------------------------
function Invoke-StructuralSuite {
    Write-Head 'suite: structural'
    $fail = New-Object System.Collections.Generic.List[string]
    $total = 0
    $oneShot = Join-Path $BuildDir 'SpectrumCore.exe'
    $fx = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'

    if (-not (Test-Path -LiteralPath $oneShot)) {
        $bat = Join-Path $CliDir 'build_x64.bat'
        & $bat 2>&1 | ForEach-Object { Write-Host $_ }
    }

    if ((Test-Path -LiteralPath $oneShot) -and (Test-Path -LiteralPath $fx)) {
        $total++
        New-Item -Force -ItemType Directory -Path $ResultsDir | Out-Null
        $tb = Join-Path $ResultsDir 'raster_sine440'
        & $oneShot --input (Resolve-Path -LiteralPath $fx).Path --window 512 --hop 512 --start 200 --stop 4000 --scale db --emit-raster --out $tb 2>$null | Out-Null
        $bmp = "$tb.bmp"
        if (-not (Test-Path -LiteralPath $bmp)) {
            $fail.Add('raster smoke: bmp not produced')
        } else {
            $bytes = [System.IO.File]::ReadAllBytes($bmp)
            $magicOk = ($bytes.Length -gt 54) -and ($bytes[0] -eq 0x42) -and ($bytes[1] -eq 0x4D)
            $w = [System.BitConverter]::ToInt32($bytes, 18)
            $h = [System.BitConverter]::ToInt32($bytes, 22)
            if (-not $magicOk) { $fail.Add('raster smoke: bad BMP magic') }
            elseif (($w -le 0) -or ($h -le 0)) { $fail.Add("raster smoke: bad dims ${w}x${h}") }
            else { Write-Info ("  raster smoke: sine440 --emit-raster BMP {0}x{1} OK" -f $w, $h) }
        }
    } else {
        Write-Info '(raster smoke skipped: one-shot or fixture unavailable)'
    }

    # S4.1: streaming memory probe -- process a multi-minute fixture with the
    # streaming path alone (bounded O(window+bins) regardless of duration).
    $streamExe = Join-Path $BuildDir 'SpectrumCoreStreamTests.exe'
    $ffmpeg = Join-Path $RepoRoot 'lib/build/ffmpeg-win64/install/bin/ffmpeg.exe'
    if ((Test-Path -LiteralPath $streamExe) -and (Test-Path -LiteralPath $ffmpeg)) {
        $longDir = Join-Path $RepoRoot 'build/tmp'
        New-Item -Force -ItemType Directory -Path $longDir | Out-Null
        $longWav = Join-Path $longDir 'longfix_120s.wav'
        if (-not (Test-Path -LiteralPath $longWav)) {
            & $ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=120' -ar 44100 -ac 1 -c:a pcm_s16le $longWav 2>$null | Out-Null
        }
        if (Test-Path -LiteralPath $longWav) {
            $total++
            & $streamExe $longWav 'streamonly' 2>&1 | ForEach-Object { Write-Host "  $_" }
            if ($LASTEXITCODE -ne 0) { $fail.Add('streaming memory probe: non-zero exit on 120s fixture') }
        }
    } else {
        Write-Info '(streaming memory probe skipped: stream test exe or ffmpeg unavailable)'
    }
    # S5.2: dominant-peak structural check -- the canonical output must land on the
    # physically-expected peak frequency (the same feature ffmpeg/Audacity show),
    # within the finalized structural tolerance.
    $pkTol = 25.0
    $tolPath2 = Join-Path $SpecDir 'parity-tolerances.json'
    if (Test-Path -LiteralPath $tolPath2) {
        $tj = Get-Content -Raw -LiteralPath $tolPath2 | ConvertFrom-Json
        if (($tj.PSObject.Properties.Name -contains 'structural') -and
            ($tj.structural.PSObject.Properties.Name -contains 'peakFreqHzTol')) {
            $pkTol = [double]$tj.structural.peakFreqHzTol
        }
    }
    if (Test-Path -LiteralPath $oneShot) {
        $sfx = Join-Path $RepoRoot 'tests/fixtures/sine440_1s_mono_44k.wav'
        if (Test-Path -LiteralPath $sfx) {
            $total++
            $o = & $oneShot --input (Resolve-Path -LiteralPath $sfx).Path --window 2048 --hop 1024 --scale linear 2>$null
            $frames = New-Object System.Collections.Generic.List[object]
            foreach ($ln in $o) { if ($ln -match '"type":"frame"') { $frames.Add(($ln | ConvertFrom-Json).bins) } }
            if ($frames.Count -eq 0) { $fail.Add('structural peak: no frames (sine440)') }
            else {
                $mid = $frames[[int]($frames.Count / 2)]
                $pi = 0; $pv = [double]$mid[0]
                for ($i = 1; $i -lt $mid.Count; $i++) { if ([double]$mid[$i] -gt $pv) { $pv = [double]$mid[$i]; $pi = $i } }
                $pf = $pi * 44100.0 / 2048.0
                if ([math]::Abs($pf - 440.0) -gt $pkTol) { $fail.Add("structural peak: sine440 dominant $pf Hz != 440 (tol $pkTol)") }
                else { Write-Info ("  structural peak: sine440 dominant {0:n1} Hz ~= 440 Hz (tol {1})" -f $pf, $pkTol) }
            }
        }
        $mfx = Join-Path $RepoRoot 'tests/fixtures/multitone_440_880_1760_2s.wav'
        if (Test-Path -LiteralPath $mfx) {
            $total++
            $o = & $oneShot --input (Resolve-Path -LiteralPath $mfx).Path --window 2048 --hop 1024 --scale linear 2>$null
            $frames = New-Object System.Collections.Generic.List[object]
            foreach ($ln in $o) { if ($ln -match '"type":"frame"') { $frames.Add(($ln | ConvertFrom-Json).bins) } }
            if ($frames.Count -eq 0) { $fail.Add('structural peak: no frames (multitone)') }
            else {
                $mid = $frames[[int]($frames.Count / 2)]
                $allMax = $true
                foreach ($ef in 440, 880, 1760) {
                    $bi = [int][math]::Round($ef * 2048.0 / 44100.0)
                    if (($bi - 1 -ge 0) -and ($bi + 1 -lt $mid.Count)) {
                        if (-not (([double]$mid[$bi] -ge [double]$mid[$bi - 1]) -and ([double]$mid[$bi] -ge [double]$mid[$bi + 1]))) { $allMax = $false }
                    }
                }
                if (-not $allMax) { $fail.Add('structural peak: multitone 440/880/1760 not all local maxima') }
                else { Write-Info '  structural peak: multitone local maxima at 440/880/1760 Hz' }
            }
        }
    }
    Write-Info 'Tolerances finalized in parity-tolerances.json; ffmpeg/Audacity references + golden+unit fallback documented there (D6).'

    $status = if ($fail.Count -eq 0) { 'pass' } else { 'fail' }
    return (New-SuiteResult 'structural' $status ($total - $fail.Count) $total $fail $null $false)
}

# --- dispatch ---------------------------------------------------------------
$results = New-Object System.Collections.Generic.List[object]
$doUpdate = [bool]$UpdateGolden

switch ($Suite) {
    'ledger'     { $results.Add((Invoke-LedgerSuite)) }
    'unit'       { $results.Add((Invoke-UnitSuite)) }
    'golden'     { $results.Add((Invoke-GoldenSuite $doUpdate)) }
    'structural' { $results.Add((Invoke-StructuralSuite)) }
    'contract'   { $results.Add((Invoke-ContractSuite)) }
    'all' {
        $results.Add((Invoke-LedgerSuite))
        $results.Add((Invoke-UnitSuite))
        $results.Add((Invoke-GoldenSuite $doUpdate))
        $results.Add((Invoke-StructuralSuite))
        $results.Add((Invoke-ContractSuite))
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
    $tag = if (-not $r.blocking) { ' (non-blocking)' } else { '' }
    $summary.Add(('{0,-11} {1,-8} {2}/{3}{4}' -f $r.suite, $r.status, $r.pass, $r.total, $tag))
    foreach ($f in @($r.failures)) { $summary.Add("    - $f") }
}
# CBW-D2: a suite's WARN lines (contract: a failed bundle sync) close the summary, in place of the blank
# line before 'results:' — night-run keeps the last three lines of a step, and the WARN has to be seen.
$warnLines = @(foreach ($r in $results) {
    if (($null -ne $r.extra) -and ($r.extra.PSObject.Properties.Name -contains 'warnings')) { @($r.extra.warnings) }
})
foreach ($w in $warnLines) { $summary.Add($w) }
$summaryText = ($summary -join [Environment]::NewLine)
Set-Content -LiteralPath (Join-Path $ResultsDir 'summary.txt') -Value $summaryText -Encoding UTF8

Write-Head 'summary'
Write-Info $summaryText
if ($warnLines.Count -eq 0) { Write-Info '' }
Write-Info "results: $ResultsDir"

$blockingFailed = @($results | Where-Object { ($_.status -eq 'fail') -and $_.blocking })
if ($blockingFailed.Count -gt 0) { exit 1 } else { exit 0 }
