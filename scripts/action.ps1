# Perform exactly one NeuralNexus MCP operation and exit.
#
# This is the child process behind Start-McpAction in lib.ps1. Both managers -
# the graphical one (manager.ps1) and the console one (neuralnexus-mcp.ps1) -
# run unelevated and hand the operations that need Administrator to a copy of
# this script started with the RunAs verb, so the user answers one UAC prompt
# per operation instead of running the whole manager elevated.
#
# Not intended to be run by hand; use neuralnexus-mcp.cmd or the manager.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('setup', 'install', 'uninstall', 'start', 'stop', 'restart')]
    [string]$Action,

    [ValidateSet('prod', 'dev')]
    [string]$Mode = 'prod',

    # The launching user's config directory. Passed in rather than re-derived
    # because an elevated process resolves %APPDATA% against the account that
    # approved the prompt, which is not necessarily the account being set up.
    [string]$ConfigDir,

    [switch]$Purge,

    # Set by callers that start this with a hidden window, where there is no
    # console for the user to read an error in and nobody to press a key.
    [switch]$NoPause
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib.ps1')

if ($ConfigDir) { $env:NEURALNEXUS_MCP_CONFIG_DIR = $ConfigDir }
Initialize-McpMode -Mode $Mode

try {
    Import-EnvFile

    switch ($Action) {
        'setup' {
            # Runs unelevated: config and credentials belong in this user's
            # profile. The API key arrives through the inherited environment.
            Install-Dependencies
            $python = Resolve-PythonExecutable
            Push-Location $script:RootDir
            try {
                & $python -m src.daemon setup --non-interactive
                if ($LASTEXITCODE -ne 0) { throw 'Setup did not complete.' }
            }
            finally {
                Pop-Location
            }
            Write-Host ''
            Write-Host 'Settings saved.'
        }
        'install' {
            Assert-Administrator
            Install-Dependencies
            Install-AndStartService
            Write-Host ''
            Write-Host 'NeuralNexus MCP is installed and running.'
        }
        'uninstall' {
            & (Join-Path $script:ScriptsDir 'uninstall.ps1') -Purge:$Purge -Mode $script:McpMode
        }
        'start' { Start-McpService }
        'stop' { & (Join-Path $script:ScriptsDir 'stop.ps1') -Mode $script:McpMode }
        'restart' { Restart-McpService }
    }
}
catch {
    Write-Host ''
    Write-Host "Could not $Action NeuralNexus MCP:" -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    # A visible window is the user's only copy of this message, so it waits for
    # acknowledgement before closing. A hidden one has nobody to read it and
    # nobody to press a key, so it must not block - the caller surfaces the
    # failure from the exit code instead.
    if (-not $NoPause) {
        Read-Host 'Press Enter to close' | Out-Null
    }
    exit 1
}

exit 0
