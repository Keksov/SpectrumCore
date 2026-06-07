@echo off
setlocal
call "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
echo === Audacity4 install exe dependents ===
dumpbin /dependents "c:\projects\KKMindWave\SpectrumCore\lib\build\audacity-win64\install\bin\Audacity4.exe" || exit /b 1
echo.
echo === Audacity4 build exe dependents ===
dumpbin /dependents "c:\projects\KKMindWave\SpectrumCore\lib\b\a4\work\RelWithDebInfo\Audacity4.exe" || exit /b 1
exit /b 0
