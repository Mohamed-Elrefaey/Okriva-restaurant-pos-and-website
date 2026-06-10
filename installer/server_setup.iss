; ═══════════════════════════════════════════════════════
; QuickServe Server — Windows Installer Script
; Portable Node.js + SQLite backend, no install required
; ═══════════════════════════════════════════════════════

#define MyAppName "QuickServe Server"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "Cortex Studio"
#define MyAppURL "https://cortexstudio.com"
#define MyAppBat "QuickServe_Server.bat"
#define MyAppVbs "QuickServe_Server_Silent.vbs"

#define BuildDir "D:\QuickServe\pos resturant - only\backend\build"

[Setup]
AppId={{B2C3D4E5-F6A7-8901-BCDE-F12345678901}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}

DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}

OutputDir=D:\QuickServe\pos resturant - only\installer\output
OutputBaseFilename=QuickServe_Server_Setup_v{#MyAppVersion}

WizardStyle=modern
WizardSizePercent=120
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes

PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible

DisableProgramGroupPage=yes
DisableWelcomePage=no
ShowLanguageDialog=no

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; GroupDescription: "اختصارات:"
Name: "startmenu";   Description: "إضافة للقائمة ابدأ";           GroupDescription: "اختصارات:"
Name: "autostart";   Description: "تشغيل السيرفر تلقائياً مع Windows (بدون نافذة)"; GroupDescription: "خيارات إضافية:"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autodesktop}\{#MyAppName}";            Filename: "{app}\{#MyAppBat}"; Tasks: desktopicon
Name: "{autodesktop}\إيقاف {#MyAppName}";     Filename: "{app}\stop-server.bat"; Tasks: desktopicon

Name: "{group}\{#MyAppName}";                  Filename: "{app}\{#MyAppBat}"; Tasks: startmenu
Name: "{group}\إيقاف {#MyAppName}";           Filename: "{app}\stop-server.bat"; Tasks: startmenu
Name: "{group}\إلغاء تثبيت {#MyAppName}";    Filename: "{uninstallexe}"; Tasks: startmenu

[Registry]
; Auto-start silently (no console window) using VBS launcher
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
  ValueType: string; ValueName: "{#MyAppName}"; \
  ValueData: "wscript.exe ""{app}\{#MyAppVbs}"""; \
  Flags: uninsdeletevalue; Tasks: autostart

[Run]
; Open port 5000 in Windows Firewall
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""QuickServe Server"" dir=in action=allow protocol=TCP localport=5000"; \
  Flags: runhidden; StatusMsg: "فتح المنفذ 5000 في الجدار الناري..."

; Launch server after install
Filename: "wscript.exe"; Parameters: """{app}\{#MyAppVbs}"""; \
  Description: "تشغيل {#MyAppName}"; \
  Flags: nowait postinstall skipifsilent

[UninstallRun]
; Stop server before uninstall
Filename: "taskkill"; Parameters: "/F /IM node.exe"; Flags: runhidden; RunOnceId: "StopServer"

; Remove firewall rule
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""QuickServe Server"""; Flags: runhidden; RunOnceId: "RemoveFirewall"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\data"

[Code]
function InitializeSetup(): Boolean;
var
  ResultCode: Integer;
begin
  Exec('taskkill', '/F /IM node.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;

function InitializeUninstall(): Boolean;
var
  ResultCode: Integer;
begin
  Exec('taskkill', '/F /IM node.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;
