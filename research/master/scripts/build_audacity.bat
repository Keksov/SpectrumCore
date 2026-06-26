@echo off
setlocal EnableExtensions EnableDelayedExpansion

set http_proxy=http://127.0.0.1:2080
set https_proxy=%http_proxy%

set "SCRIPT_DIR=%~dp0"
for %%I in ("%SCRIPT_DIR%..") do set "AUDACITY_WORK_ROOT=%%~fI"
for %%I in ("%AUDACITY_WORK_ROOT%\..\..") do set "LIB_ROOT=%%~fI"

set "SRC_DIR=%LIB_ROOT%\vendor\audacity\master"
set "ARTIFACT_ROOT=%AUDACITY_WORK_ROOT%\build\audacity-win64"
set "BUILD_ROOT=%LIB_ROOT%\b\a4"

set "VCVARS_BAT=vcvars64.bat"
set "QT_ROOT=%LIB_ROOT%\vendor\qt"
set "CMAKE_EXE=cmake"
set "GENERATOR=Visual Studio 17 2022"
set "BUILD_CONFIG=RelWithDebInfo"
set "CMAKE_BUILD_TYPE=%BUILD_CONFIG%"
set "AU4_BUILD_MODE=dev"
set "AU4_BUILD_CONFIGURATION=app"
set "APPLY_AUDACITY_PATCHES=1"
set "AUDACITY_PATCH_FILE=%AUDACITY_WORK_ROOT%\patches\audacity\0001-winwindowscontroller-undef-error.patch"
set "AUDACITY_PATCH_REPO=%SRC_DIR%\muse"
set "EXPECTED_MOD_SCRIPT_PIPE_DIR=%LIB_ROOT%\vendor\audacity\master\au3\modules\scripting\mod-script-pipe"
set "MOD_SCRIPT_PIPE_DIR=%EXPECTED_MOD_SCRIPT_PIPE_DIR%"
set "BUILD_PARALLEL=%NUMBER_OF_PROCESSORS%"
if not defined BUILD_PARALLEL set "BUILD_PARALLEL=4"
if %BUILD_PARALLEL% GTR 8 set "BUILD_PARALLEL=8"

if defined VCVARS_BAT_OVERRIDE set "VCVARS_BAT=%VCVARS_BAT_OVERRIDE%"
if defined QT_ROOT_OVERRIDE set "QT_ROOT=%QT_ROOT_OVERRIDE%"
if defined QT_DIR_OVERRIDE set "QT_DIR=%QT_DIR_OVERRIDE%"
if defined CMAKE_EXE_OVERRIDE set "CMAKE_EXE=%CMAKE_EXE_OVERRIDE%"
if defined BUILD_CONFIG_OVERRIDE set "BUILD_CONFIG=%BUILD_CONFIG_OVERRIDE%"
if defined CMAKE_BUILD_TYPE_OVERRIDE set "CMAKE_BUILD_TYPE=%CMAKE_BUILD_TYPE_OVERRIDE%"
if defined AU4_BUILD_MODE_OVERRIDE set "AU4_BUILD_MODE=%AU4_BUILD_MODE_OVERRIDE%"
if defined AU4_BUILD_CONFIGURATION_OVERRIDE set "AU4_BUILD_CONFIGURATION=%AU4_BUILD_CONFIGURATION_OVERRIDE%"
if defined APPLY_AUDACITY_PATCHES_OVERRIDE set "APPLY_AUDACITY_PATCHES=%APPLY_AUDACITY_PATCHES_OVERRIDE%"
if defined AUDACITY_PATCH_FILE_OVERRIDE set "AUDACITY_PATCH_FILE=%AUDACITY_PATCH_FILE_OVERRIDE%"
if defined AUDACITY_PATCH_REPO_OVERRIDE set "AUDACITY_PATCH_REPO=%AUDACITY_PATCH_REPO_OVERRIDE%"
if defined MOD_SCRIPT_PIPE_DIR_OVERRIDE set "MOD_SCRIPT_PIPE_DIR=%MOD_SCRIPT_PIPE_DIR_OVERRIDE%"
if defined BUILD_PARALLEL_OVERRIDE set "BUILD_PARALLEL=%BUILD_PARALLEL_OVERRIDE%"
if defined ARTIFACT_ROOT_OVERRIDE set "ARTIFACT_ROOT=%ARTIFACT_ROOT_OVERRIDE%"
if defined BUILD_ROOT_OVERRIDE set "BUILD_ROOT=%BUILD_ROOT_OVERRIDE%"

set "BUILD_DIR=%BUILD_ROOT%\work"
set "INSTALL_DIR=%ARTIFACT_ROOT%\install"
set "LOG_DIR=%ARTIFACT_ROOT%\logs"

if defined BUILD_DIR_OVERRIDE set "BUILD_DIR=%BUILD_DIR_OVERRIDE%"
if defined INSTALL_DIR_OVERRIDE set "INSTALL_DIR=%INSTALL_DIR_OVERRIDE%"
if defined LOG_DIR_OVERRIDE set "LOG_DIR=%LOG_DIR_OVERRIDE%"

if /I "%~1"=="help" goto :Usage
if /I "%~1"=="--help" goto :Usage
if /I "%~1"=="/?" goto :Usage

if /I "%~1"=="clean" goto :Clean

set "CONFIGURE_ONLY="
if /I "%~1"=="configure-only" set "CONFIGURE_ONLY=1"

if not exist "%SRC_DIR%\CMakeLists.txt" (
    echo ERROR: Audacity source tree not found.
    echo   Expected: %SRC_DIR%
    exit /b 1
)

if /I not "%MOD_SCRIPT_PIPE_DIR%"=="%EXPECTED_MOD_SCRIPT_PIPE_DIR%" (
    echo ERROR: AU4 build must use mod-script-pipe from:
    echo   %EXPECTED_MOD_SCRIPT_PIPE_DIR%
    echo Current value:
    echo   %MOD_SCRIPT_PIPE_DIR%
    exit /b 1
)

if not exist "%MOD_SCRIPT_PIPE_DIR%\CMakeLists.txt" (
    echo ERROR: Required mod-script-pipe source was not found.
    echo   Expected: %MOD_SCRIPT_PIPE_DIR%\CMakeLists.txt
    exit /b 1
)

call :EnsureNoActiveBuildProcess
if errorlevel 1 exit /b %ERRORLEVEL%

call :VerifyModScriptPipeCMakeWiring
if errorlevel 1 exit /b %ERRORLEVEL%

call :ApplyAudacityPatches
if errorlevel 1 exit /b %ERRORLEVEL%

call :ResolveVcvarsBat
if errorlevel 1 exit /b %ERRORLEVEL%

call :ResolveQtRoot
if errorlevel 1 exit /b %ERRORLEVEL%

call :ResolveQtDir
if errorlevel 1 exit /b %ERRORLEVEL%

set "QT6_DIR=%QT_DIR%\lib\cmake\Qt6"
if not exist "%QT6_DIR%\Qt6Config.cmake" (
    echo ERROR: Qt6 CMake package not found.
    echo   Expected: %QT6_DIR%\Qt6Config.cmake
    exit /b 1
)
if not exist "%QT_DIR%\lib\cmake\Qt6Core5Compat\Qt6Core5CompatConfig.cmake" (
    echo ERROR: Missing Qt component Core5Compat.
    echo Install Qt module: Qt 5 Compatibility Module.
    exit /b 1
)
if not exist "%QT_DIR%\lib\cmake\Qt6NetworkAuth\Qt6NetworkAuthConfig.cmake" (
    echo ERROR: Missing Qt component NetworkAuth.
    echo Install Qt module: Qt Network Authorization.
    exit /b 1
)
if not exist "%QT_DIR%\lib\cmake\Qt6ShaderTools\Qt6ShaderToolsConfig.cmake" (
    echo ERROR: Missing Qt component ShaderTools.
    echo Install Qt module: Qt Shader Tools.
    exit /b 1
)
if not exist "%QT_DIR%\lib\cmake\Qt6StateMachine\Qt6StateMachineConfig.cmake" (
    echo ERROR: Missing Qt component StateMachine.
    echo Install Qt module: Qt State Machines.
    exit /b 1
)
if not exist "%QT_DIR%\lib\cmake\Qt6GuiPrivate\Qt6GuiPrivateConfig.cmake" (
    echo ERROR: Missing Qt private component GuiPrivate.
    echo Reinstall or update the selected Qt kit so Qt6GuiPrivate is available.
    exit /b 1
)

if not exist "%BUILD_ROOT%" mkdir "%BUILD_ROOT%"
if not exist "%BUILD_DIR%" mkdir "%BUILD_DIR%"
if not exist "%INSTALL_DIR%" mkdir "%INSTALL_DIR%"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%"

set "LEGACYTREE_MOC_TEST=%BUILD_DIR%\muse\framework\uicomponents\qml\Muse\UiComponents\LegacyTreeView\muse_legacytreeview_qmlplugin_autogen\include_%BUILD_CONFIG%\muse_legacytreeview_qmlplugin_Muse_UiComponents_LegacyTreeViewPlugin.moc"
call :StrLen "%LEGACYTREE_MOC_TEST%" LEGACYTREE_MOC_PATH_LEN
if %LEGACYTREE_MOC_PATH_LEN% GEQ 259 (
    echo ERROR: Build path is too long for MSVC and Qt generated files.
    echo   Computed path length: %LEGACYTREE_MOC_PATH_LEN%
    echo   Current BUILD_DIR: %BUILD_DIR%
    echo   Suggested fix: shorten BUILD_ROOT_OVERRIDE, e.g. set BUILD_ROOT_OVERRIDE=b\a4
    exit /b 1
)

set "VCVARS_LOG=%LOG_DIR%\vcvars64.log"
set "CONFIGURE_LOG=%LOG_DIR%\configure.log"
set "BUILD_LOG=%LOG_DIR%\build.log"
set "INSTALL_LOG=%LOG_DIR%\install.log"

call "%VCVARS_BAT%" > "%VCVARS_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: Failed to initialize VS compiler environment.
    echo   Log: %VCVARS_LOG%
    exit /b %ERRORLEVEL%
)

"%CMAKE_EXE%" --version >nul 2>&1
if errorlevel 1 (
    echo ERROR: CMake is not available.
    echo   Tried command: %CMAKE_EXE%
    exit /b 1
)

set "QTDIR=%QT_DIR%"
set "CMAKE_PREFIX_PATH=%QT_DIR%;%QT_DIR%\lib\cmake;%CMAKE_PREFIX_PATH%"
set "PATH=%QT_DIR%\bin;%PATH%"

echo Configuring Audacity with Qt from:
echo   %QT_DIR%

"%CMAKE_EXE%" -S "%SRC_DIR%" -B "%BUILD_DIR%" -G "%GENERATOR%" -A x64 ^
    -DCMAKE_INSTALL_PREFIX="%INSTALL_DIR%" ^
    -DCMAKE_BUILD_TYPE="%CMAKE_BUILD_TYPE%" ^
    -DCMAKE_PREFIX_PATH="%QT_DIR%" ^
    -DQt6_DIR="%QT6_DIR%" ^
    -DAU4_BUILD_MODE=%AU4_BUILD_MODE% ^
    -DAU4_BUILD_CONFIGURATION=%AU4_BUILD_CONFIGURATION% > "%CONFIGURE_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: Audacity configure failed.
    echo   Log: %CONFIGURE_LOG%
    exit /b %ERRORLEVEL%
)

if not exist "%BUILD_DIR%\CMakeCache.txt" (
    echo ERROR: Configure did not produce CMake cache.
    echo   Expected: %BUILD_DIR%\CMakeCache.txt
    echo Another configure process may still be running or files are locked.
    echo   Configure log: %CONFIGURE_LOG%
    exit /b 1
)

if defined CONFIGURE_ONLY (
    echo Audacity configure-only pass completed.
    echo   Build dir: %BUILD_DIR%
    echo   Log: %CONFIGURE_LOG%
    exit /b 0
)

echo Building Audacity ^(%BUILD_CONFIG%^) with --parallel %BUILD_PARALLEL%...
echo [build_audacity] Initial build with --parallel %BUILD_PARALLEL% > "%BUILD_LOG%"
"%CMAKE_EXE%" --build "%BUILD_DIR%" --config "%BUILD_CONFIG%" --parallel %BUILD_PARALLEL% >> "%BUILD_LOG%" 2>&1
if errorlevel 1 (
    if "%BUILD_PARALLEL%"=="1" (
        echo ERROR: Audacity build failed.
        echo   Log: %BUILD_LOG%
        exit /b %ERRORLEVEL%
    )

    call :ShouldRetrySerialBuild
    if errorlevel 1 (
        echo ERROR: Audacity build failed.
        echo   Log: %BUILD_LOG%
        exit /b %ERRORLEVEL%
    )

    echo WARNING: Build failed due to MSVC memory pressure ^(C3859/C1076^).
    echo          Retrying with --parallel 1...
    echo.>> "%BUILD_LOG%"
    echo [build_audacity] Retrying with --parallel 1 after C3859/C1076.>> "%BUILD_LOG%"
    "%CMAKE_EXE%" --build "%BUILD_DIR%" --config "%BUILD_CONFIG%" --parallel 1 >> "%BUILD_LOG%" 2>&1
    if errorlevel 1 (
        echo ERROR: Audacity build failed.
        echo   Log: %BUILD_LOG%
        exit /b %ERRORLEVEL%
    )
)

echo Installing Audacity artifacts...
"%CMAKE_EXE%" --install "%BUILD_DIR%" --config "%BUILD_CONFIG%" --prefix "%INSTALL_DIR%" > "%INSTALL_LOG%" 2>&1
if errorlevel 1 (
    echo ERROR: Audacity install failed.
    echo   Log: %INSTALL_LOG%
    exit /b %ERRORLEVEL%
)

set "AUDACITY_EXE="
if exist "%INSTALL_DIR%\bin\Audacity4.exe" set "AUDACITY_EXE=%INSTALL_DIR%\bin\Audacity4.exe"
if not defined AUDACITY_EXE if exist "%INSTALL_DIR%\bin\Audacity.exe" set "AUDACITY_EXE=%INSTALL_DIR%\bin\Audacity.exe"

if not defined AUDACITY_EXE (
    echo ERROR: Audacity executable was not produced in install tree.
    echo   Checked:
    echo     %INSTALL_DIR%\bin\Audacity4.exe
    echo     %INSTALL_DIR%\bin\Audacity.exe
    echo   Configure log: %CONFIGURE_LOG%
    echo   Build log: %BUILD_LOG%
    echo   Install log: %INSTALL_LOG%
    exit /b 1
)

echo Audacity artifacts staged under:
echo   %INSTALL_DIR%
echo Main executable:
echo   %AUDACITY_EXE%
exit /b 0

:Clean
echo Cleaning Audacity build artifacts...
if exist "%BUILD_ROOT%" rmdir /S /Q "%BUILD_ROOT%"
if exist "%ARTIFACT_ROOT%" rmdir /S /Q "%ARTIFACT_ROOT%"
echo Done.
exit /b 0

:StrLen
setlocal EnableDelayedExpansion
set "STR=%~1"
set /a LEN=0
:StrLenLoop
if defined STR (
    set "STR=!STR:~1!"
    set /a LEN+=1
    goto StrLenLoop
)
endlocal & set "%~2=%LEN%"
exit /b 0

:ShouldRetrySerialBuild
findstr /C:"error C3859" /C:"error C1076" "%BUILD_LOG%" >nul
if errorlevel 1 exit /b 1
exit /b 0

:ApplyAudacityPatches
if /I "%APPLY_AUDACITY_PATCHES%"=="0" exit /b 0

git --version >nul 2>&1
if errorlevel 1 (
    echo ERROR: Git is required to apply local Audacity patches.
    exit /b 1
)

if not exist "%AUDACITY_PATCH_REPO%" (
    echo ERROR: Audacity patch repository path not found.
    echo   Expected: %AUDACITY_PATCH_REPO%
    exit /b 1
)

git -C "%AUDACITY_PATCH_REPO%" rev-parse --is-inside-work-tree >nul 2>&1
if errorlevel 1 (
    echo ERROR: Audacity patch repository is not a Git working tree.
    echo   Path: %AUDACITY_PATCH_REPO%
    echo Ensure submodules are initialized: git submodule update --init --recursive
    exit /b 1
)

if not exist "%AUDACITY_PATCH_FILE%" (
    echo ERROR: Audacity patch file not found.
    echo   Expected: %AUDACITY_PATCH_FILE%
    exit /b 1
)

call :ApplyGitPatch "%AUDACITY_PATCH_REPO%" "%AUDACITY_PATCH_FILE%" "winwindowscontroller ERROR macro guard"
if errorlevel 1 exit /b %ERRORLEVEL%
exit /b 0

:ApplyGitPatch
setlocal
set "PATCH_REPO=%~1"
set "PATCH_FILE=%~2"
set "PATCH_NAME=%~3"

git -C "%PATCH_REPO%" apply --check --reverse --ignore-space-change --ignore-whitespace "%PATCH_FILE%" >nul 2>&1
if not errorlevel 1 (
    echo [audacity-patch] Already applied: %PATCH_NAME%
    endlocal & exit /b 0
)

git -C "%PATCH_REPO%" apply --check --ignore-space-change --ignore-whitespace "%PATCH_FILE%" >nul 2>&1
if errorlevel 1 (
    echo ERROR: Failed patch pre-check for %PATCH_NAME%.
    echo   Patch: %PATCH_FILE%
    echo   Upstream file likely changed; update patch content.
    endlocal & exit /b 1
)

git -C "%PATCH_REPO%" apply --ignore-space-change --ignore-whitespace "%PATCH_FILE%" >nul 2>&1
if errorlevel 1 (
    echo ERROR: Failed to apply patch %PATCH_NAME%.
    echo   Patch: %PATCH_FILE%
    endlocal & exit /b 1
)

echo [audacity-patch] Applied: %PATCH_NAME%
endlocal & exit /b 0

:VerifyModScriptPipeCMakeWiring
findstr /I /C:"scripting" "%SRC_DIR%\au3\modules\CMakeLists.txt" >nul
if errorlevel 1 (
    echo ERROR: AU4 modules list does not include scripting group.
    echo   File: %SRC_DIR%\au3\modules\CMakeLists.txt
    exit /b 1
)

findstr /I /C:"mod-script-pipe" "%SRC_DIR%\au3\modules\scripting\CMakeLists.txt" >nul
if errorlevel 1 (
    echo ERROR: AU4 scripting modules list does not include mod-script-pipe.
    echo   File: %SRC_DIR%\au3\modules\scripting\CMakeLists.txt
    exit /b 1
)

findstr /I /C:"audacity_module( mod-script-pipe" "%MOD_SCRIPT_PIPE_DIR%\CMakeLists.txt" >nul
if errorlevel 1 (
    echo ERROR: mod-script-pipe module CMake file is not wired as expected.
    echo   File: %MOD_SCRIPT_PIPE_DIR%\CMakeLists.txt
    exit /b 1
)

exit /b 0

:EnsureNoActiveBuildProcess
set "ACTIVE_BUILD_PROCESSES="
for /f "usebackq delims=" %%P in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "$build='%BUILD_DIR%'; $targets=@('cmake.exe','conan.exe','python.exe'); $procs=Get-CimInstance Win32_Process; foreach($p in $procs){ if(($targets -contains $p.Name) -and ($p.CommandLine -like ('*' + $build + '*'))){ '{0}:{1}' -f $p.Name,$p.ProcessId } }"`) do (
    if not "%%~P"=="" (
        if defined ACTIVE_BUILD_PROCESSES (
            set "ACTIVE_BUILD_PROCESSES=!ACTIVE_BUILD_PROCESSES!, %%~P"
        ) else (
            set "ACTIVE_BUILD_PROCESSES=%%~P"
        )
    )
)

if defined ACTIVE_BUILD_PROCESSES (
    echo ERROR: Another configure/build process is already using this BUILD_DIR.
    echo   BUILD_DIR: %BUILD_DIR%
    echo   Active: !ACTIVE_BUILD_PROCESSES!
    echo Wait for it to finish or stop these processes, then retry.
    exit /b 1
)

exit /b 0

:ResolveVcvarsBat
if exist "%VCVARS_BAT%" exit /b 0

where /Q "%VCVARS_BAT%"
if not errorlevel 1 exit /b 0

set "VSWHERE_EXE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if exist "%VSWHERE_EXE%" (
    for /f "usebackq delims=" %%I in (`"%VSWHERE_EXE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do (
        if exist "%%I\VC\Auxiliary\Build\vcvars64.bat" (
            set "VCVARS_BAT=%%I\VC\Auxiliary\Build\vcvars64.bat"
        )
    )
    if exist "%VCVARS_BAT%" exit /b 0
)

for %%P in (
    "%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Community\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Professional\VC\Auxiliary\Build\vcvars64.bat"
    "%ProgramFiles(x86)%\Microsoft Visual Studio\2019\Enterprise\VC\Auxiliary\Build\vcvars64.bat"
) do (
    if exist "%%~P" (
        set "VCVARS_BAT=%%~P"
        exit /b 0
    )
)

echo ERROR: VS compiler environment script not found.
echo   Expected command or path: %VCVARS_BAT%
echo   Checked PATH, vswhere, and common Visual Studio install locations.
echo You can override with:
echo   set VCVARS_BAT_OVERRIDE=path\to\vcvars64.bat
exit /b 1

:ResolveQtRoot
if exist "%QT_ROOT%" exit /b 0

for %%R in (
    "d:\QT"
    "%ProgramFiles%\Qt"
    "%ProgramFiles(x86)%\Qt"
    "c:\Qt"
    "c:\tools\Qt"
) do (
    if exist "%%~R" (
        set "QT_ROOT=%%~R"
        exit /b 0
    )
)

echo ERROR: Qt root directory not found.
echo   Expected: %QT_ROOT%
echo   Checked fallback roots: d:\QT, %%ProgramFiles%%\Qt, %%ProgramFiles^(x86^)%%\Qt, c:\Qt, c:\tools\Qt
echo You can override with:
echo   set QT_ROOT_OVERRIDE=d:\QT
exit /b 1

:ResolveQtDir
if defined QT_DIR (
    if exist "%QT_DIR%\bin\qmake.exe" exit /b 0
    echo ERROR: QT_DIR_OVERRIDE does not point to a valid Qt kit.
    echo   Expected: %%QT_DIR_OVERRIDE%%\bin\qmake.exe
    exit /b 1
)

if not exist "%QT_ROOT%" (
    echo ERROR: Qt root directory not found.
    echo   Expected: %QT_ROOT%
    exit /b 1
)

for %%V in (6.10.3 6.10.2 6.10.1 6.10.0 6.9.9 6.9.8 6.9.7 6.9.6 6.9.5 6.9.4 6.9.3 6.9.2 6.9.1 6.9.0 6.8.9 6.8.8 6.8.7 6.8.6 6.8.5 6.8.4 6.8.3 6.8.2 6.8.1 6.8.0) do (
    if not defined QT_DIR if exist "%QT_ROOT%\%%V\msvc2022_64\bin\qmake.exe" (
        call :ValidateQtKit "%QT_ROOT%\%%V\msvc2022_64"
        if not errorlevel 1 set "QT_DIR=%QT_ROOT%\%%V\msvc2022_64"
    )
)

if not defined QT_DIR (
    for /f "delims=" %%D in ('dir /b /ad /o-n "%QT_ROOT%\6.*" 2^>nul') do (
        if not defined QT_DIR if exist "%QT_ROOT%\%%D\msvc2022_64\bin\qmake.exe" (
            call :ValidateQtKit "%QT_ROOT%\%%D\msvc2022_64"
            if not errorlevel 1 set "QT_DIR=%QT_ROOT%\%%D\msvc2022_64"
        )
    )
)

if not defined QT_DIR if exist "%QT_ROOT%\msvc2022_64\bin\qmake.exe" (
    call :ValidateQtKit "%QT_ROOT%\msvc2022_64"
    if not errorlevel 1 set "QT_DIR=%QT_ROOT%\msvc2022_64"
)

if not defined QT_DIR (
    echo ERROR: Could not locate a usable Qt MSVC 2022 x64 kit under %QT_ROOT%.
    echo   Required modules: Core5Compat, NetworkAuth, ShaderTools, StateMachine, GuiPrivate
    echo   Looked for: %QT_ROOT%\*\msvc2022_64\bin\qmake.exe
    echo You can override with:
    echo   set QT_DIR_OVERRIDE=..\..\vendor\qt\6.10.3\msvc2022_64
    exit /b 1
)

exit /b 0

:ValidateQtKit
set "KIT_DIR=%~1"
if not exist "%KIT_DIR%\bin\qmake.exe" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6\Qt6Config.cmake" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6Core5Compat\Qt6Core5CompatConfig.cmake" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6NetworkAuth\Qt6NetworkAuthConfig.cmake" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6ShaderTools\Qt6ShaderToolsConfig.cmake" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6StateMachine\Qt6StateMachineConfig.cmake" exit /b 1
if not exist "%KIT_DIR%\lib\cmake\Qt6GuiPrivate\Qt6GuiPrivateConfig.cmake" exit /b 1
exit /b 0

:Usage
echo Usage:
echo   build_audacity.bat [configure-only^|clean]
echo.
echo Environment overrides:
echo   VCVARS_BAT_OVERRIDE=path\to\vcvars64.bat
echo   QT_ROOT_OVERRIDE=..\..\vendor\qt
echo   QT_DIR_OVERRIDE=..\..\vendor\qt\6.10.3\msvc2022_64
echo   CMAKE_EXE_OVERRIDE=path\to\cmake.exe
echo   BUILD_CONFIG_OVERRIDE=RelWithDebInfo^|Debug^|Release
echo   CMAKE_BUILD_TYPE_OVERRIDE=RelWithDebInfo^|Debug^|Release
echo   AU4_BUILD_MODE_OVERRIDE=dev^|testing^|release
echo   AU4_BUILD_CONFIGURATION_OVERRIDE=app^|app-portable^|utest
echo   APPLY_AUDACITY_PATCHES_OVERRIDE=1^|0
echo   AUDACITY_PATCH_FILE_OVERRIDE=path\to\audacity.patch
echo   AUDACITY_PATCH_REPO_OVERRIDE=path\to\audacity\muse
echo   MOD_SCRIPT_PIPE_DIR_OVERRIDE=%EXPECTED_MOD_SCRIPT_PIPE_DIR%
echo   BUILD_PARALLEL_OVERRIDE=1^|2^|4^|8
echo   ARTIFACT_ROOT_OVERRIDE=build\audacity-win64
echo   BUILD_ROOT_OVERRIDE=b\a4
echo   BUILD_DIR_OVERRIDE=path\to\build\work
echo   INSTALL_DIR_OVERRIDE=path\to\install
echo   LOG_DIR_OVERRIDE=path\to\logs
exit /b 0