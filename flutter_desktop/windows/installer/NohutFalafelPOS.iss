#ifndef ReleaseDir
  #error ReleaseDir is required.
#endif
#ifndef InstallerDir
  #error InstallerDir is required.
#endif
#ifndef SetupVersion
  #error SetupVersion is required.
#endif

#define AppTitle "Nohut Falafel POS"
#define AppExe "nohut_falafel_desktop.exe"
; Keep this ID and the per-user install mode across releases.
#define ProductId "NohutFalafel.POS"
#define UninstallKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\" + ProductId + "_is1"

[Setup]
AppId={#ProductId}
AppName={#AppTitle}
AppPublisher=Nohut Falafel
AppVersion={#SetupVersion}
VersionInfoVersion={#SetupVersion}
DefaultDirName={localappdata}\Programs\Nohut Falafel POS
UsePreviousAppDir=yes
DisableWelcomePage=no
DisableDirPage=auto
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
WizardImageFile=wizard-panel.png
WizardSmallImageFile=wizard-logo.png
OutputDir={#InstallerDir}
OutputBaseFilename=NohutFalafelPOS-Setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"

[Messages]
english.WelcomeLabel1=Welcome to Nohut Falafel POS
english.WelcomeLabel2=This wizard installs or updates the point of sale. It keeps your existing orders and settings. Click Next to continue.
french.WelcomeLabel1=Bienvenue dans Nohut Falafel POS
french.WelcomeLabel2=Cet assistant installe ou met à jour le logiciel de caisse. Vos commandes et vos réglages sont conservés. Cliquez sur Suivant pour continuer.
turkish.WelcomeLabel1=Nohut Falafel POS'a hoş geldiniz
turkish.WelcomeLabel2=Bu sihirbaz kasa uygulamasını kurar veya günceller. Mevcut siparişleriniz ve ayarlarınız korunur. Devam etmek için İleri'ye tıklayın.

[Files]
Source: "{#ReleaseDir}\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ReleaseDir}\build-manifest.json"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\QRPublisher\server.mjs"; DestDir: "{app}\QRPublisher"; Flags: ignoreversion
; Phone apps for the restaurant browser (served by POS at /app/).
Source: "{#ReleaseDir}\web\*"; DestDir: "{app}\web"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; A new release brings a complete browser app build; old files must not stay.
Type: filesandordirs; Name: "{app}\web"
; Older releases started the publisher through PowerShell with
; ExecutionPolicy Bypass (scripts, a Start menu entry and a sign-in shortcut).
; POS now starts Node.js itself, so all of that is removed on upgrade.
Type: files; Name: "{app}\QRPublisher\start-windows.ps1"
Type: files; Name: "{app}\QRPublisher\stop-windows.ps1"
Type: files; Name: "{userprograms}\Nohut QR Publisher Kurulum.lnk"
Type: files; Name: "{userstartup}\Nohut QR Publisher.lnk"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Icons]
Name: "{userdesktop}\{#AppTitle}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon
Name: "{userprograms}\{#AppTitle}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"
Name: "{userprograms}\{#AppTitle} - Uzak Bilgisayar"; Filename: "{app}\{#AppExe}"; Parameters: "--remote"; WorkingDir: "{app}"

[Run]
; Setup runs no scripts. POS starts (or, after an upgrade, replaces) the
; local QR publisher itself when it opens; QR Menü Yönetimi shows any fix.
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppTitle}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: files; Name: "{userstartup}\Nohut QR Publisher.lnk"

[CustomMessages]
english.NewerInstalled=A newer version of Nohut Falafel POS is already installed.
french.NewerInstalled=Une version plus récente de Nohut Falafel POS est déjà installée.
turkish.NewerInstalled=Nohut Falafel POS'un daha yeni bir sürümü zaten kurulu.

[Code]
function InitializeSetup(): Boolean;
var
  InstalledVersion: String;
  Previous, Current: Int64;
begin
  Result := True;
  if RegQueryStringValue(HKCU, '{#UninstallKey}', 'DisplayVersion', InstalledVersion)
    and StrToVersion(InstalledVersion, Previous)
    and StrToVersion('{#SetupVersion}', Current)
    and (ComparePackedVersion(Previous, Current) > 0) then
  begin
    Log('A newer POS version is installed: ' + InstalledVersion);
    if not WizardSilent then
      MsgBox(CustomMessage('NewerInstalled'), mbError, MB_OK);
    Result := False;
  end;
end;

// Uninstall: stop only the publisher POS started (its recorded PID, verified
// via WMI Win32_Process to be node.exe running this installation's qr-publisher
// script — never terminating an unrelated reused PID). Keys and DPAPI vaults stay.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  PidText: AnsiString;
  Pid: Integer;
  Locator, Services, Processes, Proc: Variant;
  CmdLine, ProcName, OwnScript: String;
  I: Integer;
begin
  if CurUninstallStep <> usUninstall then Exit;
  if not LoadStringFromFile(ExpandConstant('{userappdata}\NohutFalafel\QrPublisher\publisher.pid'), PidText) then Exit;
  Pid := StrToIntDef(Trim(String(PidText)), 0);
  if Pid <= 0 then Exit;
  // Only this installation's own script counts: a stale pid file whose number
  // Windows reused for any other Node app (or another install) is left alone.
  OwnScript := Lowercase(ExpandConstant('{app}\QRPublisher\server.mjs'));
  try
    Locator := CreateOleObject('WbemScripting.SWbemLocator');
    Services := Locator.ConnectServer('.', 'root\cimv2');
    Processes := Services.ExecQuery('SELECT ProcessId, Name, CommandLine FROM Win32_Process WHERE ProcessId = ' + IntToStr(Pid));
    for I := 0 to Processes.Count - 1 do
    begin
      Proc := Processes.ItemIndex(I);
      ProcName := Lowercase(String(Proc.Name));
      if VarIsNull(Proc.CommandLine) then Continue;
      CmdLine := Lowercase(String(Proc.CommandLine));
      if (ProcName = 'node.exe') and (Pos(OwnScript, CmdLine) > 0) then
      begin
        Proc.Terminate(0);
      end;
    end;
  except
    // Stale PID or WMI unavailable: fail safely without touching unrelated processes.
  end;
end;
