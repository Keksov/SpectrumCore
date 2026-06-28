param(
    [string]$MSYS2Root = 'c:\bin\msys64',
    [string]$Lengths = '16,32,64,128,256,512,1024,2048',
    [int]$TargetMs = 60,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$libDir = Join-Path $PSScriptRoot '..\lib'
$kernelDir = Join-Path $PSScriptRoot '..\tests\kernel'
$buildDir = Join-Path $libDir 'build\avtx-phase2-perf-win64'
$benchSource = Join-Path $kernelDir 'avtx_bridge_perf_bench.c'
$benchExe = Join-Path $buildDir 'avtx_bridge_perf_bench.exe'
$benchTsv = Join-Path $buildDir 'avtx_bridge_perf.tsv'
$summaryJson = Join-Path $buildDir 'avtx_bridge_perf_summary.json'

$mingwBin = Join-Path $MSYS2Root 'mingw64\bin'
$usrBin = Join-Path $MSYS2Root 'usr\bin'
$mingwGcc = Join-Path $mingwBin 'gcc.exe'

$avtxInclude = Join-Path $libDir 'build\avtx-bridge-win64\install\include'
$avtxLib = Join-Path $libDir 'build\avtx-bridge-win64\install\lib'

function Assert-PathExists {
    param(
        [string]$Path,
        [string]$Message
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "$Message`n  Expected: $Path"
    }
}

function Invoke-NativeChecked {
    param(
        [string]$Exe,
        [string[]]$Arguments,
        [string]$Purpose
    )

    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Purpose failed with exit code $LASTEXITCODE."
    }
}

function Get-GrowthClassification {
    param(
        [object[]]$Rows
    )

    $sorted = @($Rows | Sort-Object Length)
    if ($sorted.Count -lt 2) {
        return [pscustomobject]@{
            class = 'insufficient-data'
            observedRatio = 1.0
            expectedN2Ratio = 1.0
            expectedNLogNRatio = 1.0
            errN2 = 0.0
            errNLogN = 0.0
            minLength = $sorted[0].Length
            maxLength = $sorted[0].Length
        }
    }

    $min = $sorted[0]
    $max = $sorted[-1]

    if ($min.NsPerCall -le 0.0 -or $min.Length -le 1 -or $max.Length -le 1) {
        return [pscustomobject]@{
            class = 'invalid-data'
            observedRatio = 0.0
            expectedN2Ratio = 0.0
            expectedNLogNRatio = 0.0
            errN2 = 0.0
            errNLogN = 0.0
            minLength = $min.Length
            maxLength = $max.Length
        }
    }

    $observedRatio = $max.NsPerCall / $min.NsPerCall
    $expectedN2Ratio = ([double]$max.Length * [double]$max.Length) / ([double]$min.Length * [double]$min.Length)
    $expectedNLogNRatio = ([double]$max.Length * [math]::Log([double]$max.Length, 2.0)) / ([double]$min.Length * [math]::Log([double]$min.Length, 2.0))

    $errN2 = [math]::Abs([math]::Log($observedRatio / $expectedN2Ratio))
    $errNLogN = [math]::Abs([math]::Log($observedRatio / $expectedNLogNRatio))
    $class = if ($errN2 -le $errNLogN) { 'O(N^2)-like' } else { 'O(N log N)-like' }

    return [pscustomobject]@{
        class = $class
        observedRatio = $observedRatio
        expectedN2Ratio = $expectedN2Ratio
        expectedNLogNRatio = $expectedNLogNRatio
        errN2 = $errN2
        errNLogN = $errNLogN
        minLength = $min.Length
        maxLength = $max.Length
    }
}

Assert-PathExists -Path $mingwGcc -Message 'MSYS2 MinGW GCC not found.'
Assert-PathExists -Path $benchSource -Message 'AVTX bridge perf benchmark source missing.'
Assert-PathExists -Path (Join-Path $avtxInclude 'avtx_bridge.h') -Message 'AVTX bridge header not found.'
Assert-PathExists -Path (Join-Path $avtxLib 'libavtx_bridge.a') -Message 'AVTX bridge archive not found.'

$null = New-Item -ItemType Directory -Path $buildDir -Force

if (-not $SkipBuild) {
    Write-Host 'Building AVTX Phase 2 performance benchmark...'
    $env:PATH = "$mingwBin;$usrBin;$env:PATH"
    Invoke-NativeChecked -Exe $mingwGcc -Purpose 'AVTX phase2 benchmark build' -Arguments @(
        '-std=c11',
        '-O2',
        '-Wall',
        '-Wextra',
        "-I$avtxInclude",
        $benchSource,
        "-L$avtxLib",
        '-lavtx_bridge',
        '-lm',
        '-o',
        $benchExe
    )
}

Assert-PathExists -Path $benchExe -Message 'Phase 2 benchmark executable is missing.'

Write-Host 'Running AVTX Phase 2 performance benchmark...'
$env:PATH = "$mingwBin;$usrBin;$env:PATH"
$rawOutput = & $benchExe '--api' 'both' '--target-ms' $TargetMs '--lengths' $Lengths
if ($LASTEXITCODE -ne 0) {
    throw "Benchmark execution failed with exit code $LASTEXITCODE."
}

[System.IO.File]::WriteAllLines($benchTsv, $rawOutput, [System.Text.UTF8Encoding]::new($false))

$benchRows = @()
foreach ($line in $rawOutput) {
    if (-not $line.StartsWith('BENCH' + "`t")) {
        continue
    }

    $parts = $line -split "`t"
    if ($parts.Count -ne 14) {
        throw "Unexpected BENCH row shape: $line"
    }

    $benchRows += [pscustomobject]@{
        Api = $parts[1]
        Case = $parts[2]
        Length = [int]$parts[3]
        InputLength = [int]$parts[4]
        OutputLength = [int]$parts[5]
        Iterations = [int]$parts[6]
        Rounds = [int]$parts[7]
        BestNs = [double]::Parse($parts[8], [System.Globalization.CultureInfo]::InvariantCulture)
        NsPerCall = [double]::Parse($parts[9], [System.Globalization.CultureInfo]::InvariantCulture)
        NsPerSample = [double]::Parse($parts[10], [System.Globalization.CultureInfo]::InvariantCulture)
        NsPerN2 = [double]::Parse($parts[11], [System.Globalization.CultureInfo]::InvariantCulture)
        NsPerNLogN = [double]::Parse($parts[12], [System.Globalization.CultureInfo]::InvariantCulture)
        Checksum = [double]::Parse($parts[13], [System.Globalization.CultureInfo]::InvariantCulture)
    }
}

if ($benchRows.Count -eq 0) {
    throw 'No BENCH rows were produced by benchmark executable.'
}

$growthRows = @()
$grouped = $benchRows | Group-Object Api, Case
foreach ($group in $grouped) {
    $api = $group.Group[0].Api
    $caseName = $group.Group[0].Case
    $growth = Get-GrowthClassification -Rows $group.Group

    $growthRows += [pscustomobject]@{
        api = $api
        case = $caseName
        class = $growth.class
        minLength = $growth.minLength
        maxLength = $growth.maxLength
        observedRatio = [math]::Round($growth.observedRatio, 6)
        expectedN2Ratio = [math]::Round($growth.expectedN2Ratio, 6)
        expectedNLogNRatio = [math]::Round($growth.expectedNLogNRatio, 6)
        errN2 = [math]::Round($growth.errN2, 6)
        errNLogN = [math]::Round($growth.errNLogN, 6)
    }
}

$overheadRows = @()
$executeRows = $benchRows | Where-Object { $_.Api -eq 'execute' }
$directRows = $benchRows | Where-Object { $_.Api -eq 'direct' }
$cases = @($benchRows | Select-Object -ExpandProperty Case -Unique | Sort-Object)
foreach ($caseName in $cases) {
    $executeCaseRows = @($executeRows | Where-Object { $_.Case -eq $caseName } | Sort-Object Length)
    $directCaseRows = @($directRows | Where-Object { $_.Case -eq $caseName } | Sort-Object Length)
    if ($executeCaseRows.Count -eq 0 -or $directCaseRows.Count -eq 0) {
        continue
    }

    $maxLength = ($executeCaseRows | Select-Object -ExpandProperty Length | Measure-Object -Maximum).Maximum
    $executeMax = $executeCaseRows | Where-Object { $_.Length -eq $maxLength } | Select-Object -First 1
    $directMax = $directCaseRows | Where-Object { $_.Length -eq $maxLength } | Select-Object -First 1
    if (-not $executeMax -or -not $directMax -or $directMax.NsPerCall -le 0) {
        continue
    }

    $overheadRows += [pscustomobject]@{
        case = $caseName
        length = [int]$maxLength
        executeVsDirect = [math]::Round(($executeMax.NsPerCall / $directMax.NsPerCall), 6)
    }
}

$summary = [pscustomobject]@{
    generatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    lengths = $Lengths
    targetMs = $TargetMs
    rows = $benchRows.Count
    growth = $growthRows
    executeOverheadAtMaxLength = $overheadRows
}

$summary | ConvertTo-Json -Depth 6 | Set-Content -Path $summaryJson -Encoding utf8

Write-Host ''
Write-Host 'Phase 2 growth classification:'
$growthRows | Sort-Object api, case | ForEach-Object {
    Write-Host ("- api={0} case={1} class={2} ratio(obs/n2/nlog2n)={3}/{4}/{5}" -f $_.api, $_.case, $_.class, $_.observedRatio, $_.expectedN2Ratio, $_.expectedNLogNRatio)
}

if ($overheadRows.Count -gt 0) {
    Write-Host ''
    Write-Host 'Execute-vs-direct overhead at max tested length:'
    $overheadRows | Sort-Object case | ForEach-Object {
        Write-Host ("- case={0} len={1} execute/direct={2}" -f $_.case, $_.length, $_.executeVsDirect)
    }
}

$directGrowth = @($growthRows | Where-Object { $_.api -eq 'direct' })
$allDirectN2 = ($directGrowth.Count -gt 0) -and (($directGrowth | Where-Object { $_.class -ne 'O(N^2)-like' }).Count -eq 0)
Write-Host ''
if ($allDirectN2) {
    Write-Host 'Phase 2 hint: direct AVTX path is consistently O(N^2)-like across tested transforms; split-radix/FFT-based kernels should be prioritized.'
} else {
    Write-Host 'Phase 2 hint: mixed growth signatures observed; inspect per-transform rows before deciding split-radix scope.'
}

Write-Host ''
Write-Host ("Artifacts:\n- {0}\n- {1}" -f $benchTsv, $summaryJson)
