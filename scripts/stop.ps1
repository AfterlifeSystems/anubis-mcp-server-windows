# Stop the production service (or a foreground daemon when no service exists).
# Port of scripts/stop.sh.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-McpMode -Mode 'prod'

Import-EnvFile
Stop-McpService
