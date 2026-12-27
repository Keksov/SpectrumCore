@echo off
setlocal

rem wav-memory-map WMM1.1 (F-0138): build the FFTW-linked WAV memory-map locks.

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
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
if not exist "%FPC%" ( echo ERROR: FPC compiler not found: %FPC% & exit /b 1 )
if not exist "%CFG_FILE%" ( echo ERROR: FPC config not found: %CFG_FILE% & exit /b 1 )
if not exist "%LIB_SRC_DIR%\SpectrumCoreFftw3f.pas" ( echo ERROR: FFTW binding not found: %LIB_SRC_DIR%\SpectrumCoreFftw3f.pas & exit /b 1 )
if not exist "%FFTW_LIB_DIR%\libfftw3f.a" ( echo ERROR: FFTW static archive not found: %FFTW_LIB_DIR%\libfftw3f.a & exit /b 1 )
if not exist "%MSYS2_ROOT%\mingw64\lib\libucrt.a" ( echo ERROR: UCRT import library not found: %MSYS2_ROOT%\mingw64\lib\libucrt.a & exit /b 1 )

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

rem Units built WITH the define get their own cache. The shared ..\build\win64\dcu is filled by
rem builds WITHOUT it (run_kernel_tests_x64.bat in default mode), and without -B FPC does not rebuild a
rem unit when only -d changes: the exe then links a binding that reports "not enabled" and dies with
rem runtime error 217. Measured 2026-09-06 (F-0060): kernel locks green -> this suite red, and a
rem wipe of the dcu dir made it green again. Same split the kernel bat already does for its own
rem native mode. Since 2026-12-28 -B in fpc-x64.cfg removes the cause; the split stays as a second line.
if not exist ..\build\win64\native\dcu mkdir ..\build\win64\native\dcu

"%FPC%" -n @fpc-x64.cfg -dSPECTRUMCORE_ENABLE_NATIVE_LINK -FU..\build\win64\native\dcu -Fu"%LIB_SRC_DIR%" -Fl"%FFTW_LIB_DIR%" -Fl"%MSYS2_ROOT%\mingw64\lib" ..\tests\SpectrumCoreWavMapTests.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

rem the flac case (a file the mapping leaves to the decoder) needs libsndfile beside the exe
if exist "%~dp0..\src\bindings\uos\win64\LibSndFile-64.dll" copy /Y "%~dp0..\src\bindings\uos\win64\LibSndFile-64.dll" ..\build\win64\ >nul

echo Build succeeded: ..\build\win64\SpectrumCoreWavMapTests.exe
popd
