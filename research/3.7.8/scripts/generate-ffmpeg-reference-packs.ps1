param(
    [string]$FfmpegExe = '',
    [string]$FfprobeExe = '',
    [string]$FixturesDir = '',
    [string]$ResearchRoot = '',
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
if ([string]::IsNullOrWhiteSpace($FfmpegExe)) {
    $FfmpegExe = Join-Path $WorkspaceRoot 'SpectrumCore\lib\build\ffmpeg-win64\install\bin\ffmpeg.exe'
}
if ([string]::IsNullOrWhiteSpace($FfprobeExe)) {
    $FfprobeExe = Join-Path $WorkspaceRoot 'SpectrumCore\lib\build\ffmpeg-win64\install\bin\ffprobe.exe'
}
if ([string]::IsNullOrWhiteSpace($FixturesDir)) {
    $FixturesDir = Join-Path $WorkspaceRoot 'SpectrumCore\cli\build\x64'
}
if ([string]::IsNullOrWhiteSpace($ResearchRoot)) {
    $ResearchRoot = Join-Path $WorkspaceRoot 'SpectrumCore\lib\audacity\3.7.8\research\ffmpeg'
}

$FfmpegExe = [System.IO.Path]::GetFullPath($FfmpegExe)
$FfprobeExe = [System.IO.Path]::GetFullPath($FfprobeExe)
$FixturesDir = [System.IO.Path]::GetFullPath($FixturesDir)
$ResearchRoot = [System.IO.Path]::GetFullPath($ResearchRoot)

function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Content
    )

    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

function Invoke-CapturedProcess {
    param(
        [string]$Exe,
        [string[]]$Arguments,
        [string]$LogPath,
        [switch]$AllowFailure
    )

    $output = & $Exe @Arguments 2>&1
    $text = ($output | Out-String)
    Write-Utf8NoBom -Path $LogPath -Content $text
    if (-not $AllowFailure -and $LASTEXITCODE -ne 0) {
        throw "Command failed with exit code ${LASTEXITCODE}: $Exe $($Arguments -join ' ')"
    }

    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = $text
    }
}

if (-not (Test-Path $FfmpegExe)) {
    throw "Local ffmpeg.exe not found: $FfmpegExe"
}
if (-not (Test-Path $FfprobeExe)) {
    throw "Local ffprobe.exe not found: $FfprobeExe"
}

$null = New-Item -ItemType Directory -Path $ResearchRoot -Force

$showspectrumPrefix = 'showspectrum=s=640x512:slide=fullframe:mode=combined:fscale=log:win_func=hann:overlap=0.75:start=80:stop=4000:gain=1:drange=120:limit=0:legend=0:color=intensity'
$showspectrumpicPrefix = 'showspectrumpic=s=640x512:mode=combined:fscale=log:win_func=hann:overlap=0.75:start=80:stop=4000:gain=1:drange=120:limit=0:legend=0:color=intensity'
$dataModes = @('magnitude', 'phase', 'uphase')

foreach ($fixtureName in $FixtureNames) {
    $fixturePath = Join-Path $FixturesDir $fixtureName
    if (-not (Test-Path $fixturePath)) {
        throw "Fixture not found: $fixturePath"
    }

    $fixtureStem = [System.IO.Path]::GetFileNameWithoutExtension($fixtureName)
    $packDir = Join-Path $ResearchRoot $fixtureStem
    $null = New-Item -ItemType Directory -Path $packDir -Force

    $versionPath = Join-Path $packDir 'ffmpeg-version.txt'
    $hashPath = Join-Path $packDir 'input-sha256.txt'
    $probePath = Join-Path $packDir 'ffprobe-stream.txt'

    Write-Utf8NoBom -Path $versionPath -Content ((& $FfmpegExe -version | Out-String))
    Write-Utf8NoBom -Path $hashPath -Content ((Get-FileHash $fixturePath -Algorithm SHA256 | Format-List Algorithm, Hash, Path | Out-String))
    Write-Utf8NoBom -Path $probePath -Content ((& $FfprobeExe -v error -show_entries stream=codec_name,sample_rate,channels,sample_fmt,bits_per_sample -show_entries format=duration -of default=noprint_wrappers=1 $fixturePath | Out-String))

    foreach ($dataMode in $dataModes) {
        $capturePath = Join-Path $packDir ("showspectrum-fullframe-{0}.bmp" -f $dataMode)
        $logPath = Join-Path $packDir ("showspectrum-fullframe-{0}.log" -f $dataMode)
        $filter = '{0}:data={1}' -f $showspectrumPrefix, $dataMode

        Invoke-CapturedProcess -Exe $FfmpegExe -Arguments @(
            '-hide_banner',
            '-y',
            '-i', $fixturePath,
            '-lavfi', $filter,
            '-frames:v', '1',
            '-update', '1',
            '-c:v', 'bmp',
            $capturePath
        ) -LogPath $logPath | Out-Null
    }

    $showspectrumpicNotes = New-Object System.Collections.Generic.List[string]
    foreach ($dataMode in $dataModes) {
        $failedCapturePath = Join-Path $packDir ("showspectrumpic-{0}.bmp" -f $dataMode)
        $logPath = Join-Path $packDir ("showspectrumpic-{0}.log" -f $dataMode)
        $filter = '{0}:data={1}' -f $showspectrumpicPrefix, $dataMode
        $result = Invoke-CapturedProcess -Exe $FfmpegExe -Arguments @(
            '-hide_banner',
            '-y',
            '-i', $fixturePath,
            '-lavfi', $filter,
            '-frames:v', '1',
            '-update', '1',
            '-c:v', 'bmp',
            $failedCapturePath
        ) -LogPath $logPath -AllowFailure

        if ($result.ExitCode -eq 0) {
            $showspectrumpicNotes.Add("- `showspectrumpic-{0}.bmp` unexpectedly succeeded with the overlap-based tuple on this local build." -f $dataMode) | Out-Null
        } else {
            Remove-Item $failedCapturePath -ErrorAction SilentlyContinue
            $showspectrumpicNotes.Add("- `showspectrumpic-{0}.log` captures the expected local-build failure for the overlap-based tuple." -f $dataMode) | Out-Null
        }
    }

    $readmePath = Join-Path $packDir 'README.md'
    $readmeLines = @(
        "# FFmpeg $fixtureStem Reference Pack",
        '',
        ("Date: {0}" -f (Get-Date -Format 'yyyy-MM-dd')),
        'Status: captured from local vendored-source build',
        ('Fixture: `{0}`' -f $fixturePath),
        '',
        '## Runtime',
        '',
        ('- Executable: `{0}`' -f $FfmpegExe),
        ('- Probe executable: `{0}`' -f $FfprobeExe),
        '- Version string saved in `ffmpeg-version.txt`',
        '- Input file hash saved in `input-sha256.txt`',
        '- Input stream summary saved in `ffprobe-stream.txt`',
        '',
        '## Live Reference Commands',
        '',
        'The local FFmpeg build accepts the parity tuple on `showspectrum`, but this build does not include the PNG encoder, so the saved raster outputs use BMP instead of PNG.',
        '',
        'Common filter prefix:',
        '',
        '```text',
        $showspectrumPrefix,
        '```',
        '',
        'Saved captures:',
        '- `showspectrum-fullframe-magnitude.bmp`',
        '- `showspectrum-fullframe-phase.bmp`',
        '- `showspectrum-fullframe-uphase.bmp`',
        '',
        'Matching stderr/stdout logs:',
        '- `showspectrum-fullframe-magnitude.log`',
        '- `showspectrum-fullframe-phase.log`',
        '- `showspectrum-fullframe-uphase.log`',
        '',
        '## Runtime Surface Note',
        '',
        'The local FFmpeg build still rejects `overlap` on `showspectrumpic`, so the parity tuple remains captured through `showspectrum:slide=fullframe` and the failed `showspectrumpic` logs are retained as evidence.',
        ''
    )
    $readmeLines += $showspectrumpicNotes
    $readmeLines += @(
        '',
        '## Interpretation Limits',
        '',
        '- These FFmpeg artifacts are raster references only.',
        '- They are not a queryable-data baseline.',
        '- They are suitable for visual parity checks against SpectrumCore tiles and manual Audacity captures.'
    )
    Write-Utf8NoBom -Path $readmePath -Content (($readmeLines -join [Environment]::NewLine) + [Environment]::NewLine)
}

Get-ChildItem $ResearchRoot -Directory |
    Where-Object Name -in ($FixtureNames | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) |
    Select-Object Name |
    Sort-Object Name |
    Format-Table -AutoSize