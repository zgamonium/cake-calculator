; Inno Setup 6 — установщик «Калькулятора тортов» (per-user, без прав администратора).
; Сборка: ISCC.exe installer\CakeCalculator.iss
; Проверка: CakeCalculator-Setup-1.0.0.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART

#define AppName "Калькулятор тортов"
#define AppShortName "CakeCalculator"
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppPublisher "CakeCalculator"
#define AppExeName "CakeCalculator.exe"
#define AppId "{{7C3A61B2-9B4E-4F2A-9E51-5F1C2A7D8E10}"

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL=https://github.com/zgamonium/cake-calculator
AppSupportURL=https://github.com/zgamonium/cake-calculator/issues
DefaultDirName={localappdata}\Programs\{#AppShortName}
DisableProgramGroupPage=yes
DefaultGroupName={#AppName}
; установка только для текущего пользователя, UAC не требуется
PrivilegesRequired=lowest
UsePreviousPrivileges=no
; x64-приложение
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; только Windows 10/11 (WebView2 Runtime)
MinVersion=10.0.17763
OutputDir=..\artifacts
OutputBaseFilename=CakeCalculator-Setup-{#AppVersion}
SetupIconFile=..\src\assets\icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
UninstallDisplaySize=67000000
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes
WizardStyle=modern
ShowLanguageDialog=auto
CloseApplications=yes
RestartApplications=no
AllowNoIcons=yes
DiskSpanning=no
SignedUninstaller=no
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName={#AppName}
VersionInfoDescription=Установщик {#AppName}
VersionInfoCompany={#AppPublisher}
VersionInfoCopyright=© 2026 {#AppPublisher}

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\artifacts\CakeCalculator-{#AppVersion}-win-x64\CakeCalculator.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion isreadme skipifsourcedoesntexist
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent unchecked

[UninstallDelete]
; данные приложения (кэш WebView2 в %LOCALAPPDATA%, геометрия окна в %APPDATA%)
Type: filesandordirs; Name: "{localappdata}\{#AppShortName}"
Type: filesandordirs; Name: "{userappdata}\{#AppShortName}"

[Code]
const
  WebView2ClientKey = 'Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';

function GetWebView2Version(): string;
var
  Version: string;
begin
  Result := '';
  if RegQueryStringValue(HKCU, WebView2ClientKey, 'pv', Version) and (Version <> '') then
    Result := Version
  else if RegQueryStringValue(HKLM, WebView2ClientKey, 'pv', Version) and (Version <> '') then
    Result := Version
  else if RegQueryStringValue(HKLM32, WebView2ClientKey, 'pv', Version) and (Version <> '') then
    Result := Version;
end;

function InitializeSetup(): Boolean;
var
  Version: string;
  Answer: Integer;
begin
  Result := True;
  Version := GetWebView2Version();
  if Version <> '' then
    Exit;

  Answer := MsgBox(
    'Не найден компонент «Microsoft Edge WebView2 Runtime», без которого приложение не запустится.' + #13#10#13#10 +
    'Установщик можно продолжить — приложение будет установлено, но до установки WebView2 Runtime ' +
    'оно покажет сообщение с ссылкой на загрузку.' + #13#10#13#10 +
    'Скачать WebView2 Runtime (Evergreen Standalone Installer, x64):' + #13#10 +
    'https://go.microsoft.com/fwlink/p/?LinkId=2124703' + #13#10#13#10 +
    'Продолжить установку?',
    mbConfirmation, MB_YESNO);
  Result := (Answer = IDYES);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssDone then
  begin
    if GetWebView2Version() = '' then
      MsgBox('Не забудьте установить Microsoft Edge WebView2 Runtime — иначе приложение не запустится.' + #13#10 +
        'https://go.microsoft.com/fwlink/p/?LinkId=2124703', mbInformation, MB_OK);
  end;
end;
