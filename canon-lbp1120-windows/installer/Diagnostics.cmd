@echo off
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Collect-CanonLbp1120-Diagnostics.ps1"
if errorlevel 1 (
  echo.
  echo Diagnostics failed.
  pause
  exit /b 1
)
echo.
echo Diagnostic ZIP was created on the Desktop.
pause
