# Claude Code Rules

## Working Directory
ALL edits must be inside: D:\pos resturant\restaurant_system\lib\

## Forbidden
- Never create or edit files inside .claude\
- Never create temp files or copies
- Always edit the original source file directly
- Never edit .claude\worktrees\* (these are isolated agent worktrees, not the live project)

## Before every edit
Confirm file path starts with:
D:\pos resturant\restaurant_system\lib\

## Flutter PATH
Flutter is installed at: `C:\flutter\src\flutter\bin\flutter.bat`
It is added to both User and Machine system PATH — `flutter` works from any new CMD/PowerShell window.

If `flutter` is not found in a PowerShell tool session, refresh PATH first:
```powershell
$env:PATH = [System.Environment]::GetEnvironmentVariable("PATH","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("PATH","User")
flutter --version
```

## Build & Test
After editing receipt/print code, always rebuild:
```powershell
Set-Location "D:\QuickServe\pos resturant - only\restaurant_system"
flutter build windows --release
```
Hot reload does NOT apply to a compiled .exe — a full rebuild is required.

## Key Files
- Print receipts: lib/services/print_service.dart
- POS provider:   lib/providers/pos_provider.dart
- Main layout:    lib/main.dart
- Shared models:  ..\shared\lib\models\
- Shared providers: ..\shared\lib\providers\
