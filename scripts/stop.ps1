# Stop the production service (or a foreground daemon when no service exists).
# Port of scripts/stop.sh.

[CmdletBinding()]
param(
    [ValidateSet('prod', 'dev')]
    [string]$Mode = 'prod'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-McpMode -Mode $Mode

Import-EnvFile
Stop-McpService
