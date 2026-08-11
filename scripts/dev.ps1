# NeuralNexus MCP - local development (uses .env.dev, separate from production).
# Port of scripts/dev.sh.

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = 'start',

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')
Initialize-McpMode -Mode 'dev'

function Show-Usage {
    Write-Host @'
NeuralNexus MCP - local development (uses .env.dev, separate from production)

Usage:
  .\scripts\dev.ps1 start     Install deps if needed, configure from .env.dev, start dev service
  .\scripts\dev.ps1 stop      Stop the dev service only
  .\scripts\dev.ps1 restart   Restart the dev service
  .\scripts\dev.ps1 status    Show dev service and config status
  .\scripts\dev.ps1 logs      Follow dev service logs

Production install/manage (unchanged):
  .\neuralnexus-mcp.cmd install
  .\neuralnexus-mcp.cmd stop

Setup:
  copy .env.dev.example .env.dev
  # edit NEURALNEXUS_API_BASE_URL, PORT, NEURALNEXUS_MCP_CONFIG_DIR, etc.

Note: the dev daemon can also be run in the foreground without a service:
  .venv\Scripts\python.exe -m src.daemon start
'@
}

function Assert-DevEnvFile {
    if (-not (Test-Path $script:EnvFile)) {
        Write-Error "Missing $($script:EnvFile). Copy .env.dev.example to .env.dev and adjust for local Anubis."
        exit 1
    }
}

function Invoke-DevStart {
    Assert-DevEnvFile
    Import-EnvFile
    Install-Dependencies
    Install-AndStartService -ExtraArguments $ExtraArguments

    $apiBaseUrl = if ($env:NEURALNEXUS_API_BASE_URL) { $env:NEURALNEXUS_API_BASE_URL } else { 'http://localhost:8123' }
    $port = if ($env:PORT) { $env:PORT } else { '9990' }

    Write-Host 'NeuralNexus MCP dev service is running.'
    Write-Host ''
    Write-Host "  API:     $apiBaseUrl"
    Write-Host "  MCP:     http://127.0.0.1:$port/mcp"
    Write-Host "  Config:  $($script:ConfigDir)"
    Write-Host "  Status:  .\scripts\dev.ps1 status"
    Write-Host "  Stop:    .\scripts\dev.ps1 stop"
    Write-Host "  Logs:    .\scripts\dev.ps1 logs"
}

function Invoke-DevStop {
    Assert-DevEnvFile
    Import-EnvFile
    if (Test-ServiceInstalled) {
        Write-Host "Stopping $($script:ServiceName)..."
        Stop-McpService
        Write-Host 'Dev service stopped.'
    }
    else {
        Stop-ForegroundDaemon
    }
}

switch ($Command.ToLowerInvariant()) {
    'start' { Invoke-DevStart }
    'stop' { Invoke-DevStop }
    'restart' { Invoke-DevStop; Invoke-DevStart }
    'status' { Assert-DevEnvFile; Show-ServiceStatus }
    'logs' { Assert-DevEnvFile; Watch-Logs }
    { $_ -in @('-h', '--help', 'help') } { Show-Usage }
    default {
        Write-Host "Unknown command: $Command"
        Show-Usage
        exit 1
    }
}
