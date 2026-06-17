@echo off
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "Start-Process '%PS%' -Verb RunAs -Wait -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%~dp0Repair-CanonLbp1120.ps1""'"
if errorlevel 1 (
  echo.
  echo Repair failed.
  pause
  exit /b 1
)
echo.
echo Canon LBP-1120 Bridge repaired successfully.
pause
