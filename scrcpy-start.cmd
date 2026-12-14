@echo off
setlocal enabledelayedexpansion
rem =====================================================================
rem  Start scrcpy (borderless). Window position/size is handled by the
rem  phoneglass daemon; this only makes the window borderless and light.
rem  Extra arguments are appended, e.g.:
rem      scrcpy-start.cmd --max-size=720
rem =====================================================================

set "SCR="
for /f "delims=" %%i in ('where scrcpy.exe 2^>nul') do set "SCR=%%i"
if not defined SCR (
  for /d %%d in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\Genymobile.scrcpy*") do (
    for /d %%e in ("%%~d\scrcpy-win64*") do (
      if exist "%%~e\scrcpy.exe" set "SCR=%%~e\scrcpy.exe"
    )
  )
)
if not defined SCR (
  echo [x] scrcpy.exe not found.
  echo     Install it with:  winget install --exact Genymobile.scrcpy
  echo     Or add the scrcpy folder to PATH.
  pause
  exit /b 1
)

echo [i] scrcpy = !SCR!
echo [i] Phone must be connected with USB debugging authorized.

rem ---- single instance guard -------------------------------------------
rem A second scrcpy on the same device fights the first one for the video
rem port and gets killed, which looks exactly like "the effect broke".
tasklist /fi "imagename eq scrcpy.exe" 2>nul | find /i "scrcpy.exe" >nul
if not errorlevel 1 (
  echo [i] scrcpy is already running - using that window instead.
  echo     If it is hidden behind other windows, press Alt+Tab.
  ping -n 4 127.0.0.1 >nul
  exit /b 0
)

rem ---- optional switches (set them BEFORE running this file) ----
rem   set PHONE_SCREEN_OFF=0   keep the phone screen ON (fixes most flicker)
rem   set PHONE_AUDIO=0        keep the sound on the phone itself
rem                            (default 1 = forward phone audio to the PC,
rem                             which is what you want with wired headphones)
if not defined PHONE_SCREEN_OFF set "PHONE_SCREEN_OFF=1"
if not defined PHONE_AUDIO set "PHONE_AUDIO=1"

set "OPT="
if "!PHONE_SCREEN_OFF!"=="1" set "OPT=!OPT! --turn-screen-off"
rem scrcpy 2.0+ forwards audio by default; there is NO "--audio" flag
rem (it is an ambiguous prefix of --audio-codec / --audio-source / ...),
rem so only the opt-out needs to be passed.
if not "!PHONE_AUDIO!"=="1" set "OPT=!OPT! --no-audio"

echo [i] screen-off=!PHONE_SCREEN_OFF!  audio=!PHONE_AUDIO!

"!SCR!" --window-borderless --window-width=480 --window-height=1000 --max-size=1024 --max-fps=30 --stay-awake!OPT! %*

rem --turn-screen-off  keep the phone screen off while mirroring (saves battery,
rem                    but some phones (vivo/OPPO) re-light the panel and the
rem                    mirror then flashes; set PHONE_SCREEN_OFF=0 to test)
rem --stay-awake       keep the device from sleeping while mirroring
rem --no-audio         keep the sound on the phone (set PHONE_AUDIO=0);
rem                    audio is forwarded to the PC by default otherwise
if errorlevel 1 pause
endlocal
