# NeuralNexus MCP manager.
# Port of neuralnexus-mcp.sh from the Ubuntu and macOS builds; same command
# surface and same interactive menu.

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArguments = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'scripts\lib.ps1')
Initialize-McpMode -Mode 'prod'

function Show-Usage {
    Write-Host @'
NeuralNexus MCP manager

Usage:
  .\neuralnexus-mcp.cmd                       Interactive menu
  .\neuralnexus-mcp.cmd install               Install deps and start the service
  .\neuralnexus-mcp.cmd start                 Start the service
  .\neuralnexus-mcp.cmd stop                  Stop the service
  .\neuralnexus-mcp.cmd restart               Restart the service
  .\neuralnexus-mcp.cmd status                Show service and config status
  .\neuralnexus-mcp.cmd folders               List shared folders
  .\neuralnexus-mcp.cmd add-folder DIR...     Share more folders with NeuralNexus
  .\neuralnexus-mcp.cmd remove-folder DIR...  Stop sharing folders
  .\neuralnexus-mcp.cmd logs                  Follow service logs
  .\neuralnexus-mcp.cmd uninstall             Remove the service
  .\neuralnexus-mcp.cmd uninstall -Purge      Also remove .venv, config, and logs

Scripts (also runnable directly):
  .\scripts\install.ps1
  .\scripts\stop.ps1
  .\scripts\uninstall.ps1

Local development (separate service, uses .env.dev):
  .\scripts\dev.ps1 start
  .\scripts\dev.ps1 stop
'@
}

function Get-VenvPython {
    <#
        .SYNOPSIS
        Loads the env file and returns the interpreter, failing with an
        actionable message when the environment has not been created yet.
    #>
    Import-EnvFile
    $python = Get-PythonExecutable
    if (-not (Test-Path $python)) {
        Write-Error 'Python environment not found. Run ".\neuralnexus-mcp.cmd install" first.'
        exit 1
    }
    return $python
}

function Invoke-Install {
    & (Join-Path $script:ScriptsDir 'install.ps1') @ExtraArguments
}

function Invoke-Uninstall {
    & (Join-Path $script:ScriptsDir 'uninstall.ps1') @ExtraArguments
}

function Show-Folders {
    $python = Get-VenvPython
    Push-Location $script:RootDir
    try {
        & $python -c @'
from src.daemon.config import DaemonConfig

watched_roots = DaemonConfig.load().watched_roots
if not watched_roots:
    print("No folders are shared yet. Add one with:")
    print("  .\\neuralnexus-mcp.cmd add-folder C:\\path\\to\\folder")
else:
    print("Shared folders:")
    for root in watched_roots:
        print(f"  {root}")
'@
    }
    finally {
        Pop-Location
    }
}

function Add-Folder {
    param([string[]]$Folders)

    if (-not $Folders -or $Folders.Count -eq 0) {
        Write-Error 'Usage: .\neuralnexus-mcp.cmd add-folder "C:\path\to\folder" [...]'
        exit 1
    }

    $resolved = @()
    foreach ($folder in $Folders) {
        $expanded = [Environment]::ExpandEnvironmentVariables($folder)
        if (-not (Test-Path -LiteralPath $expanded -PathType Container)) {
            Write-Error "Not a directory: $folder"
            exit 1
        }
        $resolved += (Resolve-Path -LiteralPath $expanded).Path
    }

    $python = Get-VenvPython
    Push-Location $script:RootDir
    try {
        & $python -m src.daemon configure --add-watch @resolved
    }
    finally {
        Pop-Location
    }
    Restart-McpServiceIfRunning
}

function Remove-Folder {
    param([string[]]$Folders)

    if (-not $Folders -or $Folders.Count -eq 0) {
        Write-Error 'Usage: .\neuralnexus-mcp.cmd remove-folder "C:\path\to\folder" [...]'
        exit 1
    }

    $python = Get-VenvPython
    Push-Location $script:RootDir
    try {
        & $python -m src.daemon configure --remove-watch @Folders
    }
    finally {
        Pop-Location
    }
    Restart-McpServiceIfRunning
}

function Show-FoldersMenu {
    Show-Folders
    Write-Host ''
    Write-Host '  a) Add a folder'
    Write-Host '  r) Remove a folder'
    Write-Host '  b) Back'
    Write-Host ''
    $choice = Read-Host 'Choose an option [a/r/b]'
    switch ($choice.ToLowerInvariant()) {
        'a' {
            $path = Read-Host 'Folder to share'
            if ($path) { Add-Folder -Folders @($path) }
        }
        'r' {
            $path = Read-Host 'Folder to stop sharing'
            if ($path) { Remove-Folder -Folders @($path) }
        }
        default { }
    }
}

function Show-InteractiveMenu {
    while ($true) {
        Write-Host ''
        Write-Host 'NeuralNexus MCP'
        Write-Host '  1) Install'
        Write-Host '  2) Start'
        Write-Host '  3) Stop'
        Write-Host '  4) Restart'
        Write-Host '  5) Status'
        Write-Host '  6) Shared folders (list / add / remove)'
        Write-Host '  7) Logs'
        Write-Host '  8) Uninstall'
        Write-Host '  9) Exit'
        Write-Host ''
        $choice = Read-Host 'Choose an option [1-9]'
        switch ($choice) {
            '1' { Invoke-Install }
            '2' { Start-McpService }
            '3' { Stop-McpService }
            '4' { Restart-McpService }
            '5' { Show-ServiceStatus }
            '6' { Show-FoldersMenu }
            '7' { Watch-Logs }
            '8' { Invoke-Uninstall }
            '9' { exit 0 }
            default { Write-Host 'Invalid choice.' }
        }
    }
}

if (-not $Command) {
    if ([Environment]::UserInteractive) {
        Show-InteractiveMenu
    }
    else {
        Show-Usage
        exit 1
    }
    exit 0
}

switch ($Command.ToLowerInvariant()) {
    'install' { Invoke-Install }
    'start' { Start-McpService }
    'stop' { & (Join-Path $script:ScriptsDir 'stop.ps1') }
    'restart' { Restart-McpService }
    'status' { Show-ServiceStatus }
    'folders' { Show-Folders }
    'add-folder' { Add-Folder -Folders $ExtraArguments }
    'remove-folder' { Remove-Folder -Folders $ExtraArguments }
    'logs' { Watch-Logs }
    'uninstall' { Invoke-Uninstall }
    { $_ -in @('-h', '--help', 'help') } { Show-Usage }
    default {
        Write-Host "Unknown command: $Command"
        Show-Usage
        exit 1
    }
}
