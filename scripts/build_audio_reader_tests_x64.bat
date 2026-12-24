@echo off
setlocal

rem WA1.1: build the unified audio-reader tests (wav + libsndfile flac/ogg).
rem src/core + src/bindings/uos are on the -Fu path via fpc-x64.cfg.

set "ROOT_FPC_HOME=%~dp0..\..\VendorsCore\fpc\fpc-main"
set "ROOT_FPC_BIN=%ROOT_FPC_HOME%\bin\x86_64-win64"
set "CFG_FILE=%~dp0fpc-x64.cfg"
set "UOS_DLL_DIR=%~dp0..\src\bindings\uos\win64"

set "FPC=%ROOT_FPC_BIN%\fpc.exe"
if defined FPC_EXE_x64 (
    set "FPC=%FPC_EXE_x64%"
)
if not exist "%FPC%" ( echo ERROR: FPC compiler not found: %FPC% & exit /b 1 )
if not exist "%CFG_FILE%" ( echo ERROR: FPC config not found: %CFG_FILE% & exit /b 1 )

set "PATH=%ROOT_FPC_BIN%;%PATH%"

pushd "%~dp0"
if errorlevel 1 exit /b 1

if not exist ..\build\win64\dcu mkdir ..\build\win64\dcu

"%FPC%" -n @fpc-x64.cfg ..\tests\SpectrumCoreAudioReaderTests.pas
if %ERRORLEVEL% neq 0 (
    echo BUILD FAILED
    popd
    exit /b %ERRORLEVEL%
)

rem dev-only runtime: copy the uos decoder DLLs beside the exe
if exist "%UOS_DLL_DIR%\LibSndFile-64.dll"  copy /Y "%UOS_DLL_DIR%\LibSndFile-64.dll"  ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\LibMpg123-64.dll"   copy /Y "%UOS_DLL_DIR%\LibMpg123-64.dll"   ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\LibOpusFile-64.dll" copy /Y "%UOS_DLL_DIR%\LibOpusFile-64.dll" ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\libopus.dll"        copy /Y "%UOS_DLL_DIR%\libopus.dll"        ..\build\win64\ >nul
if exist "%UOS_DLL_DIR%\libogg.dll"         copy /Y "%UOS_DLL_DIR%\libogg.dll"         ..\build\win64\ >nul

echo Build succeeded: ..\build\win64\SpectrumCoreAudioReaderTests.exe
popd
