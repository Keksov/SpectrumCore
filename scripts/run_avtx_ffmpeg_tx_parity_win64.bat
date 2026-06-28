@echo off
setlocal

set "LIB_ROOT=%~dp0"
set "RUNNER_PS1=%LIB_ROOT%run_avtx_ffmpeg_tx_parity_win64.ps1"

if "%~1"=="clean" (
    echo Cleaning AVTX/FFmpeg parity build artifacts...
    if exist "%~dp0..\lib\build\avtx-ffmpeg-tx-parity-win64" rmdir /S /Q "%~dp0..\lib\build\avtx-ffmpeg-tx-parity-win64"
    echo Done.
    exit /b 0
)

if not exist "%RUNNER_PS1%" (
    echo ERROR: Parity runner script not found.
    echo   Expected: %RUNNER_PS1%
    exit /b 1
)

where pwsh >nul 2>nul
if not errorlevel 1 (
    pwsh -NoProfile -ExecutionPolicy Bypass -File "%RUNNER_PS1%"
    exit /b %ERRORLEVEL%
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%RUNNER_PS1%"
exit /b %ERRORLEVEL%
