@echo off
setlocal

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "ROOT_FPC_UNITS=%ROOT_FPC_HOME%\units\x86_64-win64"
set "MSYS2_ROOT=c:\bin\msys64"
set "FFTW_LIB_DIR=%~dp0..\lib\build\fftw-static-win64\install\lib"
set "AVTX_LIB_DIR=%~dp0..\lib\build\avtx-bridge-win64\install\lib"
set "NATIVE_LINK_DEFINE="
set "OUTPUT_DIR=%~dp0..\build\win64"
set "DCU_DIR=%~dp0..\build\win64\dcu"
set "CFG_FILE=%~dp0fpc-x64.cfg"
set "TEST_SOURCE=%~dp0tests\SpectrumCoreKernelTests.pas"

if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)
if /I "%SPECTRUMCORE_ENABLE_NATIVE_LINK%"=="1" (
    set "NATIVE_LINK_DEFINE=-dSPECTRUMCORE_ENABLE_NATIVE_LINK"
    set "OUTPUT_DIR=%~dp0..\build\win64\native"
    set "DCU_DIR=%~dp0..\build\win64\native\dcu"
)
set "TEST_EXE=%OUTPUT_DIR%\SpectrumCoreKernelTests.exe"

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
if not exist "%TEST_SOURCE%" (
    echo ERROR: Test source not found.
    echo   Expected: %TEST_SOURCE%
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
if not exist "%FFTW_LIB_DIR%\libfftw3f.a" (
    echo ERROR: FFTW static library not found.
    echo   Expected: %FFTW_LIB_DIR%\libfftw3f.a
    exit /b 1
)
if not exist "%AVTX_LIB_DIR%\libavtx_bridge.a" (
    echo ERROR: AVTX bridge static library not found.
    echo   Expected: %AVTX_LIB_DIR%\libavtx_bridge.a
    exit /b 1
)
if defined NATIVE_LINK_DEFINE (
    if not exist "%FFTW_LIB_DIR%\libfftw3f.a" (
        echo ERROR: GNU FFTW archive not found for native-link mode.
        echo   Expected: %FFTW_LIB_DIR%\libfftw3f.a
        echo Run build_fftw_static_win64.bat again to regenerate the FPC-friendly archive.
        exit /b 1
    )
    if not exist "%MSYS2_ROOT%\mingw64\lib\libucrt.a" (
        echo ERROR: UCRT import library not found for native-link mode.
        echo   Expected: %MSYS2_ROOT%\mingw64\lib\libucrt.a
        exit /b 1
    )
)

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

if "%~1"=="clean" (
    echo Cleaning library test build artifacts...
    if exist ..\build\win64 rmdir /S /Q ..\build\win64
    echo Done.
    popd
    exit /b 0
)

if not exist "%OUTPUT_DIR%" mkdir "%OUTPUT_DIR%"
if not exist "%DCU_DIR%" mkdir "%DCU_DIR%"

echo Using FPC: %FPC%
"%FPC%" -n @fpc-x64.cfg %NATIVE_LINK_DEFINE% -FU"%DCU_DIR%" -FE"%OUTPUT_DIR%" -Fl"%FFTW_LIB_DIR%" -Fl"%AVTX_LIB_DIR%" -Fl"%MSYS2_ROOT%\mingw64\lib" tests\SpectrumCoreKernelTests.pas
if %ERRORLEVEL% neq 0 (
    echo TEST BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

if not exist "%TEST_EXE%" (
    echo ERROR: Test executable was not created.
    echo   Expected: %TEST_EXE%
    popd
    exit /b 1
)

echo Running library kernel tests...
"%TEST_EXE%"
set "TEST_EXIT=%ERRORLEVEL%"
popd
exit /b %TEST_EXIT%
