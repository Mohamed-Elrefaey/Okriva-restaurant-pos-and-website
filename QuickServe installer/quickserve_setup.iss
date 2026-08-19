; ═══════════════════════════════════════════════════════
; RestoPOS — Windows Installer Script
; ═══════════════════════════════════════════════════════

#define MyAppName "RestoPOS"
#define MyAppNameAr "RestoPOS"
#define MyAppVersion "1.0.39"
#define MyAppPublisher "Cortex Studio"
#define MyAppURL "https://cortexstudio.com"
#define MyAppExeName "restaurant_system.exe"

; Path to the Flutter release build
#define BuildDir "D:\projectss\QuickServe\pos resturant - only\restaurant_system\build\windows\x64\runner\Release"
#define IconFile "D:\projectss\QuickServe\pos resturant - only\QuickServe installer\installer_icon.ico"

[Setup]
; App identity
AppId={{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}

; Install location
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}

; Output installer file
OutputDir=D:\projectss\QuickServe\pos resturant - only\QuickServe installer\output
; Derived from MyAppVersion — it was hardcoded to 1.0.30, so every later build
; kept overwriting a file named after an older version.
OutputBaseFilename=RestoPOS_Setup_{#MyAppVersion}

; Appearance
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#MyAppExeName}
WizardStyle=modern
WizardSizePercent=120

; Compression
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes

; Privileges
PrivilegesRequired=admin

; Uninstaller
UninstallDisplayName={#MyAppName}
CreateUninstallRegKey=yes

; Architecture — 64-bit only, install to C:\Program Files (not x86)
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

; Misc
DisableProgramGroupPage=yes
DisableWelcomePage=no
ShowLanguageDialog=no

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"

[Tasks]
Name: "desktopicon";  Description: "إنشاء اختصار على سطح المكتب"; GroupDescription: "اختصارات:"
Name: "startmenu";    Description: "إضافة للقائمة ابدأ";           GroupDescription: "اختصارات:"
Name: "autostart";    Description: "تشغيل تلقائي عند بدء Windows"; GroupDescription: "خيارات إضافية:"

[Files]
; Copy ALL files from Flutter release build
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; VC++ 2015-2022 Redistributable — extracted to {tmp}, deleted after install
Source: "D:\projectss\QuickServe\pos resturant - only\QuickServe installer\vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
; Desktop shortcut
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon; IconFilename: "{app}\{#MyAppExeName}"

; Start Menu shortcut
Name: "{group}\{#MyAppName}";           Filename: "{app}\{#MyAppExeName}"; Tasks: startmenu
Name: "{group}\إلغاء تثبيت {#MyAppName}"; Filename: "{uninstallexe}";       Tasks: startmenu

[Registry]
; Auto-start on Windows boot
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
  ValueType: string; ValueName: "{#MyAppName}"; \
  ValueData: """{app}\{#MyAppExeName}"""; \
  Flags: uninsdeletevalue; Tasks: autostart

[Run]
; Install VC++ 2015-2022 Runtime silently — skipped if already present
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; \
  StatusMsg: "تثبيت المكتبات المطلوبة..."; \
  Check: VCRedistNeedsInstall

; Launch app after install
Filename: "{app}\{#MyAppExeName}"; \
  Parameters: "--fresh-login"; \
  Description: "تشغيل {#MyAppName}"; \
  Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Clean up app data on uninstall
Type: filesandordirs; Name: "{localappdata}\{#MyAppName}"

[Code]
function VCRedistNeedsInstall(): Boolean;
var
  Installed: Cardinal;
begin
  // Skip if VC++ 2015-2022 x64 runtime is already installed
  Result := not (
    RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) and
    (Installed = 1)
  );
  if not Result then
    Log('VC++ Redistributable already installed — skipping');
end;

function InitializeSetup(): Boolean;
var
  ResultCode: Integer;
begin
  Exec('taskkill', '/F /IM {#MyAppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;

function InitializeUninstall(): Boolean;
var
  ResultCode: Integer;
begin
  Exec('taskkill', '/F /IM {#MyAppExeName}', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;
