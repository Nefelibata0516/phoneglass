@echo off
rem Restore: VSCode opaque again, hide the black underlay, stop the daemon.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0phoneglass.ps1" -Restore
pause
