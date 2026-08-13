# NeuralNexus MCP manager (console).
# Port of neuralnexus-mcp.sh from the Ubuntu and macOS builds; same command
# surface and same interactive menu.
#
# For the window version, see manager.ps1 - or run this with "gui".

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
  .\neuralnexus-mcp.cmd gui                   Open the manager window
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

The commands that control the service ask for Administrator on their own, so
this does not need to be run from an elevated window.

Scripts (also runnable directly):
  .\scripts\install.ps1
  .\scripts\stop.ps1
  .\scripts\uninstall.ps1

Local development (separate service, uses .env.dev):
  .\scripts\dev.ps1 start
  .\scripts\dev.ps1 stop
'@
}

function Invoke-ServiceOperation {
    <#
        .SYNOPSIS
        Run one service operation, elevating if this window is not already
        elevated.

        Either way the work happens in scripts\action.ps1, so the elevated and
        unelevated paths cannot drift apart.
    #>
    param(
        [Parameter(Mandatory)]
        [ValidateSet('install', 'uninstall', 'start', 'stop', 'restart')]
        [string]$Action,

        [switch]$Purge
    )

    if (Test-Administrator) {
        & (Join-Path $script:ScriptsDir 'action.ps1') `
            -Action $Action -Mode $script:McpMode -ConfigDir $script:ConfigDir `
            -Purge:$Purge -NoPause
        if ($LASTEXITCODE -ne 0) { throw "$Action did not finish (exit code $LASTEXITCODE)." }
        return
    }

    Write-Host 'This needs Administrator rights. Approve the Windows prompt...'
    $process = Start-McpAction -Action $Action -Elevated -Purge:$Purge
    if ($process.ExitCode -ne 0) {
        throw "$Action did not finish (exit code $($process.ExitCode)). See $($script:LogFile)."
    }
    Write-Host "Done: $Action."
}

function Show-Folders {
    $folders = Get-SharedFolders
    if ($folders.Count -eq 0) {
        Write-Host 'No folders are shared yet. Add one with:'
        Write-Host '  .\neuralnexus-mcp.cmd add-folder C:\path\to\folder'
        return
    }
    Write-Host 'Shared folders:'
    foreach ($folder in $folders) { Write-Host "  $folder" }
}

function Restart-AfterFolderChange {
    <#
        .SYNOPSIS
        The running service holds its folder list in memory, so a config change
        only takes effect on restart. Elevates for it rather than leaving the
        user with a note to go and do it themselves.
    #>
    if (-not (Test-ServiceInstalled)) { return }
    if (-not (Test-ServiceRunning)) { return }
    Write-Host 'Restarting the service so the change takes effect...'
    Invoke-ServiceOperation -Action 'restart'
}

function Add-Folder {
    param([string[]]$Folders)

    if (-not $Folders -or $Folders.Count -eq 0) {
        throw 'Usage: .\neuralnexus-mcp.cmd add-folder "C:\path\to\folder" [...]'
    }
    Add-SharedFolder -Folders $Folders
    Restart-AfterFolderChange
}

function Remove-Folder {
    param([string[]]$Folders)

    if (-not $Folders -or $Folders.Count -eq 0) {
        throw 'Usage: .\neuralnexus-mcp.cmd remove-folder "C:\path\to\folder" [...]'
    }
    Remove-SharedFolder -Folders $Folders
    Restart-AfterFolderChange
}

function Show-Gui {
    $manager = Join-Path $script:RootDir 'manager.ps1'
    if (-not (Test-Path -LiteralPath $manager)) {
        throw "Missing $manager. Extract the whole archive to a folder and try again."
    }
    & $manager -Mode $script:McpMode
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
        Write-Host '  8) Open the manager window'
        Write-Host '  9) Uninstall'
        Write-Host '  0) Exit'
        Write-Host ''
        $choice = Read-Host 'Choose an option [0-9]'

        # Every branch is guarded because lib.ps1 runs with an ErrorAction
        # preference of Stop, which turns an ordinary Write-Error - "service is
        # not installed", "needs Administrator" - into a terminating error. Left
        # unhandled that kills the whole script, and a double-clicked window
        # disappears with the explanation still in it.
        try {
            switch ($choice) {
                '1' { Invoke-ServiceOperation -Action 'install' }
                '2' { Invoke-ServiceOperation -Action 'start' }
                '3' { Invoke-ServiceOperation -Action 'stop' }
                '4' { Invoke-ServiceOperation -Action 'restart' }
                '5' { Show-ServiceStatus }
                '6' { Show-FoldersMenu }
                '7' { Watch-Logs }
                '8' { Show-Gui }
                '9' { Invoke-ServiceOperation -Action 'uninstall' }
                '0' { return }
                default { Write-Host 'Invalid choice.' }
            }
        }
        catch {
            Write-Host ''
            Write-Host $_.Exception.Message -ForegroundColor Red
            Write-Host ''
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

try {
    switch ($Command.ToLowerInvariant()) {
        'gui' { Show-Gui }
        'install' { Invoke-ServiceOperation -Action 'install' }
        'start' { Invoke-ServiceOperation -Action 'start' }
        'stop' { Invoke-ServiceOperation -Action 'stop' }
        'restart' { Invoke-ServiceOperation -Action 'restart' }
        'uninstall' {
            Invoke-ServiceOperation -Action 'uninstall' -Purge:($ExtraArguments -contains '-Purge')
        }
        'status' { Show-ServiceStatus }
        'folders' { Show-Folders }
        'add-folder' { Add-Folder -Folders $ExtraArguments }
        'remove-folder' { Remove-Folder -Folders $ExtraArguments }
        'logs' { Watch-Logs }
        { $_ -in @('-h', '--help', 'help') } { Show-Usage }
        default {
            Write-Host "Unknown command: $Command"
            Show-Usage
            exit 1
        }
    }
}
catch {
    Write-Host ''
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
