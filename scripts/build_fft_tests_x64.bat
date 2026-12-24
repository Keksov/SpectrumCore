@echo off
setlocal
rem SF12.1: build + run the TSpecFft regression (TSPECFFT-MIRROR-BUG). Dependency-free
rem (only SpectrumCoreFft + RTL) -- no FFTW/AVTX static libs needed.

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "ROOT_FPC_UNITS=%ROOT_FPC_HOME%\units\x86_64-win64"
set "CORE_DIR=%~dp0..\src\core"
set "OUTPUT_DIR=%~dp0..\build\win64"
set "DCU_DIR=%OUTPUT_DIR%\dcu"
set "TEST_SOURCE=%~dp0..\tests\SpectrumCoreFftTests.pas"
set "TEST_EXE=%OUTPUT_DIR%\SpectrumCoreFftTests.exe"

set "FPC=%ROOT_FPC_BIN%\fpc.exe"
if defined FPC_EXE_x64 set "FPC=%FPC_EXE_x64%"

if not exist "%FPC%" (
    echo ERROR: FPC compiler not found: %FPC%
    exit /b 1
)
if not exist "%ROOT_FPC_UNITS%\rtl\system.ppu" (
    echo ERROR: FPC RTL units not found: %ROOT_FPC_UNITS%\rtl\system.ppu
    exit /b 1
)
if not exist "%OUTPUT_DIR%" mkdir "%OUTPUT_DIR%"
if not exist "%DCU_DIR%" mkdir "%DCU_DIR%"

echo Using FPC: %FPC%
"%FPC%" -Twin64 -Px86_64 -O2 ^
    -Fu"%ROOT_FPC_UNITS%\rtl" -Fu"%ROOT_FPC_UNITS%\rtl-objpas" ^
    -Fu"%CORE_DIR%" -FU"%DCU_DIR%" -FE"%OUTPUT_DIR%" "%TEST_SOURCE%"
if %ERRORLEVEL% neq 0 (
    echo TEST BUILD FAILED
    exit /b %ERRORLEVEL%
)
if not exist "%TEST_EXE%" (
    echo ERROR: Test executable was not created: %TEST_EXE%
    exit /b 1
)

echo Running TSpecFft regression...
"%TEST_EXE%"
exit /b %ERRORLEVEL%
