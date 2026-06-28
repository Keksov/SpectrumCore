@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "LIB_ROOT=%~dp0..\lib\"
set "MSYS2_ROOT=c:\bin\msys64"
if defined MSYS2_ROOT_OVERRIDE (
    set "MSYS2_ROOT=%MSYS2_ROOT_OVERRIDE%"
)

set "SRC_DIR=%LIB_ROOT%vendor\avtx\bridge"
set "BUILD_DIR=%LIB_ROOT%build\avtx-bridge-win64"
set "INSTALL_DIR=%BUILD_DIR%\install"
set "PATCH_DIR=%~dp0..\patches\avtx"
set "PRISTINE_MANIFEST=%PATCH_DIR%\pristine-sha256.txt"
for %%I in ("%LIB_ROOT%..") do set "REPO_ROOT=%%~fI"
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

set "GIT_EXE=git"
where git >nul 2>nul
if errorlevel 1 (
    if exist "%MSYS2_ROOT%\usr\bin\git.exe" (
        set "GIT_EXE=%MSYS2_ROOT%\usr\bin\git.exe"
    ) else (
        echo ERROR: git executable not found in PATH and MSYS2 fallback missing.
        exit /b 1
    )
)

set "HASH_EXE=certutil"
where "%HASH_EXE%" >nul 2>nul
if errorlevel 1 (
    echo ERROR: certutil executable not found in PATH. Required for SHA256 baseline verification.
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

call :apply_patch_stack
if errorlevel 1 exit /b 1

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

goto :eof

rem Idempotently bring the vendor tree to the fully-patched state.
rem
rem git apply --check validates every hunk against the on-disk file and does NOT
rem model cumulative in-memory state across patches, so a non-destructive per-patch
rem "already applied?" probe is unreliable when several patches stack on the same
rem file (e.g. 0002 DCT then 0003 DST both edit avtx_tx_dct.c). Instead we use the
rem quilt-style "pop -a / push -a" idiom: first unwind any applied patches in
rem reverse order (mutating back toward the pinned baseline), then re-apply the
rem whole stack forward. This is correct for clean, fully-applied and partial trees.
:apply_patch_stack
if not exist "%PATCH_DIR%\*.patch" goto :eof

set "PATCH_COUNT=0"
for /f "delims=" %%P in ('dir /b /a:-d /o:n "%PATCH_DIR%\*.patch" 2^>nul') do set /a PATCH_COUNT+=1
if %PATCH_COUNT%==0 goto :eof

echo Applying AVTX vendor patches...

rem 1) Unwind already-applied patches (descending order) back to the baseline.
for /f "delims=" %%P in ('dir /b /a:-d /o:-n "%PATCH_DIR%\*.patch" 2^>nul') do (
    "%GIT_EXE%" -C "%REPO_ROOT%" apply --reverse --check --recount --ignore-space-change --ignore-whitespace "%PATCH_DIR%\%%P" >nul 2>nul
    if not errorlevel 1 (
        "%GIT_EXE%" -C "%REPO_ROOT%" apply --reverse --ignore-space-change --ignore-whitespace "%PATCH_DIR%\%%P" >nul 2>nul
    )
)

call :verify_pristine_manifest
if errorlevel 1 exit /b 1

rem 2) Re-apply the whole stack forward (ascending order) from the baseline.
for /f "delims=" %%P in ('dir /b /a:-d /o:n "%PATCH_DIR%\*.patch" 2^>nul') do (
    "%GIT_EXE%" -C "%REPO_ROOT%" apply --check --recount --ignore-space-change --ignore-whitespace "%PATCH_DIR%\%%P" >nul 2>nul
    if errorlevel 1 (
        echo ERROR: AVTX vendor patch does not apply cleanly after baseline reset: %%P
        echo   Patch dir: %PATCH_DIR%
        exit /b 1
    )
    "%GIT_EXE%" -C "%REPO_ROOT%" apply --ignore-space-change --ignore-whitespace "%PATCH_DIR%\%%P"
    if errorlevel 1 (
        echo ERROR: Failed to apply AVTX vendor patch: %%P
        exit /b 1
    )
)

echo   applied %PATCH_COUNT% patch^(es^)
goto :eof

:verify_pristine_manifest
if not exist "%PRISTINE_MANIFEST%" (
    echo ERROR: Pristine SHA256 manifest is missing.
    echo   Expected: %PRISTINE_MANIFEST%
    exit /b 1
)

set "PRISTINE_COUNT=0"
for /f "usebackq eol=# tokens=1,2 delims=|" %%A in ("%PRISTINE_MANIFEST%") do (
    set "EXPECTED_HASH=%%~A"
    set "REL_PATH=%%~B"

    if defined EXPECTED_HASH (
        if not defined REL_PATH (
            echo ERROR: Malformed manifest line in %PRISTINE_MANIFEST%
            echo   expected format: SHA256^|repo-relative-path
            exit /b 1
        )

        set /a PRISTINE_COUNT+=1
        call :compute_sha256 "%REPO_ROOT%\!REL_PATH!" ACTUAL_HASH
        if errorlevel 1 exit /b 1

        if /I not "!ACTUAL_HASH!"=="!EXPECTED_HASH!" (
            echo ERROR: Pristine baseline hash mismatch for !REL_PATH!
            echo   expected: !EXPECTED_HASH!
            echo   actual:   !ACTUAL_HASH!
            echo   Baseline vendor source differs from pinned manifest; aborting patch apply.
            exit /b 1
        )
    )
)

if !PRISTINE_COUNT! EQU 0 (
    echo ERROR: Pristine SHA256 manifest has no entries: %PRISTINE_MANIFEST%
    exit /b 1
)

echo   verified pristine baseline !PRISTINE_COUNT! file^(s^)
exit /b 0

:compute_sha256
set "%~2="
if not exist "%~1" (
    echo ERROR: Manifest file entry not found on disk.
    echo   Missing: %~1
    exit /b 1
)

set "HASH_VALUE="
for /f "skip=1 delims=" %%H in ('%HASH_EXE% -hashfile "%~1" SHA256 2^>nul ^| findstr /R /V /C:"^SHA256 hash of file" /C:"^CertUtil:" /C:"^$"') do (
    if not defined HASH_VALUE set "HASH_VALUE=%%H"
)

if not defined HASH_VALUE (
    echo ERROR: Failed to compute SHA256 for %~1
    exit /b 1
)

set "HASH_VALUE=!HASH_VALUE: =!"
set "%~2=!HASH_VALUE!"

set "HASH_VALUE="
exit /b 0
