@echo off
setlocal

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "ROOT_FPC_UNITS=%ROOT_FPC_HOME%\units\x86_64-win64"
set "CFG_FILE=%~dp0fpc-x64.cfg"
set "MSYS2_ROOT=c:\bin\msys64"
set "LIB_SRC_DIR=%~dp0..\src\bindings"
set "FFTW_LIB_DIR=%~dp0..\lib\build\fftw-static-win64\install\lib"
set "AVTX_LIB_DIR=%~dp0..\lib\build\avtx-bridge-win64\install\lib"
set "UOS_DLL_DIR=%~dp0..\src\bindings\uos\win64"

if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)

set "FPC=%ROOT_FPC_BIN%\fpc.exe"
if defined FPC_EXE_x64 (
    set "FPC=%FPC_EXE_x64%"
)
if not exist "%FPC%" (
    echo ERROR: FPC compiler not found.
    echo   Expected: %FPC%
    exit /b 1
)

if not exist "%CFG_FILE%" (
    echo ERROR: FPC config not found.
    echo   Expected: %CFG_FILE%
    exit /b 1
)
if not exist "%LIB_SRC_DIR%\SpectrumCoreFftw3f.pas" (
    echo ERROR: SpectrumCore library FFTW binding not found.
    echo   Expected: %LIB_SRC_DIR%\SpectrumCoreFftw3f.pas
    exit /b 1
)
if not exist "%FFTW_LIB_DIR%\libfftw3f.a" (
    echo ERROR: FFTW static archive not found.
    echo   Expected: %FFTW_LIB_DIR%\libfftw3f.a
    exit /b 1
)
if not exist "%AVTX_LIB_DIR%\libavtx_bridge.a" (
    echo ERROR: AVTX bridge static archive not found.
    echo   Expected: %AVTX_LIB_DIR%\libavtx_bridge.a
    exit /b 1
)
if not exist "%MSYS2_ROOT%\mingw64\lib\libucrt.a" (
    echo ERROR: UCRT import library not found.
    echo   Expected: %MSYS2_ROOT%\mingw64\lib\libucrt.a
    exit /b 1
)

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

rem Units built WITH the define get their own cache — see build_bin_mapping_tests_x64.bat for the
rem measurement (F-0060, 2026-09-06): a default-mode kernel build leaves define-less units in the
rem shared dcu, FPC without -B reuses them, and the worker reports the binding as "not enabled".
if not exist ..\build\win64\native\dcu mkdir ..\build\win64\native\dcu

"%FPC%" -n @fpc-x64.cfg -dSPECTRUMCORE_ENABLE_NATIVE_LINK -FU..\build\win64\native\dcu -Fu"%LIB_SRC_DIR%" -Fl"%FFTW_LIB_DIR%" -Fl"%AVTX_LIB_DIR%" -Fl"%MSYS2_ROOT%\mingw64\lib" ..\src\apps\SpectrumCoreFftwWorkerProbe.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

rem dev-only runtime: bundle the uos decoder DLLs beside the worker exe (WA2.1)
if exist "%UOS_DLL_DIR%\LibSndFile-64.dll"  copy /Y "%UOS_DLL_DIR%\LibSndFile-64.dll"  ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\LibMpg123-64.dll"   copy /Y "%UOS_DLL_DIR%\LibMpg123-64.dll"   ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\LibOpusFile-64.dll" copy /Y "%UOS_DLL_DIR%\LibOpusFile-64.dll" ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\libopus.dll"        copy /Y "%UOS_DLL_DIR%\libopus.dll"        ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\libogg.dll"         copy /Y "%UOS_DLL_DIR%\libogg.dll"         ..\build\win64\ >nul

echo Build succeeded: ..\build\win64\SpectrumCoreFftwWorkerProbe.exe

rem CBW-D2 (plan contract-bundle-warn): the contract suite builds with SPECTRUMCORE_SKIP_BUNDLE=1 and
rem runs bundle-worker.ps1 itself, so a host copy held by a running server is a WARN of the suite, not
rem a failed build. A build by hand (variable unset) still fails loudly below, as before.
if "%SPECTRUMCORE_SKIP_BUNDLE%"=="1" (
    echo bundle skipped ^(SPECTRUMCORE_SKIP_BUNDLE=1^)
    popd
    exit /b 0
)

rem WP-D3: the copies under the hosts are sync-only; keep them in step with every rebuild.
rem GCY5.3 (plan gnauralcity, GCY-D36): bundle-worker.ps1 itself picks the destinations -- every host
rem of the workspace's ..\..\hosts.json; without a registry the old single MindWaveCore\server, and
rem with neither it prints a NOTE and syncs nothing (exit 0).
rem (drop an inherited pwsh7 PSModulePath: it breaks module autoload in powershell 5.1)
set "PSModulePath="
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0bundle-worker.ps1"
if errorlevel 1 (
    echo BUNDLE SYNC FAILED
    popd
    exit /b 1
)
popd