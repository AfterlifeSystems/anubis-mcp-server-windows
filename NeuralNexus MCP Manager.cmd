@echo off
setlocal
cd /d "%~dp0"

REM Double-click this file to open NeuralNexus MCP Manager - the window for
REM checking the service, sharing folders, and reading the log.
REM
REM Deliberately does not self-elevate: the manager runs as you, and asks for
REM Administrator only for the individual actions that control the service.
REM
REM IMPORTANT: Extract the whole zip first. Do not run this file from inside
REM the zip window - Windows then copies only this .cmd to a temp folder and
REM manager.ps1 will be missing.

set "MANAGER_PS1=%~dp0manager.ps1"
if not exist "%MANAGER_PS1%" (
    echo.
    echo Could not find:
    echo   %MANAGER_PS1%
    echo.
    echo Extract the entire zip to a folder first, then double-click
    echo "NeuralNexus MCP Manager.cmd" inside that folder.
    echo You should see a "scripts" folder next to this file.
    echo.
    pause
    exit /b 1
)

REM Started detached with a hidden window so no empty console sits behind the
REM manager for as long as it is open.
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%MANAGER_PS1%"
exit /b 0
