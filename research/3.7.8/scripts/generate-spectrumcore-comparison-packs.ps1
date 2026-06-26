param(
    [string]$WorkerExe = '',
    [string]$CliRoot = '',
    [string]$FixturesDir = '',
    [string]$ComparisonRoot = '',
    [string[]]$FixtureNames = @(
        'sine440_1s_mono_44k.wav',
        'multitone_440_880_1760_2s.wav',
        'chirp_20_8000_3s.wav',
        'impulse_train_2s.wav',
        'silence_1s.wav',
        'melodic_contour_pitch_eac_4s.wav',
        'transient_burst_reassignment_2s.wav'
    )
)

$ErrorActionPreference = 'Stop'

$WorkspaceRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\..'))
if ([string]::IsNullOrWhiteSpace($WorkerExe)) {
    $WorkerExe = Join-Path $WorkspaceRoot 'SpectrumCore\cli\build\x64\SpectrumCoreFftwWorkerProbe.exe'
}
if ([string]::IsNullOrWhiteSpace($CliRoot)) {
    $CliRoot = Join-Path $WorkspaceRoot 'SpectrumCore\cli'
}
if ([string]::IsNullOrWhiteSpace($FixturesDir)) {
    $FixturesDir = Join-Path $WorkspaceRoot 'SpectrumCore\cli\build\x64'
}
if ([string]::IsNullOrWhiteSpace($ComparisonRoot)) {
    $ComparisonRoot = Join-Path $WorkspaceRoot 'SpectrumCore\lib\audacity\3.7.8\research\comparison'
}

$WorkerExe = [System.IO.Path]::GetFullPath($WorkerExe)
$CliRoot = [System.IO.Path]::GetFullPath($CliRoot)
$FixturesDir = [System.IO.Path]::GetFullPath($FixturesDir)
$ComparisonRoot = [System.IO.Path]::GetFullPath($ComparisonRoot)

function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Content
    )

    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Format-Decimal {
    param(
        [double]$Value
    )

    return $Value.ToString('0.000000', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Start-WorkerSession {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $WorkerExe
    $psi.WorkingDirectory = $CliRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    if (-not $proc.Start()) {
        throw "Failed to start worker: $WorkerExe"
    }

    return $proc
}

function Invoke-WorkerCommand {
    param(
        [System.Diagnostics.Process]$Process,
        [object]$CommandObject
    )

    $requestJson = $CommandObject | ConvertTo-Json -Compress -Depth 20
    $Process.StandardInput.WriteLine($requestJson)
    $responseJson = $Process.StandardOutput.ReadLine()

    if ($null -eq $responseJson) {
        $stderr = $Process.StandardError.ReadToEnd()
        throw "Worker terminated before responding to: $requestJson`n$stderr"
    }

    $responseObject = $responseJson | ConvertFrom-Json -Depth 20
    if (-not $responseObject.ok) {
        throw "Worker returned error for ${requestJson}: $responseJson"
    }

    return [pscustomobject]@{
        RequestJson = $requestJson
        ResponseJson = $responseJson
        Response = $responseObject
    }
}

function Invoke-RecordedCommand {
    param(
        [System.Diagnostics.Process]$Process,
        [System.Collections.Generic.List[string]]$TranscriptLines,
        [object]$CommandObject
    )

    $call = Invoke-WorkerCommand -Process $Process -CommandObject $CommandObject
    $TranscriptLines.Add($call.RequestJson) | Out-Null
    $TranscriptLines.Add($call.ResponseJson) | Out-Null
    return $call
}

function Stop-WorkerSession {
    param(
        [System.Diagnostics.Process]$Process
    )

    if ($null -eq $Process) {
        return
    }

    if (-not $Process.HasExited) {
        $Process.StandardInput.Close()
        $Process.WaitForExit(5000) | Out-Null
        if (-not $Process.HasExited) {
            $Process.Kill()
        }
    }

    $Process.Dispose()
}

function Test-Near {
    param(
        [double]$Actual,
        [double]$Expected,
        [double]$Tolerance
    )

    return ([Math]::Abs($Actual - $Expected) -le $Tolerance)
}

function Test-AnyNear {
    param(
        [double]$Actual,
        [double[]]$ExpectedValues,
        [double]$Tolerance
    )

    foreach ($expected in $ExpectedValues) {
        if (Test-Near -Actual $Actual -Expected $expected -Tolerance $Tolerance) {
            return $true
        }
    }

    return $false
}

function New-Check {
    param(
        [string]$Name,
        [bool]$Passed,
        [string]$Detail,
        [string]$Severity = 'required'
    )

    return [pscustomobject]@{
        Name = $Name
        Passed = $Passed
        Severity = $Severity
        Detail = $Detail
    }
}

function Get-CheckClassification {
    param(
        [object[]]$Checks,
        [string]$SuccessReason
    )

    $requiredFailures = @($Checks | Where-Object { (-not $_.Passed) -and $_.Severity -eq 'required' })
    $advisoryFailures = @($Checks | Where-Object { (-not $_.Passed) -and $_.Severity -ne 'required' })

    if ($requiredFailures.Count -gt 0) {
        $failedNames = ($requiredFailures | Select-Object -First 3 -ExpandProperty Name) -join ', '
        return [pscustomobject]@{
            Status = 'mismatch'
            Reason = "Required checks failed: $failedNames."
        }
    }

    if ($advisoryFailures.Count -gt 0) {
        $failedNames = ($advisoryFailures | Select-Object -First 3 -ExpandProperty Name) -join ', '
        return [pscustomobject]@{
            Status = 'close-enough'
            Reason = "Advisory checks failed: $failedNames."
        }
    }

    return [pscustomobject]@{
        Status = 'match'
        Reason = $SuccessReason
    }
}

function Get-TileMaxAbsValue {
    param(
        [object]$Tile
    )

    $maxValue = 0.0
    foreach ($frame in $Tile.frames) {
        foreach ($bin in $frame.bins) {
            $sample = [Math]::Abs([double]$bin)
            if ($sample -gt $maxValue) {
                $maxValue = $sample
            }
        }
    }

    return $maxValue
}

function Test-TileFinite {
    param(
        [object]$Tile
    )

    foreach ($frame in $Tile.frames) {
        foreach ($bin in $frame.bins) {
            $sample = [double]$bin
            if ([double]::IsNaN($sample) -or [double]::IsInfinity($sample)) {
                return $false
            }
        }
    }

    return $true
}

function Get-MaxAbsTileDelta {
    param(
        [object]$LeftTile,
        [object]$RightTile
    )

    $maxDelta = 0.0
    $frameCount = [Math]::Min($LeftTile.frames.Count, $RightTile.frames.Count)
    for ($frameIndex = 0; $frameIndex -lt $frameCount; $frameIndex++) {
        $binCount = [Math]::Min($LeftTile.frames[$frameIndex].bins.Count, $RightTile.frames[$frameIndex].bins.Count)
        for ($binIndex = 0; $binIndex -lt $binCount; $binIndex++) {
            $delta = [Math]::Abs(([double]$LeftTile.frames[$frameIndex].bins[$binIndex]) - ([double]$RightTile.frames[$frameIndex].bins[$binIndex]))
            if ($delta -gt $maxDelta) {
                $maxDelta = $delta
            }
        }
    }

    return $maxDelta
}

function Get-ProbeByName {
    param(
        [object]$Spec,
        [string]$Name
    )

    return $Spec.PointProbes | Where-Object Name -eq $Name | Select-Object -First 1
}

function Get-ModeNames {
    return @('magnitude', 'phase', 'uphase')
}

function Get-FixtureSpecs {
    return @{
        'sine440_1s_mono_44k' = [pscustomobject][ordered]@{
            ExpectedSummary = 'single steady 440 Hz tone'
            PrimaryPointName = 'tone440'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'tone440'; Label = '440 Hz center'; Time = 0.50; Freq = 440.0; ExpectedFreq = 440.0; FreqToleranceHz = 15.0; MinMagnitude = 0.30 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 0.45; TimeEnd = 0.55; FreqStart = 400.0; FreqEnd = 500.0; ExpectedPeakTime = 0.50; PeakTimeTolerance = 0.05; AllowedPeakFrequencies = @(440.0); PeakFreqToleranceHz = 15.0; MinMaxMagnitude = 0.30 }
        }
        'multitone_440_880_1760_2s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'harmonic stack around 440/880/1760 Hz'
            PrimaryPointName = 'tone880'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'tone440'; Label = '440 Hz harmonic'; Time = 1.00; Freq = 440.0; ExpectedFreq = 440.0; FreqToleranceHz = 25.0; MinMagnitude = 0.003 }
                [pscustomobject][ordered]@{ Name = 'tone880'; Label = '880 Hz harmonic'; Time = 1.00; Freq = 880.0; ExpectedFreq = 880.0; FreqToleranceHz = 30.0; MinMagnitude = 0.003 }
                [pscustomobject][ordered]@{ Name = 'tone1760'; Label = '1760 Hz harmonic'; Time = 1.00; Freq = 1760.0; ExpectedFreq = 1760.0; FreqToleranceHz = 50.0; MinMagnitude = 0.003 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 0.90; TimeEnd = 1.10; FreqStart = 400.0; FreqEnd = 1900.0; ExpectedPeakTime = 1.00; PeakTimeTolerance = 0.07; AllowedPeakFrequencies = @(440.0, 880.0, 1760.0); PeakFreqToleranceHz = 60.0; MinMaxMagnitude = 0.01 }
        }
        'chirp_20_8000_3s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'exponential chirp rising from 20 Hz to 8 kHz over 3 s'
            PrimaryPointName = 'mid400'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'early89'; Label = 'early chirp crossing'; Time = 0.75; Freq = 89.443; ExpectedFreq = 89.443; FreqToleranceHz = 20.0; MinMagnitude = 0.010 }
                [pscustomobject][ordered]@{ Name = 'mid400'; Label = 'mid chirp crossing'; Time = 1.50; Freq = 400.0; ExpectedFreq = 400.0; FreqToleranceHz = 30.0; MinMagnitude = 0.010 }
                [pscustomobject][ordered]@{ Name = 'late1789'; Label = 'late chirp crossing'; Time = 2.25; Freq = 1788.854; ExpectedFreq = 1788.854; FreqToleranceHz = 100.0; MinMagnitude = 0.010 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 1.40; TimeEnd = 1.60; FreqStart = 250.0; FreqEnd = 600.0; ExpectedPeakTime = 1.50; PeakTimeTolerance = 0.10; AllowedPeakFrequencies = @(400.0); PeakFreqToleranceHz = 70.0; MinMaxMagnitude = 0.01 }
        }
        'impulse_train_2s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'broadband impulses every 0.5 s'
            PrimaryPointName = 'on1000'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'on100'; Label = 'impulse 100 Hz'; Time = 0.50; Freq = 100.0; ExpectedFreq = 100.0; FreqToleranceHz = 30.0; MinMagnitude = 0.0001 }
                [pscustomobject][ordered]@{ Name = 'on1000'; Label = 'impulse 1000 Hz'; Time = 0.50; Freq = 1000.0; ExpectedFreq = 1000.0; FreqToleranceHz = 50.0; MinMagnitude = 0.0001 }
                [pscustomobject][ordered]@{ Name = 'on3000'; Label = 'impulse 3000 Hz'; Time = 0.50; Freq = 3000.0; ExpectedFreq = 3000.0; FreqToleranceHz = 120.0; MinMagnitude = 0.0001 }
                [pscustomobject][ordered]@{ Name = 'off100'; Label = 'quiet 100 Hz'; Time = 0.10; Freq = 100.0; ExpectedFreq = 100.0; FreqToleranceHz = 30.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'off1000'; Label = 'quiet 1000 Hz'; Time = 0.10; Freq = 1000.0; ExpectedFreq = 1000.0; FreqToleranceHz = 50.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'off3000'; Label = 'quiet 3000 Hz'; Time = 0.10; Freq = 3000.0; ExpectedFreq = 3000.0; FreqToleranceHz = 120.0; MinMagnitude = 0.0 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 0.48; TimeEnd = 0.52; FreqStart = 80.0; FreqEnd = 4000.0; ExpectedPeakTime = 0.50; PeakTimeTolerance = 0.05; AllowedPeakFrequencies = @(); PeakFreqToleranceHz = 0.0; MinMaxMagnitude = 0.0001 }
        }
        'silence_1s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'floor-clamped silence with no stable peak'
            PrimaryPointName = 'silent440'
            RequirePhaseUphaseTileDelta = $false
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'silent440'; Label = '440 Hz silence probe'; Time = 0.50; Freq = 440.0; ExpectedFreq = 440.0; FreqToleranceHz = 20.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'silent1000'; Label = '1000 Hz silence probe'; Time = 0.50; Freq = 1000.0; ExpectedFreq = 1000.0; FreqToleranceHz = 50.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'silent2000'; Label = '2000 Hz silence probe'; Time = 0.50; Freq = 2000.0; ExpectedFreq = 2000.0; FreqToleranceHz = 100.0; MinMagnitude = 0.0 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 0.25; TimeEnd = 0.75; FreqStart = 80.0; FreqEnd = 4000.0; ExpectedPeakTime = 0.50; PeakTimeTolerance = 0.25; AllowedPeakFrequencies = @(); PeakFreqToleranceHz = 0.0; MinMaxMagnitude = 0.0 }
        }
        'melodic_contour_pitch_eac_4s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'four one-second melodic plateaus at 440, 523.251, 659.255, and 880 Hz'
            PrimaryPointName = 'noteE5'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'noteA4'; Label = 'A4 plateau'; Time = 0.50; Freq = 440.0; ExpectedFreq = 440.0; FreqToleranceHz = 15.0; MinMagnitude = 0.05 }
                [pscustomobject][ordered]@{ Name = 'noteC5'; Label = 'C5 plateau'; Time = 1.50; Freq = 523.251; ExpectedFreq = 523.251; FreqToleranceHz = 20.0; MinMagnitude = 0.05 }
                [pscustomobject][ordered]@{ Name = 'noteE5'; Label = 'E5 plateau'; Time = 2.50; Freq = 659.255; ExpectedFreq = 659.255; FreqToleranceHz = 20.0; MinMagnitude = 0.05 }
                [pscustomobject][ordered]@{ Name = 'noteA5'; Label = 'A5 plateau'; Time = 3.50; Freq = 880.0; ExpectedFreq = 880.0; FreqToleranceHz = 30.0; MinMagnitude = 0.05 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 2.40; TimeEnd = 2.60; FreqStart = 600.0; FreqEnd = 720.0; ExpectedPeakTime = 2.50; PeakTimeTolerance = 0.06; AllowedPeakFrequencies = @(659.255); PeakFreqToleranceHz = 25.0; MinMaxMagnitude = 0.05 }
        }
        'transient_burst_reassignment_2s' = [pscustomobject][ordered]@{
            ExpectedSummary = 'short harmonic bursts every 0.5 s with 700, 1700, and 3500 Hz energy'
            PrimaryPointName = 'on700'
            RequirePhaseUphaseTileDelta = $true
            PointProbes = @(
                [pscustomobject][ordered]@{ Name = 'on700'; Label = 'burst 700 Hz'; Time = 0.51; Freq = 700.0; ExpectedFreq = 700.0; FreqToleranceHz = 35.0; MinMagnitude = 0.002 }
                [pscustomobject][ordered]@{ Name = 'on1700'; Label = 'burst 1700 Hz'; Time = 0.51; Freq = 1700.0; ExpectedFreq = 1700.0; FreqToleranceHz = 80.0; MinMagnitude = 0.002 }
                [pscustomobject][ordered]@{ Name = 'on3500'; Label = 'burst 3500 Hz'; Time = 0.51; Freq = 3500.0; ExpectedFreq = 3500.0; FreqToleranceHz = 140.0; MinMagnitude = 0.001 }
                [pscustomobject][ordered]@{ Name = 'off700'; Label = 'quiet 700 Hz'; Time = 0.10; Freq = 700.0; ExpectedFreq = 700.0; FreqToleranceHz = 35.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'off1700'; Label = 'quiet 1700 Hz'; Time = 0.10; Freq = 1700.0; ExpectedFreq = 1700.0; FreqToleranceHz = 80.0; MinMagnitude = 0.0 }
                [pscustomobject][ordered]@{ Name = 'off3500'; Label = 'quiet 3500 Hz'; Time = 0.10; Freq = 3500.0; ExpectedFreq = 3500.0; FreqToleranceHz = 140.0; MinMagnitude = 0.0 }
            )
            AreaProbe = [pscustomobject][ordered]@{ TimeStart = 0.48; TimeEnd = 0.54; FreqStart = 500.0; FreqEnd = 3800.0; ExpectedPeakTime = 0.50; PeakTimeTolerance = 0.05; AllowedPeakFrequencies = @(700.0, 1700.0, 3500.0); PeakFreqToleranceHz = 180.0; MinMaxMagnitude = 0.002 }
        }
    }
}

function Invoke-ModeSession {
    param(
        [System.Diagnostics.Process]$Process,
        [System.Collections.Generic.List[string]]$TranscriptLines,
        [string]$AnalysisIdBase,
        [string]$RelativeInput,
        [object]$Spec,
        [hashtable]$BaseAnalysisConfig,
        [string]$ModeName
    )

    $modeConfig = [ordered]@{
        Window = $BaseAnalysisConfig.Window
        Hop = $BaseAnalysisConfig.Hop
        Channel = $BaseAnalysisConfig.Channel
        Overlap = $BaseAnalysisConfig.Overlap
        WinFunc = $BaseAnalysisConfig.WinFunc
        Data = $ModeName
        FScale = $BaseAnalysisConfig.FScale
        StartHz = $BaseAnalysisConfig.StartHz
        StopHz = $BaseAnalysisConfig.StopHz
        Gain = $BaseAnalysisConfig.Gain
        DRange = $BaseAnalysisConfig.DRange
        Limit = $BaseAnalysisConfig.Limit
    }

    $analysisId = "${AnalysisIdBase}_${ModeName}"
    $openCall = Invoke-RecordedCommand -Process $Process -TranscriptLines $TranscriptLines -CommandObject ([ordered]@{
        cmd = 'open-analysis'
        analysisId = $analysisId
        input = $RelativeInput
        window = $modeConfig.Window
        hop = $modeConfig.Hop
        channel = $modeConfig.Channel
        overlap = $modeConfig.Overlap
        win_func = $modeConfig.WinFunc
        data = $modeConfig.Data
        fscale = $modeConfig.FScale
        start = $modeConfig.StartHz
        stop = $modeConfig.StopHz
        gain = $modeConfig.Gain
        drange = $modeConfig.DRange
        limit = $modeConfig.Limit
    })

    $pointResults = New-Object System.Collections.Generic.List[object]
    $pointMap = @{}
    foreach ($probe in $Spec.PointProbes) {
        $pointCall = Invoke-RecordedCommand -Process $Process -TranscriptLines $TranscriptLines -CommandObject ([ordered]@{
            cmd = 'point-query'
            analysisId = $analysisId
            timeSec = $probe.Time
            frequencyHz = $probe.Freq
        })

        $pointMap[$probe.Name] = $pointCall.Response
        $pointResults.Add([pscustomobject]@{
            Name = $probe.Name
            Label = $probe.Label
            Query = $probe
            Response = $pointCall.Response
        }) | Out-Null
    }

    $primaryResponse = $pointMap[$Spec.PrimaryPointName]
    $tileCall = Invoke-RecordedCommand -Process $Process -TranscriptLines $TranscriptLines -CommandObject ([ordered]@{
        cmd = 'get-tile'
        analysisId = $analysisId
        frameStart = [Math]::Max(0, [int]$primaryResponse.frameIndex - 1)
        frameCount = 3
        viewBinCount = 16
    })

    $areaCall = Invoke-RecordedCommand -Process $Process -TranscriptLines $TranscriptLines -CommandObject ([ordered]@{
        cmd = 'area-query'
        analysisId = $analysisId
        timeStartSec = $Spec.AreaProbe.TimeStart
        timeEndSec = $Spec.AreaProbe.TimeEnd
        freqStartHz = $Spec.AreaProbe.FreqStart
        freqEndHz = $Spec.AreaProbe.FreqEnd
    })

    $closeCall = Invoke-RecordedCommand -Process $Process -TranscriptLines $TranscriptLines -CommandObject ([ordered]@{
        cmd = 'close-analysis'
        analysisId = $analysisId
    })

    $session = @{}
    $session['Mode'] = $ModeName
    $session['AnalysisId'] = $analysisId
    $session['AnalysisConfig'] = $modeConfig
    $session['OpenAnalysis'] = $openCall.Response
    $session['PointQueries'] = $pointResults.ToArray()
    $session['PointMap'] = $pointMap
    $session['RepresentativeTile'] = $tileCall.Response
    $session['AreaQuery'] = $areaCall.Response
    $session['CloseAnalysis'] = $closeCall.Response

    return $session
}

function Add-ProbeExpectationChecks {
    param(
        [System.Collections.Generic.List[object]]$Checks,
        [object]$Point,
        [object]$Probe,
        [string]$Prefix
    )

    $checks.Add((New-Check -Name "${Prefix}-frequency" -Passed (Test-Near -Actual ([double]$Point.binHz) -Expected ([double]$Probe.ExpectedFreq) -Tolerance ([double]$Probe.FreqToleranceHz)) -Detail "binHz=$(Format-Decimal ([double]$Point.binHz)); expected=$(Format-Decimal ([double]$Probe.ExpectedFreq)); tolerance=$(Format-Decimal ([double]$Probe.FreqToleranceHz)).")) | Out-Null
    $checks.Add((New-Check -Name "${Prefix}-magnitude" -Passed (([double]$Point.magnitude) -ge ([double]$Probe.MinMagnitude)) -Detail "magnitude=$(Format-Decimal ([double]$Point.magnitude)); minimum=$(Format-Decimal ([double]$Probe.MinMagnitude)).")) | Out-Null
}

function Get-MagnitudeChecks {
    param(
        [string]$FixtureStem,
        [object]$Spec,
        [object]$MagnitudeSession
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $pointMap = $MagnitudeSession.PointMap
    $area = $MagnitudeSession.AreaQuery

    switch ($FixtureStem) {
        'sine440_1s_mono_44k' {
            $probe = Get-ProbeByName -Spec $Spec -Name 'tone440'
            Add-ProbeExpectationChecks -Checks $checks -Point $pointMap['tone440'] -Probe $probe -Prefix 'tone440'
            $checks.Add((New-Check -Name 'sine-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
            $checks.Add((New-Check -Name 'sine-area-peak-frequency' -Passed (Test-AnyNear -Actual ([double]$area.peakFreqHz) -ExpectedValues ([double[]]$Spec.AreaProbe.AllowedPeakFrequencies) -Tolerance ([double]$Spec.AreaProbe.PeakFreqToleranceHz)) -Detail "peakFreqHz=$(Format-Decimal ([double]$area.peakFreqHz)); allowed=440 Hz +/- $(Format-Decimal ([double]$Spec.AreaProbe.PeakFreqToleranceHz)).")) | Out-Null
            $checks.Add((New-Check -Name 'sine-area-max-magnitude' -Passed (([double]$area.maxMagnitude) -ge ([double]$Spec.AreaProbe.MinMaxMagnitude)) -Detail "maxMagnitude=$(Format-Decimal ([double]$area.maxMagnitude)); minimum=$(Format-Decimal ([double]$Spec.AreaProbe.MinMaxMagnitude)).")) | Out-Null
        }
        'multitone_440_880_1760_2s' {
            $harmonicNames = @('tone440', 'tone880', 'tone1760')
            foreach ($name in $harmonicNames) {
                $probe = Get-ProbeByName -Spec $Spec -Name $name
                Add-ProbeExpectationChecks -Checks $checks -Point $pointMap[$name] -Probe $probe -Prefix $name
            }

            $resolvedBins = @($harmonicNames | ForEach-Object { [int]$pointMap[$_].binIndex })
            $checks.Add((New-Check -Name 'multitone-distinct-harmonic-bins' -Passed (($resolvedBins | Select-Object -Unique).Count -eq 3) -Detail "resolvedBins=$($resolvedBins -join ', ').")) | Out-Null
            $checks.Add((New-Check -Name 'multitone-area-peak-frequency' -Passed (Test-AnyNear -Actual ([double]$area.peakFreqHz) -ExpectedValues ([double[]]$Spec.AreaProbe.AllowedPeakFrequencies) -Tolerance ([double]$Spec.AreaProbe.PeakFreqToleranceHz)) -Detail "peakFreqHz=$(Format-Decimal ([double]$area.peakFreqHz)); expected one harmonic +/- $(Format-Decimal ([double]$Spec.AreaProbe.PeakFreqToleranceHz)).")) | Out-Null
            $checks.Add((New-Check -Name 'multitone-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
        }
        'chirp_20_8000_3s' {
            $probeNames = @('early89', 'mid400', 'late1789')
            foreach ($name in $probeNames) {
                $probe = Get-ProbeByName -Spec $Spec -Name $name
                Add-ProbeExpectationChecks -Checks $checks -Point $pointMap[$name] -Probe $probe -Prefix $name
            }

            $checks.Add((New-Check -Name 'chirp-monotonic-frequency' -Passed ((([double]$pointMap['early89'].binHz) -lt ([double]$pointMap['mid400'].binHz)) -and (([double]$pointMap['mid400'].binHz) -lt ([double]$pointMap['late1789'].binHz))) -Detail "early=$(Format-Decimal ([double]$pointMap['early89'].binHz)); mid=$(Format-Decimal ([double]$pointMap['mid400'].binHz)); late=$(Format-Decimal ([double]$pointMap['late1789'].binHz)).")) | Out-Null
            $checks.Add((New-Check -Name 'chirp-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
            $checks.Add((New-Check -Name 'chirp-area-peak-frequency' -Passed (Test-AnyNear -Actual ([double]$area.peakFreqHz) -ExpectedValues ([double[]]$Spec.AreaProbe.AllowedPeakFrequencies) -Tolerance ([double]$Spec.AreaProbe.PeakFreqToleranceHz)) -Detail "peakFreqHz=$(Format-Decimal ([double]$area.peakFreqHz)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.AllowedPeakFrequencies[0])) +/- $(Format-Decimal ([double]$Spec.AreaProbe.PeakFreqToleranceHz)).")) | Out-Null
        }
        'impulse_train_2s' {
            $onNames = @('on100', 'on1000', 'on3000')
            $offNames = @('off100', 'off1000', 'off3000')
            foreach ($name in $onNames) {
                $probe = Get-ProbeByName -Spec $Spec -Name $name
                Add-ProbeExpectationChecks -Checks $checks -Point $pointMap[$name] -Probe $probe -Prefix $name
            }

            $onMagnitudes = @($onNames | ForEach-Object { [double]$pointMap[$_].magnitude })
            $offMagnitudes = @($offNames | ForEach-Object { [double]$pointMap[$_].magnitude })
            $flatnessRatio = ($onMagnitudes | Measure-Object -Maximum).Maximum / [Math]::Max(($onMagnitudes | Measure-Object -Minimum).Minimum, 1e-12)
            $checks.Add((New-Check -Name 'impulse-broadband-flatness' -Passed ($flatnessRatio -le 3.0) -Detail "flatnessRatio=$(Format-Decimal $flatnessRatio).")) | Out-Null
            $checks.Add((New-Check -Name 'impulse-on-off-contrast' -Passed ((($offMagnitudes | Measure-Object -Maximum).Maximum) -lt ((($onMagnitudes | Measure-Object -Minimum).Minimum) * 0.5)) -Detail "onMin=$(Format-Decimal (($onMagnitudes | Measure-Object -Minimum).Minimum)); offMax=$(Format-Decimal (($offMagnitudes | Measure-Object -Maximum).Maximum)).")) | Out-Null
            $checks.Add((New-Check -Name 'impulse-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
        }
        'silence_1s' {
            $pointMagnitudes = @('silent440', 'silent1000', 'silent2000') | ForEach-Object { [double]$pointMap[$_].magnitude }
            $tileMax = Get-TileMaxAbsValue -Tile $MagnitudeSession.RepresentativeTile
            $checks.Add((New-Check -Name 'silence-point-floor' -Passed ((($pointMagnitudes | Measure-Object -Maximum).Maximum) -lt 0.001) -Detail "pointMax=$(Format-Decimal (($pointMagnitudes | Measure-Object -Maximum).Maximum)).")) | Out-Null
            $checks.Add((New-Check -Name 'silence-area-floor' -Passed (([double]$area.maxMagnitude) -lt 0.001) -Detail "areaMax=$(Format-Decimal ([double]$area.maxMagnitude)).")) | Out-Null
            $checks.Add((New-Check -Name 'silence-tile-floor' -Passed ($tileMax -lt 0.001) -Detail "tileMax=$(Format-Decimal $tileMax).")) | Out-Null
        }
        'melodic_contour_pitch_eac_4s' {
            $noteNames = @('noteA4', 'noteC5', 'noteE5', 'noteA5')
            foreach ($name in $noteNames) {
                $probe = Get-ProbeByName -Spec $Spec -Name $name
                Add-ProbeExpectationChecks -Checks $checks -Point $pointMap[$name] -Probe $probe -Prefix $name
            }

            $checks.Add((New-Check -Name 'melodic-monotonic-contour' -Passed ((([double]$pointMap['noteA4'].binHz) -lt ([double]$pointMap['noteC5'].binHz)) -and (([double]$pointMap['noteC5'].binHz) -lt ([double]$pointMap['noteE5'].binHz)) -and (([double]$pointMap['noteE5'].binHz) -lt ([double]$pointMap['noteA5'].binHz))) -Detail "A4=$(Format-Decimal ([double]$pointMap['noteA4'].binHz)); C5=$(Format-Decimal ([double]$pointMap['noteC5'].binHz)); E5=$(Format-Decimal ([double]$pointMap['noteE5'].binHz)); A5=$(Format-Decimal ([double]$pointMap['noteA5'].binHz)).")) | Out-Null
            $checks.Add((New-Check -Name 'melodic-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
            $checks.Add((New-Check -Name 'melodic-area-peak-frequency' -Passed (Test-AnyNear -Actual ([double]$area.peakFreqHz) -ExpectedValues ([double[]]$Spec.AreaProbe.AllowedPeakFrequencies) -Tolerance ([double]$Spec.AreaProbe.PeakFreqToleranceHz)) -Detail "peakFreqHz=$(Format-Decimal ([double]$area.peakFreqHz)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.AllowedPeakFrequencies[0])) +/- $(Format-Decimal ([double]$Spec.AreaProbe.PeakFreqToleranceHz)).")) | Out-Null
        }
        'transient_burst_reassignment_2s' {
            $onNames = @('on700', 'on1700', 'on3500')
            $offNames = @('off700', 'off1700', 'off3500')
            foreach ($name in $onNames) {
                $probe = Get-ProbeByName -Spec $Spec -Name $name
                Add-ProbeExpectationChecks -Checks $checks -Point $pointMap[$name] -Probe $probe -Prefix $name
            }

            $onMagnitudes = @($onNames | ForEach-Object { [double]$pointMap[$_].magnitude })
            $offMagnitudes = @($offNames | ForEach-Object { [double]$pointMap[$_].magnitude })
            $checks.Add((New-Check -Name 'burst-on-off-contrast' -Passed ((($offMagnitudes | Measure-Object -Maximum).Maximum) -lt ((($onMagnitudes | Measure-Object -Minimum).Minimum) * 0.5)) -Detail "onMin=$(Format-Decimal (($onMagnitudes | Measure-Object -Minimum).Minimum)); offMax=$(Format-Decimal (($offMagnitudes | Measure-Object -Maximum).Maximum)).")) | Out-Null
            $checks.Add((New-Check -Name 'burst-area-peak-time' -Passed (Test-Near -Actual ([double]$area.peakTimeSec) -Expected ([double]$Spec.AreaProbe.ExpectedPeakTime) -Tolerance ([double]$Spec.AreaProbe.PeakTimeTolerance)) -Detail "peakTimeSec=$(Format-Decimal ([double]$area.peakTimeSec)); expected=$(Format-Decimal ([double]$Spec.AreaProbe.ExpectedPeakTime)).")) | Out-Null
            $checks.Add((New-Check -Name 'burst-area-peak-frequency' -Passed (Test-AnyNear -Actual ([double]$area.peakFreqHz) -ExpectedValues ([double[]]$Spec.AreaProbe.AllowedPeakFrequencies) -Tolerance ([double]$Spec.AreaProbe.PeakFreqToleranceHz)) -Detail "peakFreqHz=$(Format-Decimal ([double]$area.peakFreqHz)); expected burst harmonic +/- $(Format-Decimal ([double]$Spec.AreaProbe.PeakFreqToleranceHz)).")) | Out-Null
        }
        default {
            throw "No magnitude checks defined for fixture: $FixtureStem"
        }
    }

    return $checks.ToArray()
}

function Get-ModeConsistencyChecks {
    param(
        [string]$FixtureStem,
        [string]$ModeName,
        [object]$Spec,
        [object]$ModeSession,
        [object]$MagnitudeSession,
        [double]$PhaseUphaseTileDelta
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $checks.Add((New-Check -Name "${ModeName}-open-data-echo" -Passed ($ModeSession.OpenAnalysis.data -eq $ModeName) -Detail "openAnalysis.data=$($ModeSession.OpenAnalysis.data).")) | Out-Null
    $checks.Add((New-Check -Name "${ModeName}-tile-finite" -Passed (Test-TileFinite -Tile $ModeSession.RepresentativeTile) -Detail 'Representative tile values are finite.')) | Out-Null

    foreach ($pointResult in $ModeSession.PointQueries) {
        $probeName = $pointResult.Name
        $modePoint = $pointResult.Response
        $magnitudePoint = $MagnitudeSession.PointMap[$probeName]

        $checks.Add((New-Check -Name "${ModeName}-${probeName}-binding" -Passed ((([int]$modePoint.frameIndex) -eq ([int]$magnitudePoint.frameIndex)) -and (([int]$modePoint.binIndex) -eq ([int]$magnitudePoint.binIndex))) -Detail "mode=($($modePoint.frameIndex),$($modePoint.binIndex)); magnitude=($($magnitudePoint.frameIndex),$($magnitudePoint.binIndex)).")) | Out-Null
        $checks.Add((New-Check -Name "${ModeName}-${probeName}-magnitude-stable" -Passed (([Math]::Abs(([double]$modePoint.magnitude) - ([double]$magnitudePoint.magnitude)) -le 0.000001) -and ([Math]::Abs(([double]$modePoint.db) - ([double]$magnitudePoint.db)) -le 0.000001)) -Detail "modeMagnitude=$(Format-Decimal ([double]$modePoint.magnitude)); magnitudeMode=$(Format-Decimal ([double]$magnitudePoint.magnitude)).")) | Out-Null

        if ($ModeName -eq 'phase') {
            $checks.Add((New-Check -Name "phase-${probeName}-value-echo" -Passed ([Math]::Abs(([double]$modePoint.value) - ([double]$modePoint.phase)) -le 0.000001) -Detail "value=$(Format-Decimal ([double]$modePoint.value)); phase=$(Format-Decimal ([double]$modePoint.phase)).")) | Out-Null
            $checks.Add((New-Check -Name "phase-${probeName}-wrapped-range" -Passed (([Math]::Abs([double]$modePoint.value)) -le ([Math]::PI + 0.000001)) -Detail "value=$(Format-Decimal ([double]$modePoint.value)).")) | Out-Null
        }
        else {
            $checks.Add((New-Check -Name "uphase-${probeName}-value-echo" -Passed ([Math]::Abs(([double]$modePoint.value) - ([double]$modePoint.unwrappedPhase)) -le 0.000001) -Detail "value=$(Format-Decimal ([double]$modePoint.value)); unwrappedPhase=$(Format-Decimal ([double]$modePoint.unwrappedPhase)).")) | Out-Null
            $checks.Add((New-Check -Name "uphase-${probeName}-finite" -Passed ((-not [double]::IsNaN([double]$modePoint.value)) -and (-not [double]::IsInfinity([double]$modePoint.value))) -Detail "value=$(Format-Decimal ([double]$modePoint.value)).")) | Out-Null
        }
    }

    $modeArea = $ModeSession.AreaQuery
    $magnitudeArea = $MagnitudeSession.AreaQuery
    $checks.Add((New-Check -Name "${ModeName}-area-binding" -Passed ((([int]$modeArea.peakFrameIndex) -eq ([int]$magnitudeArea.peakFrameIndex)) -and (([int]$modeArea.peakBinIndex) -eq ([int]$magnitudeArea.peakBinIndex))) -Detail "modePeak=($($modeArea.peakFrameIndex),$($modeArea.peakBinIndex)); magnitudePeak=($($magnitudeArea.peakFrameIndex),$($magnitudeArea.peakBinIndex)).")) | Out-Null
    $checks.Add((New-Check -Name "${ModeName}-area-magnitude-stable" -Passed (([Math]::Abs(([double]$modeArea.maxMagnitude) - ([double]$magnitudeArea.maxMagnitude)) -le 0.000001) -and ([Math]::Abs(([double]$modeArea.maxDb) - ([double]$magnitudeArea.maxDb)) -le 0.000001)) -Detail "modeMaxMagnitude=$(Format-Decimal ([double]$modeArea.maxMagnitude)); magnitudeMode=$(Format-Decimal ([double]$magnitudeArea.maxMagnitude)).")) | Out-Null

    if ($ModeName -eq 'phase') {
        $checks.Add((New-Check -Name 'phase-area-value-echo' -Passed ([Math]::Abs(([double]$modeArea.peakValue) - ([double]$modeArea.peakPhase)) -le 0.000001) -Detail "peakValue=$(Format-Decimal ([double]$modeArea.peakValue)); peakPhase=$(Format-Decimal ([double]$modeArea.peakPhase)).")) | Out-Null
        $checks.Add((New-Check -Name 'phase-area-wrapped-range' -Passed (([Math]::Abs([double]$modeArea.peakValue)) -le ([Math]::PI + 0.000001)) -Detail "peakValue=$(Format-Decimal ([double]$modeArea.peakValue)).")) | Out-Null
    }
    else {
        $checks.Add((New-Check -Name 'uphase-area-value-echo' -Passed ([Math]::Abs(([double]$modeArea.peakValue) - ([double]$modeArea.peakUnwrappedPhase)) -le 0.000001) -Detail "peakValue=$(Format-Decimal ([double]$modeArea.peakValue)); peakUnwrappedPhase=$(Format-Decimal ([double]$modeArea.peakUnwrappedPhase)).")) | Out-Null
        $checks.Add((New-Check -Name 'uphase-area-finite' -Passed ((-not [double]::IsNaN([double]$modeArea.peakValue)) -and (-not [double]::IsInfinity([double]$modeArea.peakValue))) -Detail "peakValue=$(Format-Decimal ([double]$modeArea.peakValue)).")) | Out-Null
        if ($Spec.RequirePhaseUphaseTileDelta) {
            $checks.Add((New-Check -Name 'uphase-tile-divergence' -Passed ($PhaseUphaseTileDelta -gt 0.001) -Detail "maxAbsDeltaVsPhase=$(Format-Decimal $PhaseUphaseTileDelta).")) | Out-Null
        }
    }

    return $checks.ToArray()
}

function Get-ModeDerivedObservations {
    param(
        [object]$Session,
        [object]$Spec,
        [double]$PhaseUphaseTileDelta
    )

    $primaryPoint = $Session.PointMap[$Spec.PrimaryPointName]
    $pointObservations = foreach ($pointResult in $Session.PointQueries) {
        [pscustomobject][ordered]@{
            name = $pointResult.Name
            label = $pointResult.Label
            requestedTimeSec = $pointResult.Query.Time
            requestedFreqHz = $pointResult.Query.Freq
            frameIndex = $pointResult.Response.frameIndex
            frameTimeSec = $pointResult.Response.frameTimeSec
            binIndex = $pointResult.Response.binIndex
            binHz = $pointResult.Response.binHz
            value = $pointResult.Response.value
            magnitude = $pointResult.Response.magnitude
            db = $pointResult.Response.db
            phase = $pointResult.Response.phase
            unwrappedPhase = $pointResult.Response.unwrappedPhase
        }
    }

    $derived = [ordered]@{
        primaryProbeName = $Spec.PrimaryPointName
        pointObservations = @($pointObservations)
        primaryPoint = [ordered]@{
            frameIndex = $primaryPoint.frameIndex
            frameTimeSec = $primaryPoint.frameTimeSec
            binIndex = $primaryPoint.binIndex
            binHz = $primaryPoint.binHz
            value = $primaryPoint.value
            magnitude = $primaryPoint.magnitude
            db = $primaryPoint.db
            phase = $primaryPoint.phase
            unwrappedPhase = $primaryPoint.unwrappedPhase
        }
        areaPeak = [ordered]@{
            frameIndex = $Session.AreaQuery.peakFrameIndex
            binIndex = $Session.AreaQuery.peakBinIndex
            timeSec = $Session.AreaQuery.peakTimeSec
            freqHz = $Session.AreaQuery.peakFreqHz
            peakValue = $Session.AreaQuery.peakValue
            maxMagnitude = $Session.AreaQuery.maxMagnitude
            maxDb = $Session.AreaQuery.maxDb
            peakPhase = $Session.AreaQuery.peakPhase
            peakUnwrappedPhase = $Session.AreaQuery.peakUnwrappedPhase
        }
        representativeTile = [ordered]@{
            frameStart = $Session.RepresentativeTile.frameStart
            frameCount = $Session.RepresentativeTile.frameCount
            viewBinCount = $Session.RepresentativeTile.binCount
            maxAbsValue = (Get-TileMaxAbsValue -Tile $Session.RepresentativeTile)
        }
    }

    if ($Session.Mode -eq 'phase' -or $Session.Mode -eq 'uphase') {
        $derived.phaseUphaseTileMaxAbsDelta = $PhaseUphaseTileDelta
    }

    $derivedSession = $derived
    return $derivedSession
}

function Get-SummaryClassification {
    param(
        [hashtable]$ModeResults
    )

    $statuses = @($ModeResults.Values | ForEach-Object { $_.Classification.Status })
    if ($statuses -contains 'mismatch') {
        $failedModes = @($ModeResults.GetEnumerator() | Where-Object { $_.Value.Classification.Status -eq 'mismatch' } | ForEach-Object { $_.Key })
        return [pscustomobject]@{
            Status = 'mismatch'
            Reason = "Mode mismatches present: $($failedModes -join ', ')."
        }
    }

    if ($statuses -contains 'close-enough') {
        $softModes = @($ModeResults.GetEnumerator() | Where-Object { $_.Value.Classification.Status -eq 'close-enough' } | ForEach-Object { $_.Key })
        return [pscustomobject]@{
            Status = 'close-enough'
            Reason = "All required checks passed, but advisory gaps remain in: $($softModes -join ', ')."
        }
    }

    return [pscustomobject]@{
        Status = 'match'
        Reason = 'All strict magnitude, phase, and unwrapped-phase checks passed.'
    }
}

if (-not (Test-Path $WorkerExe)) {
    throw "Worker executable not found: $WorkerExe"
}
if (-not (Test-Path $CliRoot)) {
    throw "CLI root not found: $CliRoot"
}

$fixtureSpecs = Get-FixtureSpecs
$workerHash = (Get-FileHash $WorkerExe -Algorithm SHA256).Hash
$analysisConfigBase = @{
    Window = 2048
    Hop = 512
    Channel = 0
    Overlap = 0.75
    WinFunc = 'hann'
    FScale = 'log'
    StartHz = 80.0
    StopHz = 4000.0
    Gain = 1.0
    DRange = 120.0
    Limit = 0.0
}

$null = New-Item -ItemType Directory -Path $ComparisonRoot -Force

foreach ($fixtureName in $FixtureNames) {
    $fixturePath = Join-Path $FixturesDir $fixtureName
    if (-not (Test-Path $fixturePath)) {
        throw "Fixture not found: $fixturePath"
    }

    $fixtureStem = [System.IO.Path]::GetFileNameWithoutExtension($fixtureName)
    if (-not $fixtureSpecs.ContainsKey($fixtureStem)) {
        throw "No query spec defined for fixture: $fixtureStem"
    }

    $spec = $fixtureSpecs[$fixtureStem]
    $packDir = Join-Path $ComparisonRoot $fixtureStem
    $null = New-Item -ItemType Directory -Path $packDir -Force

    $fixtureHash = (Get-FileHash $fixturePath -Algorithm SHA256).Hash
    $analysisIdBase = $fixtureStem.Replace('-', '_')
    $relativeInput = 'build\\x64\\' + $fixtureName
    $transcriptLines = New-Object System.Collections.Generic.List[string]
    $process = $null

    try {
        $process = Start-WorkerSession
        $modeSessions = @{}
        foreach ($modeName in (Get-ModeNames)) {
            $modeSessions[$modeName] = Invoke-ModeSession -Process $process -TranscriptLines $transcriptLines -AnalysisIdBase $analysisIdBase -RelativeInput $relativeInput -Spec $spec -BaseAnalysisConfig $analysisConfigBase -ModeName $modeName
        }

        $quitCall = Invoke-RecordedCommand -Process $process -TranscriptLines $transcriptLines -CommandObject ([ordered]@{ cmd = 'quit' })

        $phaseUphaseTileDelta = Get-MaxAbsTileDelta -LeftTile $modeSessions['phase'].RepresentativeTile -RightTile $modeSessions['uphase'].RepresentativeTile

        $magnitudeChecks = Get-MagnitudeChecks -FixtureStem $fixtureStem -Spec $spec -MagnitudeSession $modeSessions['magnitude']
        $modeSessions['magnitude']['Checks'] = $magnitudeChecks
        $modeSessions['magnitude']['Classification'] = Get-CheckClassification -Checks $magnitudeChecks -SuccessReason 'All fixture-specific magnitude checks passed against the stricter profile.'
        $modeSessions['magnitude']['DerivedObservations'] = Get-ModeDerivedObservations -Session $modeSessions['magnitude'] -Spec $spec -PhaseUphaseTileDelta $phaseUphaseTileDelta

        foreach ($modeName in @('phase', 'uphase')) {
            $modeChecks = Get-ModeConsistencyChecks -FixtureStem $fixtureStem -ModeName $modeName -Spec $spec -ModeSession $modeSessions[$modeName] -MagnitudeSession $modeSessions['magnitude'] -PhaseUphaseTileDelta $phaseUphaseTileDelta
            $successReason = if ($modeName -eq 'phase') { 'Wrapped-phase queries stay on the same canonical magnitude binding and value echoes the wrapped phase field.' } else { 'Unwrapped-phase queries stay on the same canonical magnitude binding and value echoes the unwrapped phase field.' }
            $modeSessions[$modeName]['Checks'] = $modeChecks
            $modeSessions[$modeName]['Classification'] = Get-CheckClassification -Checks $modeChecks -SuccessReason $successReason
            $modeSessions[$modeName]['DerivedObservations'] = Get-ModeDerivedObservations -Session $modeSessions[$modeName] -Spec $spec -PhaseUphaseTileDelta $phaseUphaseTileDelta
        }

        $summaryClassification = Get-SummaryClassification -ModeResults $modeSessions

        $modeManifest = [ordered]@{}
        foreach ($modeName in (Get-ModeNames)) {
            $modeSession = $modeSessions[$modeName]
            $modeManifest[$modeName] = [ordered]@{
                analysisConfig = $modeSession.AnalysisConfig
                classification = $modeSession.Classification.Status
                classificationReason = $modeSession.Classification.Reason
                checks = @($modeSession.Checks)
                derivedObservations = $modeSession.DerivedObservations
                responses = [ordered]@{
                    openAnalysis = $modeSession.OpenAnalysis
                    pointQueries = @($modeSession.PointQueries | ForEach-Object {
                        [ordered]@{
                            name = $_.Name
                            label = $_.Label
                            query = $_.Query
                            response = $_.Response
                        }
                    })
                    representativeTile = $modeSession.RepresentativeTile
                    areaQuery = $modeSession.AreaQuery
                    closeAnalysis = $modeSession.CloseAnalysis
                }
            }
        }

        $manifest = [ordered]@{
            fixtureName = $fixtureStem
            fixturePath = $fixturePath
            fixtureHashSha256 = $fixtureHash
            workerExe = $WorkerExe
            workerHashSha256 = $workerHash
            analysisConfigBase = $analysisConfigBase
            queryProfile = $spec
            referenceCoverage = [ordered]@{
                ffmpegModes = @('magnitude', 'phase', 'uphase')
                audacityModes = @('magnitude')
                ffmpegPack = "research/ffmpeg/$fixtureStem"
                audacityPack = "research/audacity/$fixtureStem"
            }
            phaseUphaseTileMaxAbsDelta = $phaseUphaseTileDelta
            classification = $summaryClassification.Status
            classificationReason = $summaryClassification.Reason
            modes = $modeManifest
            responses = [ordered]@{
                quit = $quitCall.Response
            }
        }

        Write-Utf8NoBom -Path (Join-Path $packDir 'manifest.json') -Content (($manifest | ConvertTo-Json -Depth 40) + [Environment]::NewLine)
        Write-Utf8NoBom -Path (Join-Path $packDir 'session-transcript.jsonl') -Content (($transcriptLines -join [Environment]::NewLine) + [Environment]::NewLine)
        Write-Utf8NoBom -Path (Join-Path $packDir 'input-sha256.txt') -Content ((Get-FileHash $fixturePath -Algorithm SHA256 | Format-List Algorithm, Hash, Path | Out-String))

        $readmeLines = @(
            "# SpectrumCore $fixtureStem Comparison Pack",
            '',
            ("Date: {0}" -f (Get-Date -Format 'yyyy-MM-dd')),
            ('Fixture: `{0}`' -f $fixturePath),
            ('Fixture SHA256: `{0}`' -f $fixtureHash),
            '',
            '## Runtime',
            '',
            ('- Worker: `{0}`' -f $WorkerExe),
            ('- Worker SHA256: `{0}`' -f $workerHash),
            ('- Analysis tuple: `window=2048`, `hop=512`, `overlap=0.75`, `win_func=hann`, `data={magnitude,phase,uphase}`, `fscale=log`, `start=80`, `stop=4000`, `gain=1`, `drange=120`, `limit=0`.'),
            '',
            '## Saved Artifacts',
            '',
            '- `manifest.json`',
            '- `session-transcript.jsonl`',
            '- `input-sha256.txt`',
            '',
            '## Summary Classification',
            '',
            ('- Status: `{0}`' -f $summaryClassification.Status),
            ('- Reason: {0}' -f $summaryClassification.Reason),
            ('- Phase vs uphase representative-tile max abs delta: `{0}`.' -f (Format-Decimal $phaseUphaseTileDelta)),
            '',
            '## Mode Verdicts',
            ''
        )

        foreach ($modeName in (Get-ModeNames)) {
            $modeSession = $modeSessions[$modeName]
            $primaryPoint = $modeSession.PointMap[$spec.PrimaryPointName]
            $area = $modeSession.AreaQuery
            $readmeLines += @(
                ('- `{0}`: `{1}` - {2}' -f $modeName, $modeSession.Classification.Status, $modeSession.Classification.Reason),
                ('- `{0}` primary `{1}` -> frame `{2}`, bin `{3}`, `{4}` Hz, value `{5}`, magnitude `{6}`.' -f $modeName, $spec.PrimaryPointName, $primaryPoint.frameIndex, $primaryPoint.binIndex, (Format-Decimal ([double]$primaryPoint.binHz)), (Format-Decimal ([double]$primaryPoint.value)), (Format-Decimal ([double]$primaryPoint.magnitude))),
                ('- `{0}` area peak -> frame `{1}`, bin `{2}`, `{3}` s, `{4}` Hz.' -f $modeName, $area.peakFrameIndex, $area.peakBinIndex, (Format-Decimal ([double]$area.peakTimeSec)), (Format-Decimal ([double]$area.peakFreqHz)))
            )
        }

        $readmeLines += @(
            '',
            '## Strict Checks',
            '',
            ('- Magnitude check count: `{0}`.' -f $modeSessions['magnitude'].Checks.Count),
            ('- Phase check count: `{0}`.' -f $modeSessions['phase'].Checks.Count),
            ('- Uphase check count: `{0}`.' -f $modeSessions['uphase'].Checks.Count),
            '',
            '## Reference Packs',
            '',
            ('- FFmpeg: `{0}` (magnitude, phase, uphase rasters).' -f $manifest.referenceCoverage.ffmpegPack),
            ('- Audacity: `{0}` (magnitude-style spectrogram reference only).' -f $manifest.referenceCoverage.audacityPack)
        )

        if ($fixtureStem -eq 'sine440_1s_mono_44k') {
            $readmeLines += @(
                '',
                '## Historical Mapping',
                '',
                '- This is the canonical normalized R5A replacement for the older `comparison\test_sine440` special-case pack.',
                '- The historical baseline is retained for provenance, but new automation should treat this directory as the canonical sine fixture pack.'
            )
        }

        Write-Utf8NoBom -Path (Join-Path $packDir 'README.md') -Content (($readmeLines -join [Environment]::NewLine) + [Environment]::NewLine)
    }
    finally {
        Stop-WorkerSession -Process $process
    }
}

Get-ChildItem $ComparisonRoot -Directory |
    Where-Object Name -in ($FixtureNames | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) |
    Select-Object Name |
    Sort-Object Name |
    Format-Table -AutoSize