@echo off
setlocal

rem SpectrumCore one-shot CLI build.
rem Routes through the shared FFTW analysis core (S1.2), so it links the static
rem FFTW backend exactly like the worker probe.

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "ROOT_FPC_UNITS=%ROOT_FPC_HOME%\units\x86_64-win64"
set "CFG_FILE=%~dp0fpc-x64.cfg"
set "MSYS2_ROOT=c:\bin\msys64"
set "LIB_SRC_DIR=%~dp0..\src\bindings"
set "FFTW_LIB_DIR=%~dp0..\lib\build\fftw-static-win64\install\lib"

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
if not exist "%ROOT_FPC_BIN%\ppcx64.exe" (
    echo ERROR: FPC backend not found: %ROOT_FPC_BIN%\ppcx64.exe
    exit /b 1
)
if not exist "%ROOT_FPC_UNITS%\rtl\system.ppu" (
    echo ERROR: FPC RTL units not found: %ROOT_FPC_UNITS%\rtl\system.ppu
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
if not exist "%MSYS2_ROOT%\mingw64\lib\libucrt.a" (
    echo ERROR: UCRT import library not found.
    echo   Expected: %MSYS2_ROOT%\mingw64\lib\libucrt.a
    exit /b 1
)

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

if "%~1"=="clean" (
    echo Cleaning build artifacts...
    if exist ..\build\win64\native\dcu del /Q ..\build\win64\native\dcu\* 2>nul
    if exist ..\build\win64\SpectrumCore.exe del /Q ..\build\win64\SpectrumCore.exe
    echo Done.
    popd
    exit /b 0
)

rem Units built WITH the define get their own cache — see scripts\build_bin_mapping_tests_x64.bat
rem for the measurement (F-0060, 2026-09-06): a default-mode kernel build leaves define-less units
rem in the shared dcu, FPC without -B does not rebuild on a changed -d, and the CLI then refuses the lazy
rem --data phase/uphase modes with exit 4.
if not exist ..\build\win64\native\dcu mkdir ..\build\win64\native\dcu

"%FPC%" -n @fpc-x64.cfg -dSPECTRUMCORE_ENABLE_NATIVE_LINK -FU..\build\win64\native\dcu -Fu"%LIB_SRC_DIR%" -Fl"%FFTW_LIB_DIR%" -Fl"%MSYS2_ROOT%\mingw64\lib" ..\src\apps\SpectrumCore.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

echo Build succeeded: ..\build\win64\SpectrumCore.exe
popd
