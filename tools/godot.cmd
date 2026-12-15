@echo off
rem Finds the Godot 4.8 binary and forwards all arguments to it.
rem Order: %GODOT_BIN%, the known portable install, then "godot" on PATH.
setlocal
if defined GODOT_BIN (
  "%GODOT_BIN%" %*
  exit /b %ERRORLEVEL%
)
set "KNOWN=%LOCALAPPDATA%\Temp\opencode\godot\Godot_v4.8-stable_win64_console.exe"
if exist "%KNOWN%" (
  "%KNOWN%" %*
  exit /b %ERRORLEVEL%
)
where godot >nul 2>nul
if %ERRORLEVEL% EQU 0 (
  godot %*
  exit /b %ERRORLEVEL%
)
echo Godot 4.8 not found. Set GODOT_BIN to the Godot executable. 1>&2
exit /b 127
