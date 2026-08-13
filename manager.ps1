# NeuralNexus MCP Manager - the graphical front end to the daemon.
#
# Everything here is also reachable from neuralnexus-mcp.cmd; this window exists
# so that installing, sharing a folder, and checking that the service is alive
# never require a terminal.
#
# Built on Windows Forms rather than a Python toolkit on purpose: the packaged
# installer ships the CPython embeddable distribution, which has no tkinter, so
# a Python window would mean shipping a whole Tcl/Tk payload. Windows Forms is
# already on every supported version of Windows.
#
# Launch it with "NeuralNexus MCP Manager.cmd", the Start-menu shortcut, or
# ".\neuralnexus-mcp.cmd gui".

[CmdletBinding()]
param(
    [ValidateSet('prod', 'dev')]
    [string]$Mode = 'prod'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'scripts\lib.ps1')
Initialize-McpMode -Mode $Mode

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Without this the window is bitmap-scaled on high-DPI displays and every label
# renders blurry. Windows Forms on .NET Framework has no managed equivalent, so
# the process declares awareness itself before the first control exists.
try {
    Add-Type -Namespace NeuralNexus -Name DisplayScaling -MemberDefinition @'
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();
'@
    [NeuralNexus.DisplayScaling]::SetProcessDPIAware() | Out-Null
}
catch {
    # Already set by the host, or an OS without the entry point. Cosmetic only.
}

[System.Windows.Forms.Application]::EnableVisualStyles()

# --- Palette ----------------------------------------------------------------

$colorRunning = [System.Drawing.Color]::FromArgb(46, 160, 67)
$colorStopped = [System.Drawing.Color]::FromArgb(191, 135, 0)
$colorMissing = [System.Drawing.Color]::FromArgb(110, 118, 129)
$colorWorking = [System.Drawing.Color]::FromArgb(31, 111, 235)
$colorMuted = [System.Drawing.Color]::FromArgb(87, 96, 106)
$colorSurface = [System.Drawing.Color]::FromArgb(250, 250, 250)

$fontBase = New-Object System.Drawing.Font('Segoe UI', 9)
$fontStatus = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
$fontSection = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$fontDot = New-Object System.Drawing.Font('Segoe UI', 15)
$fontLog = New-Object System.Drawing.Font('Consolas', 8.5)

# --- Shared state -----------------------------------------------------------

# The child process of the operation currently in flight, if any. Operations run
# out-of-process (see Start-McpAction) and are polled by a timer rather than
# waited on, so the window keeps repainting while the Service Control Manager or
# pip does its work.
$script:pendingProcess = $null
$script:pendingDescription = ''
$script:pendingOnSuccess = $null

# Both panes repaint from a 2-second timer, and rebuilding them unconditionally
# would reset the log scroll position and drop the user's list selection twice a
# second. Each pane rebuilds only when its source has actually changed.
$script:lastLogSignature = ''
$script:lastFolderSignature = $null

# --- Form -------------------------------------------------------------------

$form = New-Object System.Windows.Forms.Form
$form.Text = if ($Mode -eq 'dev') { 'NeuralNexus MCP Manager (dev)' } else { 'NeuralNexus MCP Manager' }
$form.Size = New-Object System.Drawing.Size(660, 700)
$form.MinimumSize = New-Object System.Drawing.Size(560, 560)
$form.StartPosition = 'CenterScreen'
$form.Font = $fontBase
$form.BackColor = [System.Drawing.Color]::White

# --- Menu -------------------------------------------------------------------

$menu = New-Object System.Windows.Forms.MenuStrip
$advancedMenu = New-Object System.Windows.Forms.ToolStripMenuItem
$advancedMenu.Text = '&Advanced'
$menuInstall = New-Object System.Windows.Forms.ToolStripMenuItem
$menuInstall.Text = 'Install or repair the service...'
$menuUninstall = New-Object System.Windows.Forms.ToolStripMenuItem
$menuUninstall.Text = 'Uninstall NeuralNexus MCP...'
$menuOpenSettings = New-Object System.Windows.Forms.ToolStripMenuItem
$menuOpenSettings.Text = 'Open settings folder'
$menuOpenLogs = New-Object System.Windows.Forms.ToolStripMenuItem
$menuOpenLogs.Text = 'Open log folder'
$advancedMenu.DropDownItems.AddRange(@(
        $menuInstall,
        $menuUninstall,
        (New-Object System.Windows.Forms.ToolStripSeparator),
        $menuOpenSettings,
        $menuOpenLogs
    ))
$menu.Items.Add($advancedMenu) | Out-Null
$form.MainMenuStrip = $menu

# --- Header: service state and controls -------------------------------------

$headerPanel = New-Object System.Windows.Forms.Panel
$headerPanel.Dock = 'Top'
$headerPanel.Height = 96
$headerPanel.BackColor = $colorSurface
$headerPanel.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 12)

$statusDotLabel = New-Object System.Windows.Forms.Label
$statusDotLabel.Text = [char]0x25CF
$statusDotLabel.Font = $fontDot
$statusDotLabel.AutoSize = $true
$statusDotLabel.Location = New-Object System.Drawing.Point(16, 14)
$headerPanel.Controls.Add($statusDotLabel)

$statusTextLabel = New-Object System.Windows.Forms.Label
$statusTextLabel.Font = $fontStatus
$statusTextLabel.AutoSize = $true
$statusTextLabel.Location = New-Object System.Drawing.Point(42, 18)
$headerPanel.Controls.Add($statusTextLabel)

$statusDetailLabel = New-Object System.Windows.Forms.Label
$statusDetailLabel.ForeColor = $colorMuted
$statusDetailLabel.AutoSize = $true
$statusDetailLabel.Location = New-Object System.Drawing.Point(44, 46)
$headerPanel.Controls.Add($statusDetailLabel)

$serviceToggleButton = New-Object System.Windows.Forms.Button
$serviceToggleButton.Text = 'Start'
$serviceToggleButton.Size = New-Object System.Drawing.Size(96, 30)
$serviceToggleButton.Location = New-Object System.Drawing.Point(360, 20)
$serviceToggleButton.Anchor = 'Top,Right'
$headerPanel.Controls.Add($serviceToggleButton)

$restartButton = New-Object System.Windows.Forms.Button
$restartButton.Text = 'Restart'
$restartButton.Size = New-Object System.Drawing.Size(96, 30)
$restartButton.Location = New-Object System.Drawing.Point(462, 20)
$restartButton.Anchor = 'Top,Right'
$headerPanel.Controls.Add($restartButton)

$refreshButton = New-Object System.Windows.Forms.Button
$refreshButton.Text = 'Refresh'
$refreshButton.Size = New-Object System.Drawing.Size(72, 24)
$refreshButton.Location = New-Object System.Drawing.Point(486, 56)
$refreshButton.Anchor = 'Top,Right'
$refreshButton.FlatStyle = 'Flat'
$headerPanel.Controls.Add($refreshButton)

# --- Log pane ---------------------------------------------------------------

$logPanel = New-Object System.Windows.Forms.Panel
$logPanel.Dock = 'Bottom'
$logPanel.Height = 220
$logPanel.Padding = New-Object System.Windows.Forms.Padding(16, 8, 16, 16)

$logHeadingLabel = New-Object System.Windows.Forms.Label
$logHeadingLabel.Text = 'Log'
$logHeadingLabel.Font = $fontSection
$logHeadingLabel.AutoSize = $true
$logHeadingLabel.Location = New-Object System.Drawing.Point(16, 8)
$logPanel.Controls.Add($logHeadingLabel)

$openLogButton = New-Object System.Windows.Forms.Button
$openLogButton.Text = 'Open log folder'
$openLogButton.Size = New-Object System.Drawing.Size(120, 24)
$openLogButton.Location = New-Object System.Drawing.Point(486, 4)
$openLogButton.Anchor = 'Top,Right'
$openLogButton.FlatStyle = 'Flat'
$logPanel.Controls.Add($openLogButton)

$logTextBox = New-Object System.Windows.Forms.TextBox
$logTextBox.Multiline = $true
$logTextBox.ReadOnly = $true
$logTextBox.ScrollBars = 'Vertical'
$logTextBox.WordWrap = $false
$logTextBox.Font = $fontLog
$logTextBox.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 250)
$logTextBox.Location = New-Object System.Drawing.Point(16, 32)
$logTextBox.Size = New-Object System.Drawing.Size(590, 168)
$logTextBox.Anchor = 'Top,Bottom,Left,Right'
$logPanel.Controls.Add($logTextBox)

# --- Shared folders ---------------------------------------------------------

$foldersPanel = New-Object System.Windows.Forms.Panel
$foldersPanel.Dock = 'Fill'
$foldersPanel.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 8)

$foldersHeadingLabel = New-Object System.Windows.Forms.Label
$foldersHeadingLabel.Text = 'Shared folders'
$foldersHeadingLabel.Font = $fontSection
$foldersHeadingLabel.AutoSize = $true
$foldersHeadingLabel.Location = New-Object System.Drawing.Point(16, 12)
$foldersPanel.Controls.Add($foldersHeadingLabel)

$foldersHintLabel = New-Object System.Windows.Forms.Label
$foldersHintLabel.Text = 'Your avatar can read these folders and the folders inside them. Nothing else.'
$foldersHintLabel.ForeColor = $colorMuted
$foldersHintLabel.AutoSize = $true
$foldersHintLabel.Location = New-Object System.Drawing.Point(16, 32)
$foldersPanel.Controls.Add($foldersHintLabel)

$foldersListBox = New-Object System.Windows.Forms.ListBox
$foldersListBox.Location = New-Object System.Drawing.Point(16, 56)
$foldersListBox.Size = New-Object System.Drawing.Size(590, 150)
$foldersListBox.Anchor = 'Top,Bottom,Left,Right'
$foldersListBox.IntegralHeight = $false
$foldersPanel.Controls.Add($foldersListBox)

$addFolderButton = New-Object System.Windows.Forms.Button
$addFolderButton.Text = 'Add folder...'
$addFolderButton.Size = New-Object System.Drawing.Size(110, 28)
$addFolderButton.Location = New-Object System.Drawing.Point(16, 214)
$addFolderButton.Anchor = 'Bottom,Left'
$foldersPanel.Controls.Add($addFolderButton)

$removeFolderButton = New-Object System.Windows.Forms.Button
$removeFolderButton.Text = 'Stop sharing'
$removeFolderButton.Size = New-Object System.Drawing.Size(110, 28)
$removeFolderButton.Location = New-Object System.Drawing.Point(134, 214)
$removeFolderButton.Anchor = 'Bottom,Left'
$foldersPanel.Controls.Add($removeFolderButton)

# --- First-run setup card ---------------------------------------------------

$setupPanel = New-Object System.Windows.Forms.Panel
$setupPanel.Dock = 'Fill'
$setupPanel.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 8)
$setupPanel.Visible = $false

$setupHeadingLabel = New-Object System.Windows.Forms.Label
$setupHeadingLabel.Text = 'Connect this computer to your avatar'
$setupHeadingLabel.Font = $fontStatus
$setupHeadingLabel.AutoSize = $true
$setupHeadingLabel.Location = New-Object System.Drawing.Point(16, 16)
$setupPanel.Controls.Add($setupHeadingLabel)

$apiKeyHintLabel = New-Object System.Windows.Forms.Label
$apiKeyHintLabel.Text = 'Paste the API key from your NeuralNexus account settings. It starts with "sk-".'
$apiKeyHintLabel.ForeColor = $colorMuted
$apiKeyHintLabel.AutoSize = $true
$apiKeyHintLabel.Location = New-Object System.Drawing.Point(16, 48)
$setupPanel.Controls.Add($apiKeyHintLabel)

$apiKeyTextBox = New-Object System.Windows.Forms.TextBox
$apiKeyTextBox.Location = New-Object System.Drawing.Point(16, 72)
$apiKeyTextBox.Size = New-Object System.Drawing.Size(590, 24)
$apiKeyTextBox.Anchor = 'Top,Left,Right'
$apiKeyTextBox.UseSystemPasswordChar = $true
$setupPanel.Controls.Add($apiKeyTextBox)

$showKeyCheckBox = New-Object System.Windows.Forms.CheckBox
$showKeyCheckBox.Text = 'Show key'
$showKeyCheckBox.AutoSize = $true
$showKeyCheckBox.Location = New-Object System.Drawing.Point(16, 102)
$setupPanel.Controls.Add($showKeyCheckBox)

$watchFolderHintLabel = New-Object System.Windows.Forms.Label
$watchFolderHintLabel.Text = 'Choose the folder your avatar may read. You can add more later.'
$watchFolderHintLabel.ForeColor = $colorMuted
$watchFolderHintLabel.AutoSize = $true
$watchFolderHintLabel.Location = New-Object System.Drawing.Point(16, 138)
$setupPanel.Controls.Add($watchFolderHintLabel)

$watchFolderTextBox = New-Object System.Windows.Forms.TextBox
$watchFolderTextBox.Location = New-Object System.Drawing.Point(16, 162)
$watchFolderTextBox.Size = New-Object System.Drawing.Size(470, 24)
$watchFolderTextBox.Anchor = 'Top,Left,Right'
$setupPanel.Controls.Add($watchFolderTextBox)

$browseFolderButton = New-Object System.Windows.Forms.Button
$browseFolderButton.Text = 'Browse...'
$browseFolderButton.Size = New-Object System.Drawing.Size(110, 26)
$browseFolderButton.Location = New-Object System.Drawing.Point(496, 161)
$browseFolderButton.Anchor = 'Top,Right'
$setupPanel.Controls.Add($browseFolderButton)

$setupSubmitButton = New-Object System.Windows.Forms.Button
$setupSubmitButton.Text = 'Install and start'
$setupSubmitButton.Size = New-Object System.Drawing.Size(150, 32)
$setupSubmitButton.Location = New-Object System.Drawing.Point(16, 206)
$setupPanel.Controls.Add($setupSubmitButton)

$setupNoteLabel = New-Object System.Windows.Forms.Label
$setupNoteLabel.Text = 'Windows will ask for Administrator permission once, to register the background service.'
$setupNoteLabel.ForeColor = $colorMuted
$setupNoteLabel.AutoSize = $true
$setupNoteLabel.Location = New-Object System.Drawing.Point(16, 246)
$setupPanel.Controls.Add($setupNoteLabel)

# --- Status strip -----------------------------------------------------------

$statusStrip = New-Object System.Windows.Forms.StatusStrip
$statusStripLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusStripLabel.Text = ''
$statusStrip.Items.Add($statusStripLabel) | Out-Null

# Docking is resolved in reverse order of the Controls collection: the control
# added last claims its edge first. So the panels go in inside-out - the two
# Fill panels first, then the bottom edges from innermost to outermost, then the
# top edges - and each docked control only ever consumes space its neighbours
# have already declined.
$form.Controls.Add($setupPanel)
$form.Controls.Add($foldersPanel)
$form.Controls.Add($logPanel)
$form.Controls.Add($statusStrip)
$form.Controls.Add($headerPanel)
$form.Controls.Add($menu)

# --- Rendering --------------------------------------------------------------

function Show-Problem {
    param([Parameter(Mandatory)][string]$Message, [string]$Title = 'NeuralNexus MCP')
    [System.Windows.Forms.MessageBox]::Show(
        $form, $Message, $Title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
}

function Set-BusyState {
    <#
        .SYNOPSIS
        Disable everything that would start a second operation, and say what is
        happening in the header.
    #>
    param([Parameter(Mandatory)][string]$Description)

    $statusDotLabel.ForeColor = $colorWorking
    $statusTextLabel.Text = $Description
    $statusDetailLabel.Text = 'Waiting for Windows...'
    foreach ($control in @(
            $serviceToggleButton, $restartButton, $refreshButton,
            $addFolderButton, $removeFolderButton, $setupSubmitButton)) {
        $control.Enabled = $false
    }
    $advancedMenu.Enabled = $false
}

function Update-FolderList {
    $folders = Get-SharedFolders
    $signature = ($folders -join "`n")
    if ($signature -eq $script:lastFolderSignature) { return }
    $script:lastFolderSignature = $signature

    $selected = $foldersListBox.SelectedItem
    $foldersListBox.BeginUpdate()
    try {
        $foldersListBox.Items.Clear()
        if ($folders.Count -eq 0) {
            $foldersListBox.Items.Add('No folders are shared yet. Choose "Add folder..." to share one.') | Out-Null
            $foldersListBox.Enabled = $false
            $removeFolderButton.Enabled = $false
        }
        else {
            foreach ($folder in $folders) { $foldersListBox.Items.Add($folder) | Out-Null }
            $foldersListBox.Enabled = $true
            $removeFolderButton.Enabled = $true
            if ($null -ne $selected -and $foldersListBox.Items.Contains($selected)) {
                $foldersListBox.SelectedItem = $selected
            }
        }
    }
    finally {
        $foldersListBox.EndUpdate()
    }
}

function Update-LogPane {
    if (-not (Test-Path -LiteralPath $script:LogFile)) {
        if ($logTextBox.Text -ne '') { return }
        $logTextBox.Text = "No log yet. It appears at:`r`n$($script:LogFile)"
        return
    }

    # Re-reading and re-assigning the text resets the caret and the scroll
    # position, so the file is only re-read when it has actually changed.
    $item = Get-Item -LiteralPath $script:LogFile
    $signature = '{0}:{1}' -f $item.Length, $item.LastWriteTimeUtc.Ticks
    if ($signature -eq $script:lastLogSignature) { return }
    $script:lastLogSignature = $signature

    try {
        $lines = @(Get-Content -LiteralPath $script:LogFile -Tail 200 -ErrorAction Stop)
    }
    catch {
        # The service holds the log open, so a read can land mid-write. Drop the
        # cached signature so the next tick tries again instead of treating this
        # failed read as the current contents.
        $script:lastLogSignature = ''
        return
    }

    $logTextBox.Text = ($lines -join "`r`n")
    $logTextBox.SelectionStart = $logTextBox.TextLength
    $logTextBox.ScrollToCaret()
}

function Update-Window {
    <#
        .SYNOPSIS
        Repaint from the current state on disk and in the Service Control
        Manager. Safe to call on a timer: it reads config.json directly and
        never starts a process.
    #>
    if ($null -ne $script:pendingProcess) { return }

    $configured = Test-ApiKeySaved
    $setupPanel.Visible = -not $configured
    $foldersPanel.Visible = $configured
    $logPanel.Visible = $configured

    $statusStripLabel.Text = "Settings: $($script:ConfigDir)"
    $refreshButton.Enabled = $true
    $advancedMenu.Enabled = $true

    if (-not $configured) {
        $statusDotLabel.ForeColor = $colorMissing
        $statusTextLabel.Text = 'Not set up yet'
        $statusDetailLabel.Text = 'Add your API key and a folder to get started.'
        $serviceToggleButton.Visible = $false
        $restartButton.Visible = $false
        $setupSubmitButton.Enabled = $true
        return
    }

    $serviceToggleButton.Visible = $true
    $restartButton.Visible = $true

    $state = Get-ServiceStateSummary
    if (-not $state.Installed) {
        $statusDotLabel.ForeColor = $colorMissing
        $statusTextLabel.Text = 'Service not installed'
        $statusDetailLabel.Text = 'Use Advanced > Install or repair the service.'
        $serviceToggleButton.Text = 'Install'
        $serviceToggleButton.Enabled = $true
        $restartButton.Enabled = $false
    }
    elseif ($state.Running) {
        $statusDotLabel.ForeColor = $colorRunning
        $statusTextLabel.Text = 'Running'
        $statusDetailLabel.Text = if ($state.AutoStarts) {
            'Starts automatically when this computer boots.'
        }
        else {
            "Start type: $($state.StartType)"
        }
        $serviceToggleButton.Text = 'Stop'
        $serviceToggleButton.Enabled = $true
        $restartButton.Enabled = $true
    }
    else {
        $statusDotLabel.ForeColor = $colorStopped
        $statusTextLabel.Text = 'Stopped'
        $statusDetailLabel.Text = "Your avatar cannot read the shared folders while the service is stopped (state: $($state.Status))."
        $serviceToggleButton.Text = 'Start'
        $serviceToggleButton.Enabled = $true
        $restartButton.Enabled = $false
    }

    $addFolderButton.Enabled = $true
    Update-FolderList
    Update-LogPane
}

# --- Operations -------------------------------------------------------------

function Start-TrackedOperation {
    <#
        .SYNOPSIS
        Launch a child operation and hand it to the poll timer.

        $Launch must return the process object. A cancelled UAC prompt throws
        out of Start-Process, which is treated as "nothing happened" rather than
        an error, because the user has already said no.
    #>
    param(
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][scriptblock]$Launch,
        [scriptblock]$OnSuccess
    )

    Set-BusyState -Description $Description
    try {
        $process = & $Launch
    }
    catch {
        $message = $_.Exception.Message
        Update-Window
        if ($message -notmatch 'canceled by the user') {
            Show-Problem -Message $message
        }
        return
    }

    $script:pendingProcess = $process
    $script:pendingDescription = $Description
    $script:pendingOnSuccess = $OnSuccess
    $operationTimer.Start()
}

function Complete-Operation {
    $process = $script:pendingProcess
    $description = $script:pendingDescription
    $onSuccess = $script:pendingOnSuccess

    $operationTimer.Stop()
    $script:pendingProcess = $null
    $script:pendingDescription = ''
    $script:pendingOnSuccess = $null

    $exitCode = $process.ExitCode
    if ($exitCode -eq 0) {
        if ($null -ne $onSuccess) { & $onSuccess }
        Update-Window
        return
    }

    Update-Window
    Show-Problem -Message @"
$description did not finish (exit code $exitCode).

The log may say why:
$($script:LogFile)
"@
}

$operationTimer = New-Object System.Windows.Forms.Timer
$operationTimer.Interval = 300
$operationTimer.Add_Tick({
        if ($null -eq $script:pendingProcess) {
            $operationTimer.Stop()
            return
        }
        if ($script:pendingProcess.HasExited) { Complete-Operation }
    })

$refreshTimer = New-Object System.Windows.Forms.Timer
$refreshTimer.Interval = 2000
$refreshTimer.Add_Tick({ Update-Window })

# --- Events -----------------------------------------------------------------

$refreshButton.Add_Click({
        # Clear both caches so an explicit Refresh really re-reads from disk,
        # even when the file stamps say nothing changed.
        $script:lastLogSignature = ''
        $script:lastFolderSignature = $null
        Update-Window
    })

$serviceToggleButton.Add_Click({
        $state = Get-ServiceStateSummary
        if (-not $state.Installed) {
            Start-TrackedOperation -Description 'Installing the service' -Launch {
                Start-McpAction -Action 'install' -Elevated -PassThru
            }
            return
        }
        if ($state.Running) {
            Start-TrackedOperation -Description 'Stopping the service' -Launch {
                Start-McpAction -Action 'stop' -Elevated -Hidden -PassThru
            }
        }
        else {
            Start-TrackedOperation -Description 'Starting the service' -Launch {
                Start-McpAction -Action 'start' -Elevated -Hidden -PassThru
            }
        }
    })

$restartButton.Add_Click({
        Start-TrackedOperation -Description 'Restarting the service' -Launch {
            Start-McpAction -Action 'restart' -Elevated -Hidden -PassThru
        }
    })

$addFolderButton.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Choose a folder to share with your avatar'
        $dialog.ShowNewFolderButton = $false
        if ($dialog.ShowDialog($form) -ne [System.Windows.Forms.DialogResult]::OK) { return }

        try {
            # Sharing a folder only rewrites config.json in this user's profile,
            # so it needs no elevation. Restarting the service to pick the
            # change up does, which is why that is a separate step.
            Add-SharedFolder -Folders @($dialog.SelectedPath)
        }
        catch {
            Show-Problem -Message $_.Exception.Message
            return
        }

        Update-FolderList
        if ((Get-ServiceStateSummary).Running) {
            Start-TrackedOperation -Description 'Restarting the service' -Launch {
                Start-McpAction -Action 'restart' -Elevated -Hidden -PassThru
            }
        }
    })

$removeFolderButton.Add_Click({
        $selected = $foldersListBox.SelectedItem
        if ($null -eq $selected) {
            Show-Problem -Message 'Select a folder in the list first.'
            return
        }

        $answer = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Stop sharing this folder with your avatar?`n`n$selected`n`nThe folder and its files are not changed.",
            'Stop sharing',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        try {
            Remove-SharedFolder -Folders @([string]$selected)
        }
        catch {
            Show-Problem -Message $_.Exception.Message
            return
        }

        Update-FolderList
        if ((Get-ServiceStateSummary).Running) {
            Start-TrackedOperation -Description 'Restarting the service' -Launch {
                Start-McpAction -Action 'restart' -Elevated -Hidden -PassThru
            }
        }
    })

$showKeyCheckBox.Add_CheckedChanged({
        $apiKeyTextBox.UseSystemPasswordChar = -not $showKeyCheckBox.Checked
    })

$browseFolderButton.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Choose the folder your avatar may read'
        $dialog.ShowNewFolderButton = $false
        if ($watchFolderTextBox.Text -and (Test-Path -LiteralPath $watchFolderTextBox.Text)) {
            $dialog.SelectedPath = $watchFolderTextBox.Text
        }
        if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
            $watchFolderTextBox.Text = $dialog.SelectedPath
        }
    })

$setupSubmitButton.Add_Click({
        $apiKey = $apiKeyTextBox.Text.Trim()
        $watchFolder = $watchFolderTextBox.Text.Trim()

        if (-not $apiKey.StartsWith('sk-')) {
            Show-Problem -Message 'NeuralNexus API keys start with "sk-". Paste the full key from your account settings.'
            return
        }
        if (-not $watchFolder -or -not (Test-Path -LiteralPath $watchFolder -PathType Container)) {
            Show-Problem -Message 'Choose an existing folder to share.'
            return
        }

        # Two stages: saving settings runs as this user so the config lands in
        # this profile, then registering the service elevates.
        Start-TrackedOperation -Description 'Saving your settings' -Launch {
            Invoke-UnattendedSetup -ApiKey $apiKey -WatchFolder $watchFolder -PassThru
        } -OnSuccess {
            $apiKeyTextBox.Clear()
            Start-TrackedOperation -Description 'Installing the service' -Launch {
                Start-McpAction -Action 'install' -Elevated -PassThru
            }
        }
    })

$menuInstall.Add_Click({
        Start-TrackedOperation -Description 'Installing the service' -Launch {
            Start-McpAction -Action 'install' -Elevated -PassThru
        }
    })

$menuUninstall.Add_Click({
        $answer = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Remove the NeuralNexus MCP background service from this computer?`n`nYour avatar will lose access to the shared folders.",
            'Uninstall NeuralNexus MCP',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $purgeAnswer = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Also remove your saved settings and API key?`n`n$($script:ConfigDir)",
            'Uninstall NeuralNexus MCP',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question)
        $purge = ($purgeAnswer -eq [System.Windows.Forms.DialogResult]::Yes)

        Start-TrackedOperation -Description 'Uninstalling' -Launch {
            Start-McpAction -Action 'uninstall' -Elevated -Purge:$purge -PassThru
        }
    })

$menuOpenSettings.Add_Click({
        if (-not (Test-Path -LiteralPath $script:ConfigDir)) {
            Show-Problem -Message "Nothing saved yet. This folder appears after setup:`n`n$($script:ConfigDir)"
            return
        }
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $script:ConfigDir) | Out-Null
    })

$menuOpenLogs.Add_Click({
        New-Item -ItemType Directory -Force -Path $script:LogDir | Out-Null
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $script:LogDir) | Out-Null
    })

$form.Add_Shown({
        Update-Window
        if (-not (Test-ApiKeySaved)) {
            # Offer the same folder the terminal setup would have offered.
            $default = @(
                (Join-Path $env:USERPROFILE 'Documents\Health Auto Export\health_metric_data'),
                (Join-Path $env:USERPROFILE 'OneDrive\Documents\Health Auto Export\health_metric_data'),
                (Join-Path $env:USERPROFILE 'Documents'),
                (Join-Path $env:USERPROFILE 'OneDrive\Documents'),
                (Join-Path $env:USERPROFILE 'Downloads')
            ) | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | Select-Object -First 1
            if ($default) { $watchFolderTextBox.Text = $default }
            $apiKeyTextBox.Focus() | Out-Null
        }
        $refreshTimer.Start()
    })

$form.Add_FormClosing({
        $refreshTimer.Stop()
        $operationTimer.Stop()
    })

[void]$form.ShowDialog()
$form.Dispose()
