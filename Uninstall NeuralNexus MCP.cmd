@echo off
setlocal
cd /d "%~dp0"

REM Double-click this file to remove NeuralNexus MCP.
REM Removing a Windows Service needs Administrator rights, so this script
REM re-launches itself elevated if it was not started that way.
REM
REM Extract the whole zip first; do not run this from inside the zip window.

set "UNINSTALL_PS1=%~dp0scripts\uninstall.ps1"
if not exist "%UNINSTALL_PS1%" (
    echo.
    echo Could not find:
    echo   %UNINSTALL_PS1%
    echo.
    echo Extract the entire zip to a folder first, then double-click
    echo "Uninstall NeuralNexus MCP.cmd" inside that folder.
    echo.
    pause
    exit /b 1
)

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator permission...
    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
        "Start-Process -FilePath '%~f0' -WorkingDirectory '%~dp0' -Verb RunAs"
    exit /b
)

echo ================================================
echo   NeuralNexus MCP - uninstall
echo ================================================
echo.

set "PURGE="
set /p "REPLY=Also remove your settings and saved API key? [y/N]: "
if /i "%REPLY%"=="y" set "PURGE=-Purge"

powershell -NoProfile -ExecutionPolicy Bypass -File "%UNINSTALL_PS1%" %PURGE%
set "UNINSTALL_EXIT=%errorlevel%"

echo.
pause
exit /b %UNINSTALL_EXIT%
