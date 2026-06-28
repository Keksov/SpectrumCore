@echo off
setlocal EnableDelayedExpansion

set "LIB_ROOT=%~dp0..\lib\"
set "MSYS2_ROOT=c:\bin\msys64"
set "VS_ROOT=C:\Program Files (x86)\Microsoft Visual Studio\2019\BuildTools"
set "WINDOWS_KITS_BIN=C:\Program Files (x86)\Windows Kits\10\bin\10.0.19041.0\x64"
if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)
if defined VS_ROOT_OVERRIDE (
    set "VS_ROOT=%VS_ROOT_OVERRIDE%"
)
if defined WINDOWS_KITS_BIN_OVERRIDE (
    set "WINDOWS_KITS_BIN=%WINDOWS_KITS_BIN_OVERRIDE%"
)

set "SRC_DIR=%LIB_ROOT%vendor\fftw-3.3.11"
set "BUILD_ROOT=%LIB_ROOT%build\fftw-static-win64"
set "CMAKE_BUILD_DIR=%BUILD_ROOT%\msvc"
set "INSTALL_DIR=%BUILD_ROOT%\install"
set "EXTRACT_DIR=%BUILD_ROOT%\rearchive"
set "CMAKE_EXE=%MSYS2_ROOT%\mingw64\bin\cmake.exe"
set "NINJA_EXE=%MSYS2_ROOT%\mingw64\bin\ninja.exe"
set "AR_EXE=%MSYS2_ROOT%\mingw64\bin\ar.exe"
set "GCC_EXE=%MSYS2_ROOT%\mingw64\bin\gcc.exe"
set "OBJCOPY_EXE=%MSYS2_ROOT%\mingw64\bin\objcopy.exe"
set "RANLIB_EXE=%MSYS2_ROOT%\mingw64\bin\ranlib.exe"
set "VS_DEV_CMD=%VS_ROOT%\Common7\Tools\VsDevCmd.bat"
set "VS_DEV_CMD_CALL=C:\PROGRA~3\MICROS~3\2019\BUILDT~1\Common7\Tools\VsDevCmd.bat"
set "CL_EXE=%VS_ROOT%\VC\Tools\MSVC\14.29.30133\bin\Hostx64\x64\cl.exe"
set "LIB_EXE=%VS_ROOT%\VC\Tools\MSVC\14.29.30133\bin\Hostx64\x64\lib.exe"
set "MSVCRT_LIB=%VS_ROOT%\VC\Tools\MSVC\14.29.30133\lib\x64\msvcrt.lib"
set "RC_EXE=%WINDOWS_KITS_BIN%\rc.exe"
set "MT_EXE=%WINDOWS_KITS_BIN%\mt.exe"
set "MSVC_ARCHIVE=%INSTALL_DIR%\lib\fftw3f.lib"
set "GNU_ARCHIVE=%INSTALL_DIR%\lib\libfftw3f.a"
set "CHKSTK_WRAPPER_SRC=%LIB_ROOT%vendor\fftw\shim\src\chkstk_wrapper.S"
set "MSVC_FFTW_FLAGS=/D_CRT_SECURE_NO_WARNINGS /GS- /Gs2147483647"

if defined VS_DEV_CMD_CALL_OVERRIDE (
    set "VS_DEV_CMD_CALL=%VS_DEV_CMD_CALL_OVERRIDE%"
)

for %%I in ("%CL_EXE%") do set "CL_EXE_DOS=%%~sI"
for %%I in ("%LIB_EXE%") do set "LIB_EXE_DOS=%%~sI"
for %%I in ("%MSVCRT_LIB%") do set "MSVCRT_LIB_DOS=%%~sI"
for %%I in ("%RC_EXE%") do set "RC_EXE_DOS=%%~sI"
for %%I in ("%MT_EXE%") do set "MT_EXE_DOS=%%~sI"

if not exist "%SRC_DIR%\CMakeLists.txt" (
    echo ERROR: FFTW source tree not found.
    echo   Expected: %SRC_DIR%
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
if not exist "%AR_EXE%" (
    echo ERROR: MSYS2 ar not found.
    echo   Expected: %AR_EXE%
    exit /b 1
)
if not exist "%GCC_EXE%" (
    echo ERROR: MSYS2 gcc not found.
    echo   Expected: %GCC_EXE%
    exit /b 1
)
if not exist "%OBJCOPY_EXE%" (
    echo ERROR: MSYS2 objcopy not found.
    echo   Expected: %OBJCOPY_EXE%
    exit /b 1
)
if not exist "%RANLIB_EXE%" (
    echo ERROR: MSYS2 ranlib not found.
    echo   Expected: %RANLIB_EXE%
    exit /b 1
)
if not exist "%VS_DEV_CMD_CALL%" (
    echo ERROR: VsDevCmd.bat not found.
    echo   Expected: %VS_DEV_CMD_CALL%
    exit /b 1
)
if not exist "%CL_EXE_DOS%" (
    echo ERROR: cl.exe not found.
    echo   Expected: %CL_EXE_DOS%
    exit /b 1
)
if not exist "%LIB_EXE_DOS%" (
    echo ERROR: lib.exe not found.
    echo   Expected: %LIB_EXE_DOS%
    exit /b 1
)
if not exist "%MSVCRT_LIB_DOS%" (
    echo ERROR: msvcrt.lib not found.
    echo   Expected: %MSVCRT_LIB_DOS%
    exit /b 1
)
if not exist "%RC_EXE_DOS%" (
    echo ERROR: rc.exe not found.
    echo   Expected: %RC_EXE_DOS%
    exit /b 1
)
if not exist "%MT_EXE_DOS%" (
    echo ERROR: mt.exe not found.
    echo   Expected: %MT_EXE_DOS%
    exit /b 1
)
if not exist "%CHKSTK_WRAPPER_SRC%" (
    echo ERROR: GNU chkstk wrapper source not found.
    echo   Expected: %CHKSTK_WRAPPER_SRC%
    exit /b 1
)
if "%~1"=="clean" (
    echo Cleaning FFTW static build artifacts...
    if exist "%BUILD_ROOT%" rmdir /S /Q "%BUILD_ROOT%"
    echo Done.
    exit /b 0
)

if not exist "%BUILD_ROOT%" mkdir "%BUILD_ROOT%"

call "%VS_DEV_CMD_CALL%" -arch=x64 -host_arch=x64 >nul
if errorlevel 1 (
        echo ERROR: VsDevCmd.bat failed.
        exit /b %ERRORLEVEL%
)

set "PATH=%MSYS2_ROOT%\mingw64\bin;%PATH%"

echo Configuring FFTW static build...
"%CMAKE_EXE%" -S "%SRC_DIR%" -B "%CMAKE_BUILD_DIR%" -G Ninja ^
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 ^
    -DCMAKE_C_COMPILER=cl ^
    -DCMAKE_CXX_COMPILER=cl ^
    -DCMAKE_RC_COMPILER=rc ^
    -DCMAKE_MT=mt ^
    -DCMAKE_C_FLAGS="%MSVC_FFTW_FLAGS%" ^
    -DCMAKE_CXX_FLAGS="%MSVC_FFTW_FLAGS%" ^
    -DCMAKE_BUILD_TYPE=Release ^
    -DBUILD_SHARED_LIBS=OFF ^
    -DBUILD_TESTS=OFF ^
    -DENABLE_FLOAT=ON ^
    -DENABLE_THREADS=OFF ^
    -DENABLE_OPENMP=OFF ^
    -DDISABLE_FORTRAN=ON ^
    -DCMAKE_INSTALL_PREFIX="%INSTALL_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo Building FFTW static artifacts...
"%CMAKE_EXE%" --build "%CMAKE_BUILD_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo Installing FFTW static artifacts...
"%CMAKE_EXE%" --install "%CMAKE_BUILD_DIR%"
if errorlevel 1 exit /b %ERRORLEVEL%

if not exist "%MSVC_ARCHIVE%" (
    echo ERROR: MSVC FFTW archive not found after install.
    echo   Expected: %MSVC_ARCHIVE%
    exit /b 1
)

echo Repacking FFTW archive into GNU ar format for FPC...
if exist "%EXTRACT_DIR%" rmdir /S /Q "%EXTRACT_DIR%"
mkdir "%EXTRACT_DIR%"

pushd "%EXTRACT_DIR%"
set /a INDEX=0
for /f "usebackq delims=" %%M in (`lib.exe /LIST "%MSVC_ARCHIVE%"`) do (
    echo %%M| findstr /R /C:"\.obj$" >nul
    if not errorlevel 1 (
        set /a INDEX+=1
        lib.exe /EXTRACT:%%M "%MSVC_ARCHIVE%" >nul
        for %%F in ("%%~nxM") do set "LEAF=%%~nxF"
        if not exist "!LEAF!" (
            echo ERROR: Failed to extract archive member %%M
            popd
            exit /b 1
        )
        move /Y "!LEAF!" "!INDEX!_!LEAF!" >nul
        "%OBJCOPY_EXE%" --remove-section=.xdata --remove-section=.pdata "!INDEX!_!LEAF!" >nul
        if errorlevel 1 (
            echo ERROR: Failed to strip unwind COMDAT sections from !INDEX!_!LEAF!
            popd
            exit /b 1
        )
    )
)
set "GCC_VERSION_DIR="
for /d %%I in ("%MSYS2_ROOT%\mingw64\lib\gcc\x86_64-w64-mingw32\*") do set "GCC_VERSION_DIR=%%~fI"
if not defined GCC_VERSION_DIR (
    echo ERROR: Failed to locate MSYS2 libgcc directory.
    popd
    exit /b 1
)
set "LIBGCC_ARCHIVE=!GCC_VERSION_DIR!\libgcc.a"
if not exist "!LIBGCC_ARCHIVE!" (
    echo ERROR: libgcc archive not found.
    echo   Expected: !LIBGCC_ARCHIVE!
    popd
    exit /b 1
)
"%AR_EXE%" x "!LIBGCC_ARCHIVE!" _chkstk_ms.o
if errorlevel 1 (
    echo ERROR: Failed to extract _chkstk_ms.o from !LIBGCC_ARCHIVE!
    popd
    exit /b 1
)
if not exist "_chkstk_ms.o" (
    echo ERROR: GNU _chkstk_ms.o was not extracted.
    popd
    exit /b 1
)
move /Y "_chkstk_ms.o" "gnu_chkstk_ms.obj" >nul
"%GCC_EXE%" -c -o "gnu_chkstk_wrapper.obj" "%CHKSTK_WRAPPER_SRC%"
if errorlevel 1 (
    echo ERROR: Failed to compile GNU chkstk wrapper.
    popd
    exit /b 1
)
if not exist "gnu_chkstk_wrapper.obj" (
    echo ERROR: GNU chkstk wrapper object was not created.
    popd
    exit /b 1
)
popd

if exist "%GNU_ARCHIVE%" del /Q "%GNU_ARCHIVE%"
for %%O in ("%EXTRACT_DIR%\*.obj") do (
    "%AR_EXE%" r "%GNU_ARCHIVE%" "%%~fO" >nul
    if errorlevel 1 exit /b %ERRORLEVEL%
)
"%RANLIB_EXE%" "%GNU_ARCHIVE%"
if errorlevel 1 exit /b %ERRORLEVEL%

if not exist "%GNU_ARCHIVE%" (
    echo ERROR: GNU FFTW archive was not created.
    echo   Expected: %GNU_ARCHIVE%
    exit /b 1
)

echo FFTW static artifacts staged under:
 echo   %INSTALL_DIR%
