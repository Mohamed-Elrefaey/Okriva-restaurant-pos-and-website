; ═══════════════════════════════════════════════════════
; QuickServe Server — Windows Installer Script
; Portable Node.js + SQLite backend, no install required
; ═══════════════════════════════════════════════════════

#define MyAppName "QuickServe Server"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "Cortex Studio"
#define MyAppURL "https://cortexstudio.com"

#define BuildDir "D:\QuickServe\pos resturant - only\backend\dist"

[Setup]
AppId={{C3D4E5F6-A7B8-9012-CDEF-123456789012}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}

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
Name: "{autodesktop}\{#MyAppName}";           Filename: "{app}\start.bat"; Tasks: desktopicon
Name: "{autodesktop}\إيقاف {#MyAppName}";    Filename: "{app}\stop.bat";  Tasks: desktopicon

Name: "{group}\{#MyAppName}";                 Filename: "{app}\start.bat"; Tasks: startmenu
Name: "{group}\إيقاف {#MyAppName}";          Filename: "{app}\stop.bat";  Tasks: startmenu
Name: "{group}\إلغاء تثبيت {#MyAppName}";   Filename: "{uninstallexe}";  Tasks: startmenu

[Registry]
; Auto-start silently (no console window) via VBS launcher
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; \
  ValueType: string; ValueName: "{#MyAppName}"; \
  ValueData: "wscript.exe ""{app}\start-hidden.vbs"""; \
  Flags: uninsdeletevalue; Tasks: autostart

[Run]
; Open port 5000 in Windows Firewall
Filename: "netsh"; \
  Parameters: "advfirewall firewall add rule name=""QuickServe Server"" dir=in action=allow protocol=TCP localport=5000"; \
  Flags: runhidden; StatusMsg: "فتح المنفذ 5000 في الجدار الناري..."

; Launch server after install
Filename: "wscript.exe"; Parameters: """{app}\start-hidden.vbs"""; \
  Description: "تشغيل {#MyAppName} الآن"; \
  Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "taskkill"; Parameters: "/F /IM node.exe"; Flags: runhidden; RunOnceId: "StopServer"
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
