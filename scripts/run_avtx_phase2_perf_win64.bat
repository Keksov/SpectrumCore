@echo off
setlocal

set "LIB_ROOT=%~dp0"
set "RUNNER_PS1=%LIB_ROOT%run_avtx_phase2_perf_win64.ps1"

if "%~1"=="clean" (
    echo Cleaning AVTX Phase 2 performance artifacts...
    if exist "%~dp0..\lib\build\avtx-phase2-perf-win64" rmdir /S /Q "%~dp0..\lib\build\avtx-phase2-perf-win64"
    echo Done.
    exit /b 0
)

if not exist "%RUNNER_PS1%" (
    echo ERROR: Phase 2 perf runner script not found.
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
