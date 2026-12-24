@echo off
setlocal

rem F0.2: build the uos libsndfile decode smoke (no FFTW, no portaudio, decode-only).

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "CFG_FILE=%~dp0fpc-x64.cfg"
set "UOS_SRC=%~dp0..\src\bindings\uos"
set "UOS_DLL=%~dp0..\src\bindings\uos\win64\LibSndFile-64.dll"

set "FPC=%ROOT_FPC_BIN%\fpc.exe"
if defined FPC_EXE_x64 (
    set "FPC=%FPC_EXE_x64%"
)
if not exist "%FPC%" ( echo ERROR: FPC compiler not found: %FPC% & exit /b 1 )
if not exist "%CFG_FILE%" ( echo ERROR: FPC config not found: %CFG_FILE% & exit /b 1 )
if not exist "%UOS_SRC%\uos_libsndfile.pas" ( echo ERROR: uos binding not found: %UOS_SRC%\uos_libsndfile.pas & exit /b 1 )

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

if not exist ..\build\win64\dcu mkdir ..\build\win64\dcu

"%FPC%" -n @fpc-x64.cfg -Fu"%UOS_SRC%" ..\tests\SpectrumCoreUosSmoke.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

rem dev-only runtime: copy the libsndfile DLL beside the exe
if exist "%UOS_DLL%" copy /Y "%UOS_DLL%" ..\build\win64\ >nul

echo Build succeeded: ..\build\win64\SpectrumCoreUosSmoke.exe
popd
