; NeuralNexus MCP - Windows installer
;
; Built by installer\build_installer.ps1, which stages build\payload first.
;
; This script carries the part of setup that the Unix builds do in a terminal.
; A Windows Service cannot prompt, so the API key and shared folder are
; collected by the two custom wizard pages below and handed to the existing
; `src.daemon setup --non-interactive` path.

#define AppName "NeuralNexus MCP"
#define AppVersion "0.1.0"
#define AppPublisher "Afterlife Systems"
#define AppUrl "https://api.neuralnexus.site"
#define ServiceName "NeuralNexusMCP"

[Setup]
AppId={{7A1F6C2E-9B84-4D3A-B1E5-2C7D8F4A6B90}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
DefaultDirName={autopf}\NeuralNexus\MCP
DefaultGroupName=NeuralNexus
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=NeuralNexusMCPSetup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Registering a Windows Service requires elevation.
PrivilegesRequired=admin
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
UninstallDisplayName={#AppName}
LicenseFile=..\LICENSE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\build\payload\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; Points at PowerShell directly rather than at a .cmd wrapper so that opening
; the manager does not flash a console window behind it.
Name: "{group}\NeuralNexus MCP Manager"; \
    Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
    Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\manager.ps1"""; \
    WorkingDir: "{app}"
Name: "{group}\Uninstall NeuralNexus MCP"; Filename: "{uninstallexe}"

[Run]
; Order matters: write config before the service is registered, so the service
; finds credentials the first time it starts.
Filename: "{app}\python\python.exe"; \
    Parameters: "-m src.daemon setup --non-interactive --api-key ""{code:GetApiKey}"" --watch ""{code:GetWatchFolder}"""; \
    WorkingDir: "{app}"; \
    StatusMsg: "Saving your NeuralNexus settings..."; \
    Flags: runhidden waituntilterminated

Filename: "{app}\python\python.exe"; \
    Parameters: "-m src.daemon install-service --config-dir ""{code:GetConfigDir}"""; \
    WorkingDir: "{app}"; \
    StatusMsg: "Registering the NeuralNexus MCP service..."; \
    Flags: runhidden waituntilterminated

Filename: "{sys}\sc.exe"; \
    Parameters: "start {#ServiceName}"; \
    StatusMsg: "Starting the NeuralNexus MCP service..."; \
    Flags: runhidden waituntilterminated

[UninstallRun]
Filename: "{sys}\sc.exe"; Parameters: "stop {#ServiceName}"; \
    Flags: runhidden waituntilterminated; RunOnceId: "StopMcpService"
Filename: "{app}\python\python.exe"; Parameters: "-m src.daemon uninstall-service"; \
    WorkingDir: "{app}"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveMcpService"

[Code]
var
  ApiKeyPage: TInputQueryWizardPage;
  WatchFolderPage: TInputDirWizardPage;

{ The service runs as LocalSystem, so it resolves %APPDATA% to the system
  profile rather than this user's. Capturing the real path here, while running
  as the user who launched setup, is the only chance to get it right. }
function GetConfigDir(Param: String): String;
begin
  Result := ExpandConstant('{userappdata}\neuralnexus-mcp');
end;

function GetApiKey(Param: String): String;
begin
  Result := Trim(ApiKeyPage.Values[0]);
end;

function GetWatchFolder(Param: String): String;
begin
  Result := WatchFolderPage.Values[0];
end;

{ Mirrors _default_watch_folder() in src/daemon/setup.py: offer the first
  candidate that exists, including the OneDrive-redirected Documents folder. }
function DefaultWatchFolder(): String;
var
  Candidates: array[0..4] of String;
  Index: Integer;
begin
  Candidates[0] := ExpandConstant('{userdocs}\Health Auto Export\health_metric_data');
  Candidates[1] := ExpandConstant('{%USERPROFILE}\OneDrive\Documents\Health Auto Export\health_metric_data');
  Candidates[2] := ExpandConstant('{userdocs}');
  Candidates[3] := ExpandConstant('{%USERPROFILE}\OneDrive\Documents');
  Candidates[4] := ExpandConstant('{%USERPROFILE}\Downloads');

  for Index := 0 to 4 do
  begin
    if DirExists(Candidates[Index]) then
    begin
      Result := Candidates[Index];
      Exit;
    end;
  end;
  Result := ExpandConstant('{userdocs}');
end;

procedure InitializeWizard();
begin
  ApiKeyPage := CreateInputQueryPage(
    wpSelectDir,
    'NeuralNexus API key',
    'Connect this computer to your avatar.',
    'Paste the API key from your NeuralNexus account settings. ' +
    'It starts with "sk-".');
  ApiKeyPage.Add('API key:', False);

  WatchFolderPage := CreateInputDirPage(
    ApiKeyPage.ID,
    'Folder to share',
    'Choose the folder your avatar may read.',
    'Only this folder and the folders inside it are shared. ' +
    'You can add or remove folders later from the NeuralNexus MCP Manager.',
    False,
    '');
  WatchFolderPage.Add('');
  WatchFolderPage.Values[0] := DefaultWatchFolder();
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  ApiKey: String;
begin
  Result := True;

  if CurPageID = ApiKeyPage.ID then
  begin
    ApiKey := Trim(ApiKeyPage.Values[0]);
    { Same check the terminal prompt makes, so a typo is caught before the
      service is registered rather than at first connection. }
    if Copy(ApiKey, 1, 3) <> 'sk-' then
    begin
      MsgBox('NeuralNexus API keys start with "sk-".' + #13#10#13#10 +
             'Paste the full key from your account settings and try again.',
             mbError, MB_OK);
      Result := False;
    end;
  end
  else if CurPageID = WatchFolderPage.ID then
  begin
    if not DirExists(WatchFolderPage.Values[0]) then
    begin
      MsgBox('That folder does not exist. Choose a folder to share.',
             mbError, MB_OK);
      Result := False;
    end;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  WarningText: String;
begin
  if CurStep = ssPostInstall then
  begin
    WarningText :=
      'NeuralNexus MCP is installed and running.' + #13#10#13#10 +
      'To check on it, share another folder, or read the log, open ' +
      '"NeuralNexus MCP Manager" from the Start menu.' + #13#10#13#10 +
      'If the folder you shared is synced by OneDrive, right-click it in ' +
      'File Explorer and choose "Always keep on this device". Files kept ' +
      'online-only cannot be read by the background service.';
    MsgBox(WarningText, mbInformation, MB_OK);
  end;
end;

{ Offer to remove the user's settings and API key on uninstall. This is the
  GUI equivalent of the --purge flag the shell uninstallers take. }
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  ConfigDir: String;
  LogDir: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    ConfigDir := ExpandConstant('{userappdata}\neuralnexus-mcp');
    LogDir := ExpandConstant('{commonappdata}\NeuralNexus\neuralnexus-mcp');

    if DirExists(ConfigDir) then
    begin
      if MsgBox('Also remove your saved settings and API key?' + #13#10#13#10 +
                ConfigDir,
                mbConfirmation, MB_YESNO) = IDYES then
      begin
        DelTree(ConfigDir, True, True, True);
      end;
    end;

    if DirExists(LogDir) then
      DelTree(LogDir, True, True, True);
  end;
end;
