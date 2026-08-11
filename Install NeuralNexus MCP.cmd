@echo off
setlocal
cd /d "%~dp0"

REM Double-click this file to install NeuralNexus MCP.
REM It walks you through a one-time setup (API key + folder to share) and
REM installs a background service that starts with Windows.
REM
REM Registering a Windows Service needs Administrator rights, so this script
REM re-launches itself elevated if it was not started that way. Windows shows
REM a "Do you want to allow this app to make changes?" prompt - choose Yes.

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator permission...
    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
        "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo ================================================
echo   NeuralNexus MCP - one-click install
echo ================================================
echo.
echo This will set up NeuralNexus MCP on this computer.
echo You'll need your NeuralNexus API key (starts with sk-).
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\install.ps1" %*
set "INSTALL_EXIT=%errorlevel%"

echo.
if %INSTALL_EXIT% neq 0 (
    echo Install did not finish. See the messages above.
) else (
    echo All done! You can close this window.
)
echo.
pause
exit /b %INSTALL_EXIT%
