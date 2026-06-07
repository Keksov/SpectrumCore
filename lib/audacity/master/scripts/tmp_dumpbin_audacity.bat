@echo off
setlocal EnableExtensions
set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "AUDACITY_WORK_ROOT=%%~fI"
for %%I in ("%AUDACITY_WORK_ROOT%\..\..\..") do set "LIB_ROOT=%%~fI"

set "VCVARS_BAT=vcvars64.bat"
if defined VCVARS_BAT_OVERRIDE set "VCVARS_BAT=%VCVARS_BAT_OVERRIDE%"
set "INSTALL_EXE=%AUDACITY_WORK_ROOT%\build\audacity-win64\install\bin\Audacity4.exe"
set "BUILD_EXE=%LIB_ROOT%\b\a4\work\RelWithDebInfo\Audacity4.exe"

call "%VCVARS_BAT%" || exit /b 1
echo === Audacity4 install exe dependents ===
dumpbin /dependents "%INSTALL_EXE%" || exit /b 1
echo.
echo === Audacity4 build exe dependents ===
dumpbin /dependents "%BUILD_EXE%" || exit /b 1
exit /b 0
