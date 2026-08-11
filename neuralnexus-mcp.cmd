@echo off
setlocal
cd /d "%~dp0"

REM Day-to-day manager. Run with no arguments for an interactive menu:
REM     neuralnexus-mcp.cmd
REM or with a command:
REM     neuralnexus-mcp.cmd status
REM     neuralnexus-mcp.cmd add-folder "C:\Users\you\Documents\health"
REM
REM Deliberately does not self-elevate: status, folders, and logs work as a
REM normal user. Commands that control the service will tell you when they
REM need an Administrator window.

powershell -NoProfile -ExecutionPolicy Bypass -File ".\neuralnexus-mcp.ps1" %*
exit /b %errorlevel%
