@echo off
rem Start the phone-glass daemon.
rem KEEP THIS WINDOW OPEN - closing it stops the effect.
rem All arguments are passed through to phoneglass.ps1, for example:
rem   phoneglass.cmd -Alpha 180
rem   phoneglass.cmd -Layout Full -Alpha 210
echo ===========================================================
echo  phoneglass daemon
echo.
echo  KEEP THIS WINDOW OPEN. Closing it stops the effect.
echo  Quit with Ctrl+Alt+Q, or run stop-phoneglass.cmd.
echo ===========================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phoneglass.ps1" %*
if errorlevel 1 pause
