param(
    [string]$OutputDir = '',
    [string]$FfmpegExe = ''
)

$ErrorActionPreference = 'Stop'

$WorkspaceRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..\..'))
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $WorkspaceRoot 'SpectrumCore\cli\build\x64'
}
$OutputDir = [System.IO.Path]::GetFullPath($OutputDir)

if ([string]::IsNullOrWhiteSpace($FfmpegExe)) {
    $FfmpegExe = Join-Path $WorkspaceRoot 'SpectrumCore\lib\build\ffmpeg-win64\install\bin\ffmpeg.exe'
}
$FfmpegExe = [System.IO.Path]::GetFullPath($FfmpegExe)
if (-not (Test-Path $FfmpegExe)) {
    throw "Local ffmpeg.exe not found: $FfmpegExe"
}

function Invoke-Ffmpeg {
    param(
        [string[]]$Arguments
    )

    & $script:FfmpegExe -hide_banner -loglevel error -y @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "ffmpeg exited with code ${LASTEXITCODE}: $($Arguments -join ' ')"
    }
}

$null = New-Item -ItemType Directory -Path $OutputDir -Force

$sine440 = Join-Path $OutputDir 'sine440_1s_mono_44k.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi',
    '-i', 'sine=frequency=440:sample_rate=44100:duration=1',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $sine440
)

$legacySineAlias = Join-Path $OutputDir 'test_sine440.wav'
Copy-Item -LiteralPath $sine440 -Destination $legacySineAlias -Force

$multitone = Join-Path $OutputDir 'multitone_440_880_1760_2s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100:duration=2',
    '-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=44100:duration=2',
    '-f', 'lavfi', '-i', 'sine=frequency=1760:sample_rate=44100:duration=2',
    '-filter_complex', '[0:a][1:a][2:a]amix=inputs=3:normalize=0[a]',
    '-map', '[a]',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $multitone
)

$chirp = Join-Path $OutputDir 'chirp_20_8000_3s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi',
    '-i', 'aevalsrc=0.8*sin(2*PI*(20*3/log(400))*(exp(log(400)*t/3)-1)):s=44100:d=3',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $chirp
)

$impulseTrain = Join-Path $OutputDir 'impulse_train_2s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi',
    '-i', 'aevalsrc=if(eq(mod(n\\,22050)\\,0)\\,0.95\\,0):s=44100:d=2',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $impulseTrain
)

$silence = Join-Path $OutputDir 'silence_1s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi',
    '-i', 'anullsrc=channel_layout=mono:sample_rate=44100:d=1',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $silence
)

$melodicContour = Join-Path $OutputDir 'melodic_contour_pitch_eac_4s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=44100:duration=1',
    '-f', 'lavfi', '-i', 'sine=frequency=523.251:sample_rate=44100:duration=1',
    '-f', 'lavfi', '-i', 'sine=frequency=659.255:sample_rate=44100:duration=1',
    '-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=44100:duration=1',
    '-filter_complex', '[0:a]afade=t=in:st=0:d=0.01,afade=t=out:st=0.99:d=0.01[a0];[1:a]afade=t=in:st=0:d=0.01,afade=t=out:st=0.99:d=0.01[a1];[2:a]afade=t=in:st=0:d=0.01,afade=t=out:st=0.99:d=0.01[a2];[3:a]afade=t=in:st=0:d=0.01,afade=t=out:st=0.99:d=0.01[a3];[a0][a1][a2][a3]concat=n=4:v=0:a=1[a]',
    '-map', '[a]',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $melodicContour
)

$transientBurst = Join-Path $OutputDir 'transient_burst_reassignment_2s.wav'
Invoke-Ffmpeg @(
    '-f', 'lavfi',
    '-i', 'aevalsrc=(if(lt(mod(t\\,0.5)\\,0.03)\\,1\\,0))*(0.4*sin(2*PI*700*t)+0.3*sin(2*PI*1700*t)+0.2*sin(2*PI*3500*t)):s=44100:d=2',
    '-ar', '44100',
    '-ac', '1',
    '-c:a', 'pcm_s16le',
    $transientBurst
)

Get-ChildItem -LiteralPath $OutputDir -File |
    Where-Object Name -in @(
        'sine440_1s_mono_44k.wav',
        'multitone_440_880_1760_2s.wav',
        'chirp_20_8000_3s.wav',
        'impulse_train_2s.wav',
        'silence_1s.wav',
        'melodic_contour_pitch_eac_4s.wav',
        'transient_burst_reassignment_2s.wav'
    ) |
    Sort-Object Name |
    Select-Object Name, Length |
    Format-Table -AutoSize