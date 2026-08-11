@echo off
setlocal
cd /d "%~dp0"

REM Double-click this file to remove NeuralNexus MCP.
REM Removing a Windows Service needs Administrator rights, so this script
REM re-launches itself elevated if it was not started that way.

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator permission...
    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
        "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo ================================================
echo   NeuralNexus MCP - uninstall
echo ================================================
echo.

set "PURGE="
set /p "REPLY=Also remove your settings and saved API key? [y/N]: "
if /i "%REPLY%"=="y" set "PURGE=-Purge"

powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\uninstall.ps1" %PURGE%
set "UNINSTALL_EXIT=%errorlevel%"

echo.
pause
exit /b %UNINSTALL_EXIT%
