# Remove the Windows Service. With -Purge, also remove the virtual
# environment, the config directory, and the logs.
# Port of scripts/uninstall.sh.

[CmdletBinding()]
param(
    [switch]$Purge,

    [ValidateSet('prod', 'dev')]
    [string]$Mode = 'prod'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-McpMode -Mode $Mode

Assert-Administrator
Import-EnvFile

if (Test-ServiceInstalled) {
    Stop-Service -Name $script:ServiceName -Force -ErrorAction SilentlyContinue
    Remove-WindowsService
}
else {
    Write-Host "Service not installed ($($script:ServiceName))."
    Stop-ForegroundDaemon
}

if ($Purge) {
    $venvPath = Join-Path $script:RootDir '.venv'
    if (Test-Path $venvPath) {
        Write-Host "Removing $venvPath..."
        Remove-Item -LiteralPath $venvPath -Recurse -Force
    }
    if (Test-Path $script:ConfigDir) {
        Write-Host "Removing $($script:ConfigDir)..."
        Remove-Item -LiteralPath $script:ConfigDir -Recurse -Force
    }
    if (Test-Path $script:LogDir) {
        Write-Host "Removing $($script:LogDir)..."
        Remove-Item -LiteralPath $script:LogDir -Recurse -Force
    }
    Write-Host 'Removed settings, API key, and logs.'
}
else {
    Write-Host ''
    Write-Host "Your settings and API key are still in $($script:ConfigDir)."
    Write-Host 'Re-run with -Purge to remove them too.'
}

Write-Host 'NeuralNexus MCP has been uninstalled.'
