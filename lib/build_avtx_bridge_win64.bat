@echo off
setlocal

set "LIB_ROOT=%~dp0"
set "MSYS2_ROOT=c:\bin\msys64"
if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)

set "SRC_DIR=%LIB_ROOT%vendor\avtx\bridge"
set "BUILD_DIR=%LIB_ROOT%build\avtx-bridge-win64"
set "INSTALL_DIR=%BUILD_DIR%\install"
set "CMAKE_EXE=%MSYS2_ROOT%\mingw64\bin\cmake.exe"
set "NINJA_EXE=%MSYS2_ROOT%\mingw64\bin\ninja.exe"
set "GCC_EXE=%MSYS2_ROOT%\mingw64\bin\gcc.exe"
set "AR_EXE=%MSYS2_ROOT%\mingw64\bin\ar.exe"
set "RANLIB_EXE=%MSYS2_ROOT%\mingw64\bin\ranlib.exe"

if not exist "%SRC_DIR%\CMakeLists.txt" (
    echo ERROR: AVTX bridge source tree not found.
    echo   Expected: %SRC_DIR%
    echo Populate SpectrumCore\lib\vendor\avtx\bridge before running this script.
    exit /b 1
)

if not exist "%CMAKE_EXE%" (
    echo ERROR: MSYS2 CMake not found.
    echo   Expected: %CMAKE_EXE%
    exit /b 1
)
if not exist "%NINJA_EXE%" (
    echo ERROR: MSYS2 Ninja not found.
    echo   Expected: %NINJA_EXE%
    exit /b 1
)
if not exist "%GCC_EXE%" (
    echo ERROR: MSYS2 GCC not found.
    echo   Expected: %GCC_EXE%
    exit /b 1
)
if not exist "%AR_EXE%" (
    echo ERROR: MSYS2 ar not found.
    echo   Expected: %AR_EXE%
    exit /b 1
)
if not exist "%RANLIB_EXE%" (
    echo ERROR: MSYS2 ranlib not found.
    echo   Expected: %RANLIB_EXE%
    exit /b 1
)

if "%~1"=="clean" (
    echo Cleaning AVTX bridge build artifacts...
    if exist "%BUILD_DIR%" rmdir /S /Q "%BUILD_DIR%"
    echo Done.
    exit /b 0
)

if not exist "%BUILD_DIR%" mkdir "%BUILD_DIR%"
if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%"

set "PATH=%MSYS2_ROOT%\mingw64\bin;%MSYS2_ROOT%\usr\bin;%PATH%"

echo Configuring AVTX bridge build...
"%CMAKE_EXE%" -S "%SRC_DIR%" -B "%BUILD_DIR%" -G Ninja ^
  -DCMAKE_BUILD_TYPE=Release ^
  -DBUILD_SHARED_LIBS=OFF ^
  -DCMAKE_C_COMPILER="%GCC_EXE%" ^
  -DCMAKE_AR="%AR_EXE%" ^
  -DCMAKE_RANLIB="%RANLIB_EXE%" ^
  -DCMAKE_INSTALL_PREFIX="%INSTALL_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo Building AVTX bridge artifacts...
"%CMAKE_EXE%" --build "%BUILD_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo Installing AVTX bridge artifacts...
"%CMAKE_EXE%" --install "%BUILD_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo AVTX bridge artifacts staged under:
 echo   %INSTALL_DIR%
