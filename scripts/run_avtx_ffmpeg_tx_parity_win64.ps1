param(
    [string]$MSYS2Root = 'c:\bin\msys64',
    [double]$Tolerance = 1.0e-5,
    [int]$TimeoutMs = 15000,
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$libDir = Join-Path $PSScriptRoot '..\lib'
$kernelDir = Join-Path $PSScriptRoot '..\tests\kernel'
$buildDir = Join-Path $libDir 'build\avtx-ffmpeg-tx-parity-win64'
$ffmpegSource = Join-Path $kernelDir 'ffmpeg_tx_vector_dump.c'
$bridgeSource = Join-Path $kernelDir 'avtx_bridge_vector_dump.c'

$ffmpegExe = Join-Path $buildDir 'ffmpeg_tx_vector_dump.exe'
$bridgeExe = Join-Path $buildDir 'avtx_bridge_vector_dump.exe'
$ffmpegOutPath = Join-Path $buildDir 'ffmpeg_tx_vectors.tsv'
$bridgeOutPath = Join-Path $buildDir 'avtx_bridge_vectors.tsv'

$mingwBin = Join-Path $MSYS2Root 'mingw64\bin'
$usrBin = Join-Path $MSYS2Root 'usr\bin'
$mingwGcc = Join-Path $mingwBin 'gcc.exe'
$msysGcc = Join-Path $usrBin 'gcc.exe'

$ffmpegInclude = Join-Path $libDir 'build\ffmpeg-win64\install\include'
$ffmpegLib = Join-Path $libDir 'build\ffmpeg-win64\install\lib'
$avtxInclude = Join-Path $libDir 'build\avtx-bridge-win64\install\include'
$avtxLib = Join-Path $libDir 'build\avtx-bridge-win64\install\lib'

$caseNames = @(
    'dct-forward',
    'dst-forward',
    'dst-inverse',
    'mdct-forward',
    'imdct-half',
    'imdct-full'
)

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

function Get-VectorMap {
    param(
        [string[]]$Lines,
        [string]$SourceName
    )

    $result = @{}
    foreach ($line in $Lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        if ($line.StartsWith('META' + "`t")) {
            continue
        }

        $parts = $line -split "`t", 4
        if ($parts.Count -ne 4 -or $parts[0] -ne 'CASE') {
            throw ("Unexpected line format from {0}: {1}" -f $SourceName, $line)
        }

        $name = $parts[1]
        $length = [int]$parts[2]
        $valuesText = $parts[3]
        $values = @()
        if (-not [string]::IsNullOrWhiteSpace($valuesText)) {
            $values = @($valuesText -split ',' | ForEach-Object {
                [double]::Parse($_, [System.Globalization.CultureInfo]::InvariantCulture)
            })
        }

        $key = "$name|$length"
        if ($result.ContainsKey($key)) {
            throw ("Duplicate case key in {0} output: {1}" -f $SourceName, $key)
        }

        $result[$key] = [pscustomobject]@{
            Name = $name
            Length = $length
            Values = $values
        }
    }

    return $result
}

function Invoke-VectorCase {
    param(
        [string]$Exe,
        [string]$CaseName,
        [string]$PathPrefix,
        [int]$TimeoutMs,
        [string]$WorkingDirectory
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = $CaseName
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.EnvironmentVariables['PATH'] = "$PathPrefix;$env:PATH"

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi

    if (-not $proc.Start()) {
        throw ("Failed to start process: {0}" -f $Exe)
    }

    if (-not $proc.WaitForExit($TimeoutMs)) {
        try {
            $proc.Kill($true)
        } catch {
        }

        return [pscustomobject]@{
            TimedOut = $true
            ExitCode = $null
            StdOut = ''
            StdErr = ''
        }
    }

    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $proc.StandardError.ReadToEnd()

    return [pscustomobject]@{
        TimedOut = $false
        ExitCode = $proc.ExitCode
        StdOut = $stdout
        StdErr = $stderr
    }
}

Assert-PathExists -Path $mingwGcc -Message 'MSYS2 MinGW GCC not found.'
Assert-PathExists -Path $msysGcc -Message 'MSYS2 GCC (usr/bin) not found.'
Assert-PathExists -Path $ffmpegSource -Message 'FFmpeg tx vector source missing.'
Assert-PathExists -Path $bridgeSource -Message 'AVTX bridge vector source missing.'
Assert-PathExists -Path (Join-Path $ffmpegInclude 'libavutil\tx.h') -Message 'Local FFmpeg tx header not found.'
Assert-PathExists -Path (Join-Path $ffmpegLib 'libavutil.a') -Message 'Local FFmpeg static libavutil archive not found.'
Assert-PathExists -Path (Join-Path $avtxInclude 'avtx_bridge.h') -Message 'AVTX bridge header not found.'
Assert-PathExists -Path (Join-Path $avtxLib 'libavtx_bridge.a') -Message 'AVTX bridge archive not found.'

$null = New-Item -ItemType Directory -Path $buildDir -Force

if (-not $SkipBuild) {
    Write-Host 'Building FFmpeg tx vector dumper...'
    $env:PATH = "$usrBin;$mingwBin;$env:PATH"
    Invoke-NativeChecked -Exe $msysGcc -Purpose 'FFmpeg tx vector dumper build' -Arguments @(
        '-std=c11',
        '-O2',
        '-Wall',
        '-Wextra',
        "-I$ffmpegInclude",
        $ffmpegSource,
        "-L$ffmpegLib",
        '-lavutil',
        '-lm',
        '-luser32',
        '-lbcrypt',
        '-latomic',
        '-pthread',
        '-o',
        $ffmpegExe
    )

    Write-Host 'Building AVTX bridge vector dumper...'
    $env:PATH = "$mingwBin;$usrBin;$env:PATH"
    Invoke-NativeChecked -Exe $mingwGcc -Purpose 'AVTX bridge vector dumper build' -Arguments @(
        '-std=c11',
        '-O2',
        '-Wall',
        '-Wextra',
        "-I$avtxInclude",
        $bridgeSource,
        "-L$avtxLib",
        '-lavtx_bridge',
        '-lm',
        '-o',
        $bridgeExe
    )
}

Assert-PathExists -Path $ffmpegExe -Message 'FFmpeg tx vector dumper executable is missing.'
Assert-PathExists -Path $bridgeExe -Message 'AVTX bridge vector dumper executable is missing.'

$ffmpegCollectedLines = New-Object System.Collections.Generic.List[string]
$bridgeCollectedLines = New-Object System.Collections.Generic.List[string]
$blockedCases = New-Object System.Collections.Generic.List[string]
$mismatchItems = New-Object System.Collections.Generic.List[string]

$globalMaxDelta = 0.0
$vectorPassCount = 0
$vectorCheckedCount = 0

foreach ($caseName in $caseNames) {
    Write-Host ("Running case {0}..." -f $caseName)

    $ffResult = Invoke-VectorCase -Exe $ffmpegExe -CaseName $caseName -PathPrefix "$usrBin;$mingwBin" -TimeoutMs $TimeoutMs -WorkingDirectory $buildDir
    if ($ffResult.TimedOut) {
        $blockedCases.Add(("ffmpeg-tx case '{0}' timed out after {1}ms" -f $caseName, $TimeoutMs)) | Out-Null
        continue
    }
    if ($ffResult.ExitCode -ne 0) {
        $errText = $ffResult.StdErr.Trim()
        if ([string]::IsNullOrWhiteSpace($errText)) {
            $errText = '<no stderr>'
        }
        $blockedCases.Add(("ffmpeg-tx case '{0}' failed (exit {1}): {2}" -f $caseName, $ffResult.ExitCode, $errText)) | Out-Null
        continue
    }

    $bridgeResult = Invoke-VectorCase -Exe $bridgeExe -CaseName $caseName -PathPrefix "$mingwBin;$usrBin" -TimeoutMs $TimeoutMs -WorkingDirectory $buildDir
    if ($bridgeResult.TimedOut) {
        $blockedCases.Add(("avtx-bridge case '{0}' timed out after {1}ms" -f $caseName, $TimeoutMs)) | Out-Null
        continue
    }
    if ($bridgeResult.ExitCode -ne 0) {
        $errText = $bridgeResult.StdErr.Trim()
        if ([string]::IsNullOrWhiteSpace($errText)) {
            $errText = '<no stderr>'
        }
        $blockedCases.Add(("avtx-bridge case '{0}' failed (exit {1}): {2}" -f $caseName, $bridgeResult.ExitCode, $errText)) | Out-Null
        continue
    }

    $ffLines = @($ffResult.StdOut -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $bridgeLines = @($bridgeResult.StdOut -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $ffMap = Get-VectorMap -Lines $ffLines -SourceName ("ffmpeg-tx/{0}" -f $caseName)
    $bridgeMap = Get-VectorMap -Lines $bridgeLines -SourceName ("avtx-bridge/{0}" -f $caseName)

    $ffKeys = @($ffMap.Keys | Sort-Object)
    $bridgeKeys = @($bridgeMap.Keys | Sort-Object)

    if ($ffKeys.Count -ne $bridgeKeys.Count) {
        throw ("Case count mismatch for filter {0}: ffmpeg={1}, bridge={2}." -f $caseName, $ffKeys.Count, $bridgeKeys.Count)
    }

    for ($i = 0; $i -lt $ffKeys.Count; $i++) {
        if ($ffKeys[$i] -ne $bridgeKeys[$i]) {
            throw ("Case key mismatch for filter {0} at index {1}: ffmpeg='{2}', bridge='{3}'." -f $caseName, $i, $ffKeys[$i], $bridgeKeys[$i])
        }
    }

    foreach ($key in $ffKeys) {
        $ffCase = $ffMap[$key]
        $bridgeCase = $bridgeMap[$key]
        $vectorCheckedCount++

        if ($ffCase.Values.Count -ne $bridgeCase.Values.Count) {
            throw ("Vector length mismatch for {0}: ffmpeg={1}, bridge={2}." -f $key, $ffCase.Values.Count, $bridgeCase.Values.Count)
        }

        $caseMaxDelta = 0.0
        $caseHadMismatch = $false
        for ($idx = 0; $idx -lt $ffCase.Values.Count; $idx++) {
            $delta = [math]::Abs($ffCase.Values[$idx] - $bridgeCase.Values[$idx])
            if ($delta -gt $caseMaxDelta) {
                $caseMaxDelta = $delta
            }
            if ($delta -gt $Tolerance) {
                $mismatchItems.Add(("{0} index {1}: ffmpeg={2}, bridge={3}, delta={4}, tolerance={5}" -f $key, $idx, $ffCase.Values[$idx], $bridgeCase.Values[$idx], $delta, $Tolerance)) | Out-Null
                $caseHadMismatch = $true
                break
            }
        }

        if ($caseMaxDelta -gt $globalMaxDelta) {
            $globalMaxDelta = $caseMaxDelta
        }

        if ($caseHadMismatch) {
            Write-Host ("MISMATCH {0} maxDelta={1:N9}" -f $key, $caseMaxDelta)
            continue
        }

        $vectorPassCount++
        Write-Host ("PASS {0} maxDelta={1:N9}" -f $key, $caseMaxDelta)
    }

    foreach ($line in $ffLines) {
        if ($line.StartsWith('CASE' + "`t")) {
            $ffmpegCollectedLines.Add($line) | Out-Null
        }
    }

    foreach ($line in $bridgeLines) {
        if ($line.StartsWith('CASE' + "`t")) {
            $bridgeCollectedLines.Add($line) | Out-Null
        }
    }
}

$ffmpegAllOutput = @('META' + "`t" + 'backend' + "`t" + 'ffmpeg-tx') + @($ffmpegCollectedLines)
$bridgeAllOutput = @('META' + "`t" + 'backend' + "`t" + 'avtx-bridge') + @($bridgeCollectedLines)

[System.IO.File]::WriteAllLines($ffmpegOutPath, $ffmpegAllOutput, [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllLines($bridgeOutPath, $bridgeAllOutput, [System.Text.UTF8Encoding]::new($false))

if ($blockedCases.Count -gt 0) {
    Write-Host 'Blocked cases detected:'
    foreach ($item in $blockedCases) {
        Write-Host ('- ' + $item)
    }

    if ($mismatchItems.Count -gt 0) {
        Write-Host 'Mismatches detected:'
        foreach ($item in $mismatchItems) {
            Write-Host ('- ' + $item)
        }
    }

    throw ("Parity run incomplete: {0} blocked case(s)." -f $blockedCases.Count)
}

if ($mismatchItems.Count -gt 0) {
    Write-Host 'Mismatches detected:'
    foreach ($item in $mismatchItems) {
        Write-Host ('- ' + $item)
    }

    throw ("Parity run completed with {0} mismatch(es)." -f $mismatchItems.Count)
}

Write-Host ("AVTX parity summary: PASS ({0}/{1} vectors, global max delta {2:N9}, tolerance {3:N9})" -f $vectorPassCount, $vectorCheckedCount, $globalMaxDelta, $Tolerance)
