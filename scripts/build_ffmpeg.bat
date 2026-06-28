@echo off
setlocal

set "LIB_ROOT=%~dp0..\lib\"
set "MSYS2_ROOT=c:\bin\msys64"
if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)

set "SRC_DIR=%LIB_ROOT%vendor\FFmpeg"
set "BUILD_ROOT=%LIB_ROOT%build\ffmpeg-win64"
set "BUILD_DIR=%BUILD_ROOT%\work"
set "INSTALL_DIR=%BUILD_ROOT%\install"
set "LOG_DIR=%BUILD_ROOT%\logs"

set "BASH_EXE=%MSYS2_ROOT%\usr\bin\bash.exe"
set "GCC_EXE=%MSYS2_ROOT%\mingw64\bin\gcc.exe"
set "PKG_CONFIG_EXE=%MSYS2_ROOT%\mingw64\bin\pkg-config.exe"
set "MAKE_EXE=%MSYS2_ROOT%\usr\bin\make.exe"
set "MAKE_CMD=make"

if defined BASH_EXE_OVERRIDE (
    set "BASH_EXE=%BASH_EXE_OVERRIDE%"
)
if defined GCC_EXE_OVERRIDE (
    set "GCC_EXE=%GCC_EXE_OVERRIDE%"
)
if defined PKG_CONFIG_EXE_OVERRIDE (
    set "PKG_CONFIG_EXE=%PKG_CONFIG_EXE_OVERRIDE%"
)
if defined MAKE_EXE_OVERRIDE (
    set "MAKE_EXE=%MAKE_EXE_OVERRIDE%"
)

if not exist "%MAKE_EXE%" (
    set "MAKE_EXE=%MSYS2_ROOT%\mingw64\bin\mingw32-make.exe"
    set "MAKE_CMD=mingw32-make"
)

if /I "%~1"=="clean" (
    echo Cleaning FFmpeg build artifacts...
    if exist "%BUILD_ROOT%" rmdir /S /Q "%BUILD_ROOT%"
    echo Done.
    exit /b 0
)

set "CONFIGURE_ONLY="
if /I "%~1"=="configure-only" (
    set "CONFIGURE_ONLY=1"
)

if not exist "%SRC_DIR%\configure" (
    echo ERROR: FFmpeg source tree not found.
    echo   Expected: %SRC_DIR%
    exit /b 1
)
if not exist "%BASH_EXE%" (
    echo ERROR: MSYS2 bash not found.
    echo   Expected: %BASH_EXE%
    exit /b 1
)
if not exist "%GCC_EXE%" (
    echo ERROR: MSYS2 MinGW GCC not found.
    echo   Expected: %GCC_EXE%
    exit /b 1
)
if not exist "%PKG_CONFIG_EXE%" (
    echo ERROR: pkg-config not found.
    echo   Expected: %PKG_CONFIG_EXE%
    exit /b 1
)
if not defined CONFIGURE_ONLY (
    if not exist "%MAKE_EXE%" (
        echo ERROR: GNU make not found.
        echo   Expected one of:
        echo     %MSYS2_ROOT%\usr\bin\make.exe
        echo     %MSYS2_ROOT%\mingw64\bin\mingw32-make.exe
        echo Install the MSYS2 make package or set MAKE_EXE_OVERRIDE.
        exit /b 1
    )
)

if not exist "%BUILD_ROOT%" mkdir "%BUILD_ROOT%"
if not exist "%BUILD_DIR%" mkdir "%BUILD_DIR%"
if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%"

set "PATH=%MSYS2_ROOT%\mingw64\bin;%MSYS2_ROOT%\usr\bin;%PATH%"

call :ToPosix "%SRC_DIR%" SRC_DIR_POSIX
call :ToPosix "%BUILD_DIR%" BUILD_DIR_POSIX
call :ToPosix "%INSTALL_DIR%" INSTALL_DIR_POSIX

set "CONFIGURE_LOG=%LOG_DIR%\configure.log"
set "BUILD_LOG=%LOG_DIR%\build.log"
set "INSTALL_LOG=%LOG_DIR%\install.log"

set "FFMPEG_FLAGS=--prefix=%INSTALL_DIR_POSIX% --bindir=%INSTALL_DIR_POSIX%/bin --arch=x86_64 --target-os=mingw32 --disable-doc --disable-debug --disable-indev=gdigrab --enable-gpl --disable-shared --enable-static --disable-filter=scale_d3d11 --disable-filter=scale_d3d12 --disable-filter=gfxcapture"

echo Configuring FFmpeg build from vendored source tree...
"%BASH_EXE%" -lc "cd '%BUILD_DIR_POSIX%' && '%SRC_DIR_POSIX%/configure' %FFMPEG_FLAGS%" > "%CONFIGURE_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: FFmpeg configure failed.
    echo   Log: %CONFIGURE_LOG%
    exit /b %ERRORLEVEL%
)

if defined CONFIGURE_ONLY (
    echo FFmpeg configure-only pass completed.
    echo   Build dir: %BUILD_DIR%
    echo   Log: %CONFIGURE_LOG%
    exit /b 0
)

echo Building ffmpeg.exe...
"%BASH_EXE%" -lc "cd '%BUILD_DIR_POSIX%' && %MAKE_CMD% -j%NUMBER_OF_PROCESSORS%" > "%BUILD_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: FFmpeg build failed.
    echo   Log: %BUILD_LOG%
    exit /b %ERRORLEVEL%
)

echo Installing ffmpeg.exe and companion artifacts...
"%BASH_EXE%" -lc "cd '%BUILD_DIR_POSIX%' && %MAKE_CMD% install" > "%INSTALL_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: FFmpeg install failed.
    echo   Log: %INSTALL_LOG%
    exit /b %ERRORLEVEL%
)

if not exist "%INSTALL_DIR%\bin\ffmpeg.exe" (
    echo ERROR: ffmpeg.exe was not produced.
    echo   Expected: %INSTALL_DIR%\bin\ffmpeg.exe
    exit /b 1
)

echo FFmpeg artifacts staged under:
echo   %INSTALL_DIR%
exit /b 0

:ToPosix
set "VALUE=%~1"
set "VALUE=%VALUE:\=/%"
set "VALUE=%VALUE::=%"
set "VALUE=/%VALUE%"
set "%~2=%VALUE%"
exit /b 0