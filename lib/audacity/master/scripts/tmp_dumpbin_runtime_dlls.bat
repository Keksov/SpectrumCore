@echo off
setlocal EnableExtensions
set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "AUDACITY_WORK_ROOT=%%~fI"

set "VCVARS_BAT=vcvars64.bat"
if defined VCVARS_BAT_OVERRIDE set "VCVARS_BAT=%VCVARS_BAT_OVERRIDE%"
set "INSTALL_BIN=%AUDACITY_WORK_ROOT%\build\audacity-win64\install\bin"

call "%VCVARS_BAT%" || exit /b 1
echo === wxbase313ud_vc_x64_custom.dll dependents ===
dumpbin /dependents "%INSTALL_BIN%\wxbase313ud_vc_x64_custom.dll" || exit /b 1
echo.
echo === libexpatd.dll dependents ===
dumpbin /dependents "%INSTALL_BIN%\libexpatd.dll" || exit /b 1
exit /b 0
