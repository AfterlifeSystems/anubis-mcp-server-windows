# Shared helpers for NeuralNexus MCP install/manage scripts (Windows / SCM).
#
# This is the Windows counterpart of scripts/lib.sh in the Ubuntu (systemd) and
# macOS (launchd) builds. It exposes the same function contract those scripts
# do, so the callers keep the same shape across all three platforms.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:McpMode = 'prod'
$script:ServiceName = ''
$script:EnvFile = ''
$script:DefaultConfigDir = ''
$script:ConfigDir = ''
$script:LogDir = ''
$script:LogFile = ''

$script:ScriptsDir = Split-Path -Parent $PSCommandPath
$script:RootDir = Split-Path -Parent $script:ScriptsDir

function Initialize-McpMode {
    <#
        .SYNOPSIS
        Select production or development identity (service name, env file,
        config dir, log dir). Must be called before any other function here.
    #>
    param([ValidateSet('prod', 'dev')][string]$Mode = 'prod')

    $script:McpMode = $Mode
    if ($Mode -eq 'dev') {
        $script:ServiceName = 'NeuralNexusMCPDev'
        $script:EnvFile = Join-Path $script:RootDir '.env.dev'
        $script:DefaultConfigDir = Join-Path $env:APPDATA 'neuralnexus-mcp-dev'
        $logLeaf = 'neuralnexus-mcp-dev'
    }
    else {
        $script:ServiceName = 'NeuralNexusMCP'
        $script:EnvFile = Join-Path $script:RootDir '.env'
        $script:DefaultConfigDir = Join-Path $env:APPDATA 'neuralnexus-mcp'
        $logLeaf = 'neuralnexus-mcp'
    }

    $script:ConfigDir = if ($env:NEURALNEXUS_MCP_CONFIG_DIR) {
        [Environment]::ExpandEnvironmentVariables($env:NEURALNEXUS_MCP_CONFIG_DIR)
    }
    else {
        $script:DefaultConfigDir
    }

    # The service runs as LocalSystem and cannot write to the user's %APPDATA%,
    # so logs live under %PROGRAMDATA% where both can reach them.
    $programData = if ($env:PROGRAMDATA) { $env:PROGRAMDATA } else { 'C:\ProgramData' }
    $script:LogDir = Join-Path (Join-Path $programData 'NeuralNexus') (Join-Path $logLeaf 'logs')
    $script:LogFile = Join-Path $script:LogDir 'daemon.log'
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Administrator {
    <#
        .SYNOPSIS
        Registering or controlling a Windows Service needs elevation. Fail with
        an instruction rather than an opaque access-denied from the SCM.
    #>
    if (-not (Test-Administrator)) {
        Write-Error @'
This step needs Administrator rights to manage the Windows Service.

Right-click "Install NeuralNexus MCP.cmd" and choose "Run as administrator",
or re-run this script from an elevated PowerShell window.
'@
        exit 1
    }
}

function Get-PythonExecutable {
    <#
        .SYNOPSIS
        Locate the interpreter to run: the bundled runtime if this is a
        packaged install, otherwise the repo virtual environment.
    #>
    $bundled = Join-Path $script:RootDir 'python\python.exe'
    if (Test-Path $bundled) { return $bundled }
    return Join-Path $script:RootDir '.venv\Scripts\python.exe'
}

function Test-PythonOk {
    <#
        .SYNOPSIS
        True when the given command is a real Python 3.11+.

        Bare "python"/"python3" on Windows is often the Microsoft Store alias
        stub, which exits without running anything, so the version is probed
        rather than trusted.
    #>
    param([Parameter(Mandatory)][string]$Command)

    try {
        $output = & $Command -c 'import sys; print(1 if sys.version_info >= (3,11) else 0)' 2>$null
        return ($LASTEXITCODE -eq 0 -and $output -eq '1')
    }
    catch {
        return $false
    }
}

function Find-SystemPython {
    <#
        .SYNOPSIS
        Return a usable system Python 3.11+, or $null. Tries the py launcher
        first because it is the reliable way to reach a real install.
    #>
    foreach ($candidate in @('py -3.12', 'py -3.11', 'py -3', 'python', 'python3')) {
        $parts = $candidate.Split(' ')
        $executable = $parts[0]
        if (-not (Get-Command $executable -ErrorAction SilentlyContinue)) { continue }

        try {
            $arguments = @($parts[1..($parts.Length - 1)]) + @(
                '-c', 'import sys; print(1 if sys.version_info >= (3,11) else 0)'
            )
            $output = & $executable @arguments 2>$null
            if ($LASTEXITCODE -eq 0 -and $output -eq '1') { return $candidate }
        }
        catch { continue }
    }
    return $null
}

function Import-EnvFile {
    <#
        .SYNOPSIS
        Load KEY=VALUE pairs from the mode's env file into this process, the
        equivalent of `set -a; source "$ENV_FILE"` in the shell ports.
    #>
    if (Test-Path $script:EnvFile) {
        foreach ($line in Get-Content -LiteralPath $script:EnvFile) {
            $trimmed = $line.Trim()
            if (-not $trimmed -or $trimmed.StartsWith('#')) { continue }

            $separator = $trimmed.IndexOf('=')
            if ($separator -lt 1) { continue }

            $name = $trimmed.Substring(0, $separator).Trim()
            $value = $trimmed.Substring($separator + 1).Trim().Trim('"', "'")
            if ($value) {
                Set-Item -Path "env:$name" -Value ([Environment]::ExpandEnvironmentVariables($value))
            }
        }
    }
    elseif ($script:McpMode -eq 'dev') {
        Write-Error "Missing $($script:EnvFile). Copy .env.dev.example to .env.dev and adjust for local Anubis."
        exit 1
    }

    $script:ConfigDir = if ($env:NEURALNEXUS_MCP_CONFIG_DIR) {
        [Environment]::ExpandEnvironmentVariables($env:NEURALNEXUS_MCP_CONFIG_DIR)
    }
    else {
        $script:DefaultConfigDir
    }
}

function Install-Dependencies {
    <#
        .SYNOPSIS
        Create the virtual environment and install requirements.

        Skipped entirely for a packaged install: those ship a bundled runtime
        with dependencies already vendored at build time, so there is nothing
        to download and no compiler to find.
    #>
    if (Test-Path (Join-Path $script:RootDir 'python\python.exe')) {
        Write-Host 'Using the bundled Python runtime.'
        return
    }

    $systemPython = Find-SystemPython
    if (-not $systemPython) {
        Write-Error @'
Python 3.11 or newer was not found.

Install it from https://www.python.org/downloads/windows/ (tick "Add python.exe
to PATH" during setup), then run this script again.

The packaged installer (NeuralNexusMCPSetup.exe) bundles its own Python and
does not need this step.
'@
        exit 1
    }

    Push-Location $script:RootDir
    try {
        $venvPython = Join-Path $script:RootDir '.venv\Scripts\python.exe'
        if (-not (Test-Path $venvPython)) {
            Write-Host "Creating the virtual environment with $systemPython..."
            $parts = $systemPython.Split(' ')
            $arguments = @($parts[1..($parts.Length - 1)]) + @('-m', 'venv', '.venv')
            & $parts[0] @arguments
            if ($LASTEXITCODE -ne 0) { Write-Error 'Failed to create the virtual environment.'; exit 1 }
        }

        & $venvPython -m pip install --upgrade pip -q
        & $venvPython -m pip install -r (Join-Path $script:RootDir 'requirements.txt') -q
        if ($LASTEXITCODE -ne 0) { Write-Error 'Failed to install dependencies.'; exit 1 }
    }
    finally {
        Pop-Location
    }
}

function Test-FirstRun {
    Import-EnvFile
    $python = Get-PythonExecutable
    if (-not (Test-Path $python)) { return $true }

    Push-Location $script:RootDir
    try {
        & $python -c 'from src.daemon.setup import is_first_run; import sys; sys.exit(0 if is_first_run() else 1)'
        return ($LASTEXITCODE -eq 0)
    }
    finally {
        Pop-Location
    }
}

function Invoke-FirstRunSetup {
    <#
        .SYNOPSIS
        Run the one-time API-key + folder setup, interactively when there is a
        console and from environment variables when there is not.
    #>
    param([string[]]$ExtraArguments = @())

    Import-EnvFile
    if (-not (Test-FirstRun)) { return }

    Write-Host "First run - configuring daemon ($($script:McpMode))..."
    $python = Get-PythonExecutable

    Push-Location $script:RootDir
    try {
        if ([Environment]::UserInteractive) {
            & $python -m src.daemon setup @ExtraArguments
        }
        elseif ($env:NEURALNEXUS_API_KEY) {
            & $python -m src.daemon setup --non-interactive @ExtraArguments
        }
        else {
            Write-Error 'First run requires an interactive console or NEURALNEXUS_API_KEY.'
            exit 1
        }
        if ($LASTEXITCODE -ne 0) { Write-Error 'Setup did not complete.'; exit 1 }
    }
    finally {
        Pop-Location
    }
}

function Set-ConfigFromEnv {
    <#
        .SYNOPSIS
        Push any API base URL / port overrides from the env file into config.
    #>
    Import-EnvFile
    $python = Get-PythonExecutable
    if (-not (Test-Path $python)) { return }

    $arguments = @()
    if ($env:NEURALNEXUS_API_BASE_URL) { $arguments += @('--api-base-url', $env:NEURALNEXUS_API_BASE_URL) }
    if ($env:PORT) { $arguments += @('--port', $env:PORT) }
    if ($arguments.Count -eq 0) { return }

    Push-Location $script:RootDir
    try {
        & $python -m src.daemon configure @arguments
    }
    finally {
        Pop-Location
    }
}

function Install-WindowsService {
    <#
        .SYNOPSIS
        Register the service with the SCM.

        The config directory is passed as an absolute path on purpose. The
        service runs as LocalSystem, so it resolves %APPDATA% and ~ to the
        system profile rather than this user's — the same class of problem that
        forces systemd and launchd to pre-expand paths, only stricter.
    #>
    Assert-Administrator
    Import-EnvFile

    New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null

    $python = Get-PythonExecutable
    $arguments = @('-m', 'src.daemon', 'install-service', '--config-dir', $script:ConfigDir)
    if ($script:McpMode -eq 'dev') { $arguments += '--dev' }

    Push-Location $script:RootDir
    try {
        & $python @arguments
        if ($LASTEXITCODE -ne 0) { Write-Error 'Failed to register the Windows Service.'; exit 1 }
    }
    finally {
        Pop-Location
    }
}

function Remove-WindowsService {
    Assert-Administrator
    $python = Get-PythonExecutable
    if (-not (Test-Path $python)) { return }

    $arguments = @('-m', 'src.daemon', 'uninstall-service')
    if ($script:McpMode -eq 'dev') { $arguments += '--dev' }

    Push-Location $script:RootDir
    try {
        & $python @arguments
    }
    finally {
        Pop-Location
    }
}

function Get-McpService {
    return Get-Service -Name $script:ServiceName -ErrorAction SilentlyContinue
}

function Test-ServiceInstalled {
    return $null -ne (Get-McpService)
}

function Test-ServiceRunning {
    $service = Get-McpService
    return ($null -ne $service -and $service.Status -eq 'Running')
}

function Start-McpService {
    Assert-Administrator
    if (-not (Test-ServiceInstalled)) {
        Write-Error "Service is not installed. Run the installer first."
        exit 1
    }
    Start-Service -Name $script:ServiceName
    Write-Host "Started $($script:ServiceName)."
}

function Stop-McpService {
    <#
        .SYNOPSIS
        Stop the service, or fall back to the foreground process when the
        service is not installed (mirrors stop_foreground_daemon in lib.sh).
    #>
    if (Test-ServiceInstalled) {
        Assert-Administrator
        Stop-Service -Name $script:ServiceName -Force -ErrorAction SilentlyContinue
        Write-Host "Stopped $($script:ServiceName)."
        return
    }
    Stop-ForegroundDaemon
}

function Restart-McpService {
    Assert-Administrator
    if (-not (Test-ServiceInstalled)) {
        Write-Error "Service is not installed. Run the installer first."
        exit 1
    }
    Restart-Service -Name $script:ServiceName -Force
    Write-Host "Restarted $($script:ServiceName)."
}

function Restart-McpServiceIfRunning {
    if ((Test-ServiceInstalled) -and (Test-ServiceRunning) -and (Test-Administrator)) {
        Restart-Service -Name $script:ServiceName -Force
        Write-Host "Restarted $($script:ServiceName) so the change takes effect."
    }
    else {
        Write-Host 'Note: restart the service for the change to take effect.'
    }
}

function Watch-Logs {
    <#
        .SYNOPSIS
        Follow the daemon log. Replaces `journalctl -f` (Ubuntu) and
        `tail -F` (macOS); the SCM captures nothing on its own.
    #>
    New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null
    if (-not (Test-Path $script:LogFile)) {
        New-Item -ItemType File -Force -Path $script:LogFile | Out-Null
    }
    Write-Host "Following $($script:LogFile) (Ctrl+C to stop)..."
    Get-Content -LiteralPath $script:LogFile -Tail 50 -Wait
}

function Stop-ForegroundDaemon {
    <#
        .SYNOPSIS
        Stop a daemon started by hand, located by its listening port.
        Replaces `lsof -ti :PORT` + `kill` from the shell ports.
    #>
    Import-EnvFile

    $port = 8000
    $python = Get-PythonExecutable
    if (Test-Path $python) {
        Push-Location $script:RootDir
        try {
            $configured = & $python -c 'from src.daemon.config import DaemonConfig; print(DaemonConfig.load().local_port)' 2>$null
            if ($LASTEXITCODE -eq 0 -and $configured) { $port = [int]$configured }
        }
        catch { }
        finally { Pop-Location }
    }
    elseif ($env:PORT) {
        $port = [int]$env:PORT
    }

    $connections = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if (-not $connections) {
        Write-Host "No NeuralNexus MCP daemon ($($script:McpMode)) found on port $port."
        return
    }

    foreach ($processId in ($connections.OwningProcess | Select-Object -Unique)) {
        Write-Host "Stopping $($script:McpMode) process on port $port (PID $processId)..."
        Stop-Process -Id $processId -Force -ErrorAction SilentlyContinue
    }
}

function Install-AndStartService {
    param([string[]]$ExtraArguments = @())

    Invoke-FirstRunSetup -ExtraArguments $ExtraArguments
    Set-ConfigFromEnv
    Install-WindowsService
    Start-Service -Name $script:ServiceName
}

function Show-ServiceStatus {
    Write-Host "Mode:   $($script:McpMode)"
    Write-Host "Env:    $($script:EnvFile)"
    Write-Host "Config: $($script:ConfigDir)"
    Write-Host "Log:    $($script:LogFile)"
    Write-Host ''

    $service = Get-McpService
    if ($service) {
        Write-Host "Service: $($script:ServiceName)"
        Write-Host "  status:     $($service.Status)"
        Write-Host "  start type: $($service.StartType)"
    }
    else {
        Write-Host "Service not installed ($($script:ServiceName))."
    }
    Write-Host ''

    $python = Get-PythonExecutable
    if (Test-Path $python) {
        Import-EnvFile
        Push-Location $script:RootDir
        try {
            & $python -m src.daemon status
        }
        finally {
            Pop-Location
        }
    }
}

Initialize-McpMode -Mode 'prod'
