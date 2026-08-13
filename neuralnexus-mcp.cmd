@echo off
setlocal
cd /d "%~dp0"

REM Day-to-day manager. Run with no arguments for an interactive menu:
REM     neuralnexus-mcp.cmd
REM or with a command:
REM     neuralnexus-mcp.cmd status
REM     neuralnexus-mcp.cmd add-folder "C:\Users\you\Documents\health"
REM
REM For the window version, double-click "NeuralNexus MCP Manager.cmd" or run:
REM     neuralnexus-mcp.cmd gui
REM
REM Deliberately does not self-elevate: status, folders, and logs work as a
REM normal user, and the commands that control the service ask for
REM Administrator one at a time.

set "MANAGER_PS1=%~dp0neuralnexus-mcp.ps1"
if not exist "%MANAGER_PS1%" (
    echo.
    echo Could not find:
    echo   %MANAGER_PS1%
    echo.
    echo Extract the entire zip to a folder first, then run
    echo "neuralnexus-mcp.cmd" from inside that folder.
    echo You should see a "scripts" folder next to this file.
    echo.
    pause
    exit /b 1
)

REM The absolute path matters: an elevated or shortcut-launched console can
REM start in C:\Windows\system32, where a relative ".\neuralnexus-mcp.ps1"
REM resolves to nothing and PowerShell exits before printing anything useful.
powershell -NoProfile -ExecutionPolicy Bypass -File "%MANAGER_PS1%" %*
set "MANAGER_EXIT=%errorlevel%"

REM Without this pause a double-clicked window closes the instant anything goes
REM wrong, which looks exactly like nothing having happened at all.
if %MANAGER_EXIT% neq 0 (
    echo.
    echo The command above did not finish. See the messages for why.
    echo.
    pause
)
exit /b %MANAGER_EXIT%
