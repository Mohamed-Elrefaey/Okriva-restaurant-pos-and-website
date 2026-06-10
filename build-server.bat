@echo off
echo ═══════════════════════════════════════════
echo   QuickServe Server — Build Installer
echo ═══════════════════════════════════════════
echo.

cd /d "D:\QuickServe\pos resturant - only\backend"

node scripts\build-portable.js

if %ERRORLEVEL% NEQ 0 (
    echo.
    echo ❌ Build failed!
    pause
    exit /b 1
)

echo.
echo ═══════════════════════════════════════════
echo   ✅ DONE!
echo   Installer: installer\output\QuickServe_Server_Setup_v1.0.0.exe
echo ═══════════════════════════════════════════
echo.

explorer "D:\QuickServe\pos resturant - only\installer\output"
pause
