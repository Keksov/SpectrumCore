@echo off
setlocal
call "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
echo === wxbase313ud_vc_x64_custom.dll dependents ===
dumpbin /dependents "c:\projects\KKMindWave\SpectrumCore\lib\build\audacity-win64\install\bin\wxbase313ud_vc_x64_custom.dll" || exit /b 1
echo.
echo === libexpatd.dll dependents ===
dumpbin /dependents "c:\projects\KKMindWave\SpectrumCore\lib\build\audacity-win64\install\bin\libexpatd.dll" || exit /b 1
exit /b 0
