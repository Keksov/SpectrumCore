@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Builds the spectrum worker and puts it into every host of the workspace.
rem The work is in build-spectrum.ts, the same as on Linux and macOS (plan linux-macos, LMX8.3). FFTW and the avtx bridge
rem must be built already: build_fftw_static_win64.bat, build_avtx_bridge_win64.bat.
rem SPECTRUMCORE_SKIP_BUNDLE=1 only builds (the contract suite puts the worker into the hosts itself, CBW-D2).
call "%~dp0run-ts.bat" "%~dp0build-spectrum.ts" %*
exit /b %ERRORLEVEL%
