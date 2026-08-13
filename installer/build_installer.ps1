# Build NeuralNexusMCPSetup.exe.
#
# Produces a fully self-contained installer: an embedded CPython runtime with
# every dependency vendored in at build time, so the end user's machine needs
# no Python, no compiler, and no network access during install.
#
# Run this on Windows, with Inno Setup 6 installed:
#     .\installer\build_installer.ps1
#
# Output: dist\NeuralNexusMCPSetup.exe

[CmdletBinding()]
param(
    [string]$PythonVersion = '3.12.8',
    [switch]$SkipInnoSetup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RootDir = Split-Path -Parent $PSScriptRoot
$BuildDir = Join-Path $RootDir 'build'
$PayloadDir = Join-Path $BuildDir 'payload'
$PythonDir = Join-Path $PayloadDir 'python'
$DistDir = Join-Path $RootDir 'dist'

Write-Host "Building NeuralNexus MCP installer (Python $PythonVersion)" -ForegroundColor Cyan

# --- 1. Clean ---------------------------------------------------------------

if (Test-Path $BuildDir) { Remove-Item -LiteralPath $BuildDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $PayloadDir, $PythonDir, $DistDir | Out-Null

# --- 2. Embedded CPython ----------------------------------------------------

$embedZipName = "python-$PythonVersion-embed-amd64.zip"
$embedZipPath = Join-Path $BuildDir $embedZipName
$embedUrl = "https://www.python.org/ftp/python/$PythonVersion/$embedZipName"

Write-Host "Downloading $embedUrl..."
Invoke-WebRequest -Uri $embedUrl -OutFile $embedZipPath -UseBasicParsing
Expand-Archive -LiteralPath $embedZipPath -DestinationPath $PythonDir -Force

# The embedded distribution ships with site imports disabled, which means
# site-packages is ignored entirely and no vendored dependency is importable.
# Uncommenting "import site" in the ._pth file is what turns it back on.
$pthFile = Get-ChildItem -LiteralPath $PythonDir -Filter 'python*._pth' | Select-Object -First 1
if (-not $pthFile) { throw "No python*._pth found in $PythonDir." }

$pthLines = Get-Content -LiteralPath $pthFile.FullName
$patchedLines = $pthLines | ForEach-Object {
    if ($_ -match '^\s*#\s*import\s+site\s*$') { 'import site' } else { $_ }
}
if ($patchedLines -notcontains 'import site') { $patchedLines += 'import site' }
# The repo root must be importable so that "-m src.daemon" resolves.
if ($patchedLines -notcontains '..') { $patchedLines += '..' }
Set-Content -LiteralPath $pthFile.FullName -Value $patchedLines -Encoding ASCII

Write-Host "Patched $($pthFile.Name) to enable site-packages."

# --- 3. pip + dependencies (vendored at build time) -------------------------

$getPipPath = Join-Path $BuildDir 'get-pip.py'
Write-Host 'Downloading get-pip.py...'
Invoke-WebRequest -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPipPath -UseBasicParsing

$pythonExe = Join-Path $PythonDir 'python.exe'
& $pythonExe $getPipPath --no-warn-script-location
if ($LASTEXITCODE -ne 0) { throw 'Failed to bootstrap pip into the embedded runtime.' }

Write-Host 'Installing dependencies into the embedded runtime...'
& $pythonExe -m pip install --no-warn-script-location -r (Join-Path $RootDir 'requirements.txt')
if ($LASTEXITCODE -ne 0) { throw 'Failed to install dependencies.' }

# pywin32 drops its DLLs in site-packages\pywin32_system32; they must sit
# beside python.exe or the service host cannot import win32service.
$pywin32SystemDir = Join-Path $PythonDir 'Lib\site-packages\pywin32_system32'
if (Test-Path $pywin32SystemDir) {
    Copy-Item -Path (Join-Path $pywin32SystemDir '*.dll') -Destination $PythonDir -Force
    Write-Host 'Copied pywin32 system DLLs beside python.exe.'
}

# --- 4. Application payload -------------------------------------------------

Write-Host 'Staging application files...'
Copy-Item -Path (Join-Path $RootDir 'src') -Destination $PayloadDir -Recurse -Force
Copy-Item -Path (Join-Path $RootDir 'requirements.txt') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'README.md') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'LICENSE') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir '.env.example') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'neuralnexus-mcp.ps1') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'neuralnexus-mcp.cmd') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'manager.ps1') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'NeuralNexus MCP Manager.cmd') -Destination $PayloadDir -Force
Copy-Item -Path (Join-Path $RootDir 'scripts') -Destination $PayloadDir -Recurse -Force

# Strip caches so they cannot shadow the shipped sources.
Get-ChildItem -LiteralPath $PayloadDir -Recurse -Directory -Filter '__pycache__' |
    Remove-Item -Recurse -Force

# --- 5. Inno Setup ----------------------------------------------------------

if ($SkipInnoSetup) {
    Write-Host "Payload staged at $PayloadDir (skipped Inno Setup)." -ForegroundColor Green
    exit 0
}

$innoCompiler = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $innoCompiler) {
    throw @'
Inno Setup 6 was not found. Install it from https://jrsoftware.org/isdl.php
and run this script again, or pass -SkipInnoSetup to stage the payload only.
'@
}

Write-Host "Compiling the installer with $innoCompiler..."
& $innoCompiler (Join-Path $PSScriptRoot 'neuralnexus-mcp.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed.' }

Write-Host ''
Write-Host "Built $(Join-Path $DistDir 'NeuralNexusMCPSetup.exe')" -ForegroundColor Green
Write-Host ''
Write-Host 'Note: this installer is unsigned, so Windows SmartScreen will warn'
Write-Host 'users on first run. Signing needs an Authenticode certificate.'
