@echo off
setlocal

rem Build the FFTW-linked streaming integration test (S4.1).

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

rem Units built WITH the define get their own cache — see build_bin_mapping_tests_x64.bat for the
rem measurement (F-0060, 2026-09-06): a default-mode kernel build leaves define-less units in the
rem shared dcu, FPC without -B reuses them, and this exe dies with runtime error 217.
if not exist ..\build\win64\native\dcu mkdir ..\build\win64\native\dcu

"%FPC%" -n @fpc-x64.cfg -dSPECTRUMCORE_ENABLE_NATIVE_LINK -FU..\build\win64\native\dcu -Fu"%LIB_SRC_DIR%" -Fl"%FFTW_LIB_DIR%" -Fl"%MSYS2_ROOT%\mingw64\lib" ..\tests\SpectrumCoreStreamTests.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

echo Build succeeded: ..\build\win64\SpectrumCoreStreamTests.exe
popd
