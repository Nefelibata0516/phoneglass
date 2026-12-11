@echo off
rem Start the phone-glass daemon (keep this window; closing it stops the effect).
rem All arguments are passed through to phoneglass.ps1, for example:
rem   phoneglass.cmd -Alpha 180
rem   phoneglass.cmd -Layout Full -Alpha 210
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phoneglass.ps1" %*
if errorlevel 1 pause
