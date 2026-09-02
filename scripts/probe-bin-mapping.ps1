<#
BM1.1 (docs/spectrum-bin-mapping, F-0052): reproducible bin-mapping probe.

Prints the frequency-axis measurements from plan §2.4 on the live worker and the
one-shot CLI: tone fixture sine440 at zeroPaddingFactor 1/2/4 — point-query,
get-tile peak band (binsB64 decoded), default-view sourceBinCount, area-query.

Run it BEFORE the fix to capture the "shifted axis" artifact, and again AFTER
rebuilding the exes (BM3.3) to prove the shift is gone. The probe only measures;
it never rebuilds.

Usage:
  pwsh -File scripts/probe-bin-mapping.ps1            # dev build exes
  pwsh -File scripts/probe-bin-mapping.ps1 -WorkerExe <path> -OneShotExe <path>
#>
param(
    [string]$WorkerExe = '',
    [string]$OneShotExe = '',
    [string]$Fixture = '',
    [string]$VendorWorkerExe = ''
)

$ErrorActionPreference = 'Stop'
# Invariant culture: dots in numbers regardless of the host locale (the artifact is diffed).
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir = Split-Path -Parent $ScriptDir
$BuildDir = Join-Path $RepoDir 'build\win64'
if ($WorkerExe -eq '') { $WorkerExe = Join-Path $BuildDir 'SpectrumCoreFftwWorkerProbe.exe' }
if ($OneShotExe -eq '') { $OneShotExe = Join-Path $BuildDir 'SpectrumCore.exe' }
if ($Fixture -eq '') { $Fixture = Join-Path $RepoDir 'tests\fixtures\sine440_1s_mono_44k.wav' }
if ($VendorWorkerExe -eq '') {
    $VendorWorkerExe = Join-Path (Split-Path -Parent (Split-Path -Parent $RepoDir)) 'KKMindWave\MindWaveCore\server\vendor\spectrumcore\win64\SpectrumCoreFftwWorkerProbe.exe'
    if (-not (Test-Path -LiteralPath $VendorWorkerExe)) {
        $VendorWorkerExe = 'c:\projects\KKMindWave\MindWaveCore\server\vendor\spectrumcore\win64\SpectrumCoreFftwWorkerProbe.exe'
    }
}

foreach ($p in @($WorkerExe, $OneShotExe, $Fixture)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "missing: $p" }
}
$FixtureAbs = (Resolve-Path -LiteralPath $Fixture).Path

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

function Decode-BinsB64([string]$b64, [int]$frameCount, [int]$binCount) {
    $bytes = [Convert]::FromBase64String($b64)
    if ($bytes.Length -ne $frameCount * $binCount * 4) {
        throw "binsB64 length $($bytes.Length) != $frameCount x $binCount x 4"
    }
    $vals = New-Object 'single[]' ($frameCount * $binCount)
    [Buffer]::BlockCopy($bytes, 0, $vals, 0, $bytes.Length)
    return $vals
}

Write-Host '== probe-bin-mapping (F-0052) =='
Write-Host ("date       : {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))
Write-Host ("fixture    : {0}" -f $FixtureAbs)
Write-Host ("workerExe  : {0}" -f $WorkerExe)
Write-Host ("             sha256 {0}" -f (Get-FileHash -LiteralPath $WorkerExe -Algorithm SHA256).Hash.ToLower())
Write-Host ("oneShotExe : {0}" -f $OneShotExe)
Write-Host ("             sha256 {0}" -f (Get-FileHash -LiteralPath $OneShotExe -Algorithm SHA256).Hash.ToLower())
if (Test-Path -LiteralPath $VendorWorkerExe) {
    Write-Host ("vendorExe  : {0}" -f $VendorWorkerExe)
    Write-Host ("             sha256 {0}" -f (Get-FileHash -LiteralPath $VendorWorkerExe -Algorithm SHA256).Hash.ToLower())
} else {
    Write-Host ("vendorExe  : NOT FOUND ({0})" -f $VendorWorkerExe)
}

# --- worker: window 2048, hop 512, stop 4000, zeroPaddingFactor 1/2/4 ---
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $WorkerExe
$psi.WorkingDirectory = $ScriptDir
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$proc = [System.Diagnostics.Process]::Start($psi)
$proc.StandardInput.NewLine = "`n"
try {
    $pingR = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'ping' })
    if (($null -eq $pingR) -or (-not $pingR.ok)) { throw 'worker ping failed' }

    foreach ($zp in @(1, 2, 4)) {
        $aid = "bm-zp$zp"
        Write-Host ''
        Write-Host ("-- worker window=2048 hop=512 stop=4000 zeroPaddingFactor={0} --" -f $zp)
        $open = Invoke-WorkerCmd $proc ([ordered]@{
            cmd = 'open-analysis'; analysisId = $aid; input = $FixtureAbs
            window = 2048; hop = 512; channel = 0; stop = 4000.0
            zeroPaddingFactor = $zp
        })
        if (($null -eq $open) -or (-not $open.ok)) { throw "open-analysis zp=$zp failed: $($open.error)" }
        Write-Host ("open       : fftLength={0} binCount={1} frameCount={2} sampleRate={3}" -f `
            $open.fftLength, $open.binCount, $open.frameCount, $open.sampleRate)

        $pq = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'point-query'; analysisId = $aid; timeSec = 0.5; frequencyHz = 440.0 })
        if (-not $pq.ok) { throw "point-query zp=$zp failed" }
        Write-Host ("point-query(440 @0.5s) : binIndex={0} binHz={1:f3} db={2:f2}" -f $pq.binIndex, $pq.binHz, $pq.db)

        $mid = [int]([int]$open.frameCount / 2)

        # 16 view bins over 0..4000: ~267 Hz per step, enough to separate 440 from 880.
        # (8 bins put both in one 571-Hz cell and the x2 shift is invisible in this row.)
        $t8 = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = $aid; frameStart = $mid; frameCount = 1; viewBinCount = 16 })
        if (-not $t8.ok) { throw "get-tile(16) zp=$zp failed" }
        $vals = Decode-BinsB64 $t8.binsB64 ([int]$t8.emittedFrameCount) ([int]$t8.binCount)
        $peakBin = 0
        for ($i = 1; $i -lt $t8.binCount; $i++) { if ($vals[$i] -gt $vals[$peakBin]) { $peakBin = $i } }
        $freqs = @($t8.binFrequenciesHz)
        Write-Host ("get-tile(viewBinCount=16, frame {0}) : peakBin={1} labelHz={2:f1} (bin centers: {3})" -f `
            $mid, $peakBin, [double]$freqs[$peakBin], (($freqs | ForEach-Object { '{0:f0}' -f [double]$_ }) -join ','))

        $td = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'get-tile'; analysisId = $aid; frameStart = $mid; frameCount = 1 })
        if (-not $td.ok) { throw "get-tile(default) zp=$zp failed" }
        Write-Host ("get-tile(default view)  : binCount={0} sourceBinCount={1}" -f $td.binCount, $td.sourceBinCount)

        $aq = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'area-query'; analysisId = $aid; timeStartSec = 0.45; timeEndSec = 0.55; freqStartHz = 0.0; freqEndHz = 4000.0 })
        if (-not $aq.ok) { throw "area-query zp=$zp failed" }
        Write-Host ("area-query(0..4000 Hz)  : binStart={0} binEnd={1} peakFreqHz={2:f2} maxDb={3:f2}" -f `
            $aq.binStart, $aq.binEnd, $aq.peakFreqHz, $aq.maxDb)

        $null = Invoke-WorkerCmd $proc ([ordered]@{ cmd = 'close-analysis'; analysisId = $aid })
    }
} finally {
    try { $proc.StandardInput.Close() } catch {}
    if (-not $proc.WaitForExit(3000)) { $proc.Kill() }
}

# --- one-shot CLI: window 1024, zero-padding 1/2 (plan §2.4) ---
foreach ($zp in @(1, 2)) {
    Write-Host ''
    Write-Host ("-- one-shot window=1024 zero-padding={0} --" -f $zp)
    $out = & $OneShotExe --input $FixtureAbs --window 1024 --zero-padding $zp 2>$null
    $header = $null
    $frames = @{}
    foreach ($ln in $out) {
        if ($ln -match '"type":"header"') { $header = $ln | ConvertFrom-Json }
        elseif ($ln -match '"type":"frame"') {
            $o = $ln | ConvertFrom-Json
            $frames[[int]$o.frameIndex] = $o.bins
        }
    }
    if (($null -eq $header) -or ($frames.Count -lt 1)) { throw "one-shot zp=${zp}: no header/frames" }
    $midF = [int]($frames.Count / 2)
    $bins = @($frames[$midF])
    $peakBin = 0
    for ($i = 1; $i -lt $bins.Count; $i++) { if ([double]$bins[$i] -gt [double]$bins[$peakBin]) { $peakBin = $i } }
    $label = [double](@($header.binFrequenciesHz)[$peakBin])
    Write-Host ("header     : binCount={0} sampleRate={1}" -f $header.binCount, $header.sampleRate)
    Write-Host ("frame {0}   : peakBin={1} label={2:f2} Hz" -f $midF, $peakBin, $label)
}

Write-Host ''
Write-Host '== done =='
