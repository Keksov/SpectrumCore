@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Runs a TypeScript script of this repository:  run-ts.bat SCRIPT.ts [arguments]
rem In the KKMindWave workspace with its pinned Bun; when SpectrumCore is cloned on its own, with the bun of PATH.
set "WORKSPACE_RUNNER=%~dp0..\..\HostKitCore\scripts\run-with-bun.bat"
if exist "%WORKSPACE_RUNNER%" goto :workspace
where bun >nul 2>nul
if errorlevel 1 (
    echo [spectrum] Bun was not found in PATH: https://bun.sh
    exit /b 3
)
bun %*
exit /b %ERRORLEVEL%
:workspace
call "%WORKSPACE_RUNNER%" %*
exit /b %ERRORLEVEL%
