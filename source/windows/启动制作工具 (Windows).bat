@echo off
setlocal
cd /d "%~dp0"

if not exist "%~dp0make-usb.ps1" (
  echo make-usb.ps1 not found. Please keep the whole folder intact.
  pause
  exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0make-usb.ps1"
if errorlevel 1 pause
