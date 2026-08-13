# Install dependencies, run first-time setup, and start the Windows Service.
# Port of scripts/install.sh from the Ubuntu and macOS builds.

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-McpMode -Mode 'prod'

Assert-Administrator

Import-EnvFile
Install-Dependencies
Install-AndStartService -ExtraArguments $ExtraArguments

Write-Host ''
Write-Host 'NeuralNexus MCP is installed and running.'
Write-Host ''
Write-Host 'To check on it, share another folder, or read the log, double-click'
Write-Host '"NeuralNexus MCP Manager.cmd" next to this installer.'
Write-Host ''
Write-Host 'Or from a terminal:'
Write-Host '  Check status:   .\neuralnexus-mcp.cmd status'
Write-Host '  Follow logs:    .\neuralnexus-mcp.cmd logs'
Write-Host '  Share a folder: .\neuralnexus-mcp.cmd add-folder "C:\path\to\folder"'
Write-Host ''
Write-Host 'The service starts automatically when this computer boots.'
Write-Host ''
Write-Host 'If you share a folder synced by OneDrive, right-click it and choose'
Write-Host '"Always keep on this device" so your avatar can read the files.'
