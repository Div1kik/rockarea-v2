@echo off
rem RockArea: Samsung S10 screen mirroring over USB cable (scrcpy).
rem Requires: cable connected, "USB debugging" enabled on the phone and adb authorized.
setlocal
set "ADB=D:\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=D:\sdk\platform-tools\adb.exe"
set "SCRCPY=%~dp0scrcpy\scrcpy-win64-v5.1\scrcpy.exe"

if not exist "%SCRCPY%" (
  echo scrcpy not found: %SCRCPY%
  echo Run setup_phone_server.ps1 with -InstallTools first.
  pause
  exit /b 1
)
if not exist "%ADB%" (
  echo adb.exe not found. Edit ADB path in this file.
  pause
  exit /b 1
)

set "ADB=%ADB%"
rem -S : keep the broken phone display off (less heat), mirroring still works
rem -w : stay awake while mirroring
rem --no-audio : do not forward audio
"%SCRCPY%" -S -w --no-audio --window-title=S10 --max-size=1000 %*
if errorlevel 1 (
  echo.
  echo scrcpy could not start. Check the USB cable and USB debugging authorization.
  pause
)
endlocal
