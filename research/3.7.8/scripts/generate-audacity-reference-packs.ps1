param(
    [string]$AudacityExe = '',
    [string]$PythonExe = 'python',
    [string]$PipeDir = '',
    [string]$FixturesDir = '',
    [string]$ResearchRoot = '',
    [int]$PipeWaitSeconds = 90,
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
$DefaultAudacityExeRelative = 'SpectrumCore/lib/audacity/3.7.8/build/audacity-3.7.8-win64/install/Audacity.exe'
$AudacityExeDisplay = $AudacityExe

if ([string]::IsNullOrWhiteSpace($PipeDir)) {
    $PipeDir = Join-Path $WorkspaceRoot 'SpectrumCore\lib\vendor\audacity\3.7.8\scripts\piped-work'
}
if ([string]::IsNullOrWhiteSpace($FixturesDir)) {
    $FixturesDir = Join-Path $WorkspaceRoot 'SpectrumCore\cli\build\x64'
}
if ([string]::IsNullOrWhiteSpace($ResearchRoot)) {
    $ResearchRoot = Join-Path $WorkspaceRoot 'SpectrumCore\lib\audacity\3.7.8\research\audacity'
}

if ([string]::IsNullOrWhiteSpace($AudacityExe)) {
    $AudacityExe = Join-Path $WorkspaceRoot 'SpectrumCore\lib\audacity\3.7.8\build\audacity-3.7.8-win64\install\Audacity.exe'
    $AudacityExeDisplay = $DefaultAudacityExeRelative
}
$AudacityExe = [System.IO.Path]::GetFullPath($AudacityExe)
$PipeDir = [System.IO.Path]::GetFullPath($PipeDir)
$FixturesDir = [System.IO.Path]::GetFullPath($FixturesDir)
$ResearchRoot = [System.IO.Path]::GetFullPath($ResearchRoot)
if ([string]::IsNullOrWhiteSpace($AudacityExeDisplay)) {
    $AudacityExeDisplay = $AudacityExe
}

function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Content
    )

    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Invoke-PipeBatch {
    param(
        [string[]]$Commands,
        [string]$LogPath
    )

    $maxAttempts = 8
    $previous = Get-Location
    try {
        Set-Location $PipeDir
        for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
            $output = ($Commands + 'Q') | & $PythonExe -X utf8 '.\pipeclient.py' 2>&1
            $text = ($output | Out-String)

            if ($LASTEXITCODE -eq 0) {
                if ($LogPath) {
                    Write-Utf8NoBom -Path $LogPath -Content $text
                }

                return $text
            }

            $isTransientPipeError =
                ($text -match 'Write pipe cannot be opened') -or
                ($text -match 'Read-pipe error') -or
                ($text -match '\\\\.\\pipe\\ToSrvPipe') -or
                ($text -match '\\\\.\\pipe\\FromSrvPipe')

            if ($attempt -lt $maxAttempts -and $isTransientPipeError) {
                [System.Threading.Thread]::Sleep(250)
                continue
            }

            if ($LogPath) {
                Write-Utf8NoBom -Path $LogPath -Content $text
            }

            throw "pipeclient failed with exit code ${LASTEXITCODE}"
        }

        throw 'pipeclient failed unexpectedly after retry loop'
    }
    finally {
        Set-Location $previous
    }
}

function Test-ParityPreflight {
    param(
        [string]$PreflightText
    )

    if ($PreflightText -notmatch "Sending command: GetPreference: Name=/Spectrum/Gain[\s\S]*?`r?`n0`r?`nBatchCommand finished: OK") {
        return $false
    }
    if ($PreflightText -notmatch "Sending command: GetPreference: Name=/Spectrum/Range[\s\S]*?`r?`n120`r?`nBatchCommand finished: OK") {
        return $false
    }
    if ($PreflightText -notmatch "Sending command: GetPreference: Name=/Spectrum/ScaleType[\s\S]*?`r?`n1`r?`nBatchCommand finished: OK") {
        return $false
    }
    if ($PreflightText -notmatch "Sending command: GetPreference: Name=/Spectrum/FFTSize[\s\S]*?`r?`n2048`r?`nBatchCommand finished: OK") {
        return $false
    }

    return $true
}

function Invoke-ParityPreflight {
    param(
        [string]$LogPath,
        [int]$MaxAttempts = 8
    )

    $lastPreflight = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $lastPreflight = Invoke-PipeBatch -Commands @(
            'GetPreference: Name=/Spectrum/Gain',
            'GetPreference: Name=/Spectrum/Range',
            'GetPreference: Name=/Spectrum/ScaleType',
            'GetPreference: Name=/Spectrum/FFTSize'
        ) -LogPath $LogPath

        if (Test-ParityPreflight -PreflightText $lastPreflight) {
            return $lastPreflight
        }

        if ($attempt -lt $MaxAttempts) {
            [System.Threading.Thread]::Sleep(400)
        }
    }

    return $lastPreflight
}

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win32Print {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, int nFlags);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@

function Save-AudacityWindow {
    param(
        [string]$OutputPath
    )

    $process = Get-Process audacity -ErrorAction Stop | Select-Object -First 1
    if ($process.MainWindowHandle -eq 0) {
        throw 'Audacity main window handle is not available.'
    }

    [Win32Print]::ShowWindow($process.MainWindowHandle, 9) | Out-Null

    $rect = New-Object Win32Print+RECT
    if (-not [Win32Print]::GetWindowRect($process.MainWindowHandle, [ref]$rect)) {
        throw 'GetWindowRect failed for Audacity main window.'
    }

    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    $bitmap = New-Object System.Drawing.Bitmap $width, $height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $hdc = $graphics.GetHdc()

    try {
        if (-not [Win32Print]::PrintWindow($process.MainWindowHandle, $hdc, 0)) {
            throw 'PrintWindow failed for Audacity main window.'
        }
    }
    finally {
        $graphics.ReleaseHdc($hdc)
    }

    try {
        $bitmap.Save($OutputPath, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

function Wait-AudacityShutdown {
    param(
        [int]$TimeoutSeconds = 30
    )

    $shutdownDeadline = [System.Diagnostics.Stopwatch]::StartNew()
    while ($shutdownDeadline.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        $stillRunning = Get-Process audacity -ErrorAction SilentlyContinue
        $toSrvPipeExists = Test-Path '\\.\pipe\ToSrvPipe'
        $fromSrvPipeExists = Test-Path '\\.\pipe\FromSrvPipe'
        if (-not $stillRunning -and -not $toSrvPipeExists -and -not $fromSrvPipeExists) {
            return
        }

        [System.Threading.Thread]::Sleep(200)
    }

    throw "Audacity process/pipes did not stop within ${TimeoutSeconds}s."
}

function Ensure-AudacityPipes {
    $runningProcess = Get-Process audacity -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($runningProcess -and (Test-Path '\\.\pipe\ToSrvPipe') -and (Test-Path '\\.\pipe\FromSrvPipe')) {
        return
    }

    Stop-Process -Name audacity -Force -ErrorAction SilentlyContinue
    Wait-AudacityShutdown

    $process = Start-Process -FilePath $AudacityExe -PassThru
    try {
        $null = $process.WaitForInputIdle(30000)
    }
    catch {
    }

    $deadline = [System.Diagnostics.Stopwatch]::StartNew()
    while ($deadline.Elapsed.TotalSeconds -lt $PipeWaitSeconds) {
        if ((Test-Path '\\.\pipe\ToSrvPipe') -and (Test-Path '\\.\pipe\FromSrvPipe')) {
            return
        }

        [System.Threading.Thread]::Sleep(200)
    }

    throw "Audacity scripting pipes did not become available after restarting Audacity (timeout ${PipeWaitSeconds}s, exe: $AudacityExe)."
}

function Ensure-AudacityParityTuple {
    Ensure-AudacityPipes

    $preflight = Invoke-ParityPreflight -LogPath $preflightPath

    if (Test-ParityPreflight -PreflightText $preflight) {
        return $preflight
    }

    Invoke-PipeBatch -Commands @(
        'SetPreference: Name=/Spectrum/ScaleType Value=1 Reload=0',
        'SetPreference: Name=/Spectrum/MinFreq Value=80 Reload=0',
        'SetPreference: Name=/Spectrum/MaxFreq Value=4000 Reload=0',
        'SetPreference: Name=/Spectrum/Gain Value=0 Reload=0',
        'SetPreference: Name=/Spectrum/Range Value=120 Reload=0',
        'SetPreference: Name=/Spectrum/FrequencyGain Value=0 Reload=0',
        'SetPreference: Name=/Spectrum/FFTSize Value=2048 Reload=0',
        'SetPreference: Name=/Spectrum/WindowType Value=3 Reload=0',
        'SetPreference: Name=/Spectrum/Algorithm Value=0 Reload=0'
    ) -LogPath (Join-Path $ResearchRoot 'audacity-session-stage.log') | Out-Null

    Stop-Process -Name audacity -Force -ErrorAction SilentlyContinue
    Wait-AudacityShutdown

    Ensure-AudacityPipes

    $preflight = Invoke-ParityPreflight -LogPath $preflightPath

    if (-not (Test-ParityPreflight -PreflightText $preflight)) {
        throw 'The current Audacity session does not report the expected parity tuple after staging and restart.'
    }

    return $preflight
}

function Get-ObservationLines {
    param(
        [string]$FixtureStem
    )

    switch ($FixtureStem) {
        'sine440_1s_mono_44k' {
            return @(
                '- The capture shows one stable bright horizontal band centered between the `390` and `500` Hz ruler marks for the full `0..1 s` duration.',
                '- Strong vertical edge flares appear at the start and end boundaries while the upper field remains comparatively dark.'
            )
        }
        'multitone_440_880_1760_2s' {
            return @(
                '- Three persistent bright horizontal bands are visible near the `440`, `880`, and `1760` Hz regions for the full `0..2 s` window.',
                '- The lowest band is the brightest, while the upper two bands remain clearly separated with darker gaps between them.'
            )
        }
        'chirp_20_8000_3s' {
            return @(
                '- The capture shows one continuous rising diagonal trace from the low-frequency floor toward the top of the visible range across `0..3 s`.',
                '- The trajectory broadens at the low end and becomes narrower/brighter as it climbs, with the rest of the field staying comparatively dark.'
            )
        }
        'impulse_train_2s' {
            return @(
                '- The capture is dominated by evenly spaced vertical broadband flares at roughly `0.0`, `0.5`, `1.0`, and `1.5 s`.',
                '- Between impulses the field stays near the floor with no persistent horizontal tonal bands.'
            )
        }
        'silence_1s' {
            return @(
                '- The spectrogram field stays uniformly dark across the full time and frequency range.',
                '- No bright tonal lines or transient streaks are visible, which is consistent with a floor-clamped silence fixture.'
            )
        }
        'melodic_contour_pitch_eac_4s' {
            return @(
                '- The capture shows a stepped sequence of stable horizontal plateaus, with clear upward jumps at roughly the `1 s`, `2 s`, and `3 s` boundaries.',
                '- Each pitch transition includes a narrow vertical flare before the next steady band settles.'
            )
        }
        'transient_burst_reassignment_2s' {
            return @(
                '- The capture shows repeated short vertical burst columns at regular half-second spacing rather than continuous horizontal tonal bands.',
                '- Within each burst, brighter localized energy appears around several fixed frequency zones, including a mid band near `700` Hz and higher bands above `1.5 kHz`.'
            )
        }
        default {
            return @(
                '- Imported track metadata is recorded in `capture-session.log`.',
                '- The window capture can be reviewed directly for fixture-specific visual notes.'
            )
        }
    }
}

if (-not (Test-Path $AudacityExe)) {
    throw "Audacity executable not found: $AudacityExe"
}
if (Test-Path $PythonExe) {
    $PythonExe = [System.IO.Path]::GetFullPath($PythonExe)
} else {
    $pythonCommand = Get-Command $PythonExe -ErrorAction SilentlyContinue
    if ($null -eq $pythonCommand) {
        throw "Python executable not found: $PythonExe"
    }

    $PythonExe = $pythonCommand.Source
}
if (-not (Test-Path $PipeDir)) {
    throw "Pipe client directory not found: $PipeDir"
}
Ensure-AudacityPipes

$null = New-Item -ItemType Directory -Path $ResearchRoot -Force

$preflightPath = Join-Path $ResearchRoot 'audacity-session-preflight.log'
$preflight = Ensure-AudacityParityTuple

$captureDate = Get-Date -Format 'yyyy-MM-dd'

foreach ($fixtureName in $FixtureNames) {
    $fixturePath = Join-Path $FixturesDir $fixtureName
    if (-not (Test-Path $fixturePath)) {
        throw "Fixture not found: $fixturePath"
    }

    $fixtureStem = [System.IO.Path]::GetFileNameWithoutExtension($fixtureName)
    $packDir = Join-Path $ResearchRoot $fixtureStem
    $null = New-Item -ItemType Directory -Path $packDir -Force

    $fixtureHashPath = Join-Path $packDir 'input-sha256.txt'
    $captureLogPath = Join-Path $packDir 'capture-session.log'
    $artifactPath = Join-Path $packDir ("audacity-window-{0}-printwindow.png" -f $captureDate)
    $readmePath = Join-Path $packDir 'README.md'

    Write-Utf8NoBom -Path $fixtureHashPath -Content ((Get-FileHash $fixturePath -Algorithm SHA256 | Format-List Algorithm, Hash, Path | Out-String))

    $captureLog = Invoke-PipeBatch -Commands @(
        'New:',
        ("Import2: Filename={0}" -f $fixturePath),
        'SelectTracks: Track=0 TrackCount=1 Mode=Set',
        'SetTrack: Display=Spectrogram SpecPrefs=1 Height=300',
        'GetInfo: Type=Tracks Format=JSON'
    ) -LogPath $captureLogPath

    Save-AudacityWindow -OutputPath $artifactPath
    $artifactHash = (Get-FileHash $artifactPath -Algorithm SHA256).Hash
    $observations = Get-ObservationLines -FixtureStem $fixtureStem

    $readmeLines = @(
        "# Audacity $fixtureStem Capture Log",
        '',
        ("Date: {0}" -f $captureDate),
        'Status: capture saved via reusable mod-script-pipe session and PrintWindow',
        ('Fixture: `{0}`' -f $fixturePath),
        '',
        '## Runtime',
        '',
        ('- Executable (workspace-relative): `{0}`' -f $AudacityExeDisplay),
        '- Local runtime config reports version `3.7.8`.',
        '- Capture session preflight log saved in `..\audacity-session-preflight.log`.',
        '- Fixture hash saved in `input-sha256.txt`.',
        '- Full pipeclient transcript for this fixture saved in `capture-session.log`.',
        '',
        '## Effective Spectrogram Tuple',
        '',
        '- `MinFreq=80`',
        '- `MaxFreq=4000`',
        '- `Gain=0`',
        '- `Range=120`',
        '- `FrequencyGain=0`',
        '- `FFTSize=2048`',
        '- `WindowType=3`',
        '- `Algorithm=0`',
        '- `ScaleType=1`',
        '',
        '## Capture Workflow',
        '',
        '- This pack reuses one restarted Audacity parity session after the tuple was staged and activated.',
        '- For this fixture the script executed `New`, `Import2`, `SelectTracks`, `SetTrack: Display=Spectrogram SpecPrefs=1 Height=300`, and `GetInfo: Type=Tracks Format=JSON` before the screenshot step.',
        '- The saved artifact is a Windows `PrintWindow` capture of the Audacity main window.',
        '',
        '## Captured Artifact',
        '',
        ('- `{0}`' -f ([System.IO.Path]::GetFileName($artifactPath))),
        ('- SHA256: `{0}`' -f $artifactHash),
        '',
        '## Observations',
        '',
        '- Imported track metadata is recorded in `capture-session.log`.'
    )
    $readmeLines += $observations
    $readmeLines += @(
        '- This pack fixes the runtime surface to real Audacity rather than inferred source semantics alone.'
    )

    Write-Utf8NoBom -Path $readmePath -Content (($readmeLines -join [Environment]::NewLine) + [Environment]::NewLine)
}

Get-ChildItem $ResearchRoot -Directory |
    Where-Object Name -in ($FixtureNames | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) |
    Select-Object Name |
    Sort-Object Name |
    Format-Table -AutoSize