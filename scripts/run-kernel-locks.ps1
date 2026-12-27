# Замок F-0056 (QA-I61): kernel-тесты SpectrumCore обязаны быть зелёными в ОБОИХ режимах линковки.
# Сборка идёт из исходников самим батом — замок меряет живой код, а не вчерашний бинарь.
# clean — запасная защита к -B из fpc-x64.cfg: build\win64\dcu разделяется соседними батами, без -B FPC не
# пересобирает юнит при смене -d define, и протухший PPU с чужим режимом даёт ложный красный дефолтного прогона
# (TestBindingSurfaceMatchesCurrentMode, наблюдалось при разборе F-0056).
$ErrorActionPreference = 'Continue'
$bat = Join-Path $PSScriptRoot 'run_kernel_tests_x64.bat'

& cmd /c "`"$bat`" clean"
if ($LASTEXITCODE -ne 0) { Write-Host 'KERNEL LOCKS: clean failed'; exit 1 }

$env:SPECTRUMCORE_ENABLE_NATIVE_LINK = $null
& cmd /c "`"$bat`""
if ($LASTEXITCODE -ne 0) { Write-Host 'KERNEL LOCKS: default mode RED'; exit 1 }

$env:SPECTRUMCORE_ENABLE_NATIVE_LINK = '1'
& cmd /c "`"$bat`""
$nativeExit = $LASTEXITCODE
$env:SPECTRUMCORE_ENABLE_NATIVE_LINK = $null
if ($nativeExit -ne 0) { Write-Host 'KERNEL LOCKS: native-link mode RED'; exit 1 }

Write-Host 'KERNEL LOCKS: OK (default + native-link)'
exit 0
