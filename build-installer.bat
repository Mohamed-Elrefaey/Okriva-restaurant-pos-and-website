@echo off
echo ═══════════════════════════════════════════
echo   QuickServe POS — Build Installer
echo ═══════════════════════════════════════════
echo.

:: Step 1: Build Flutter Release
echo [1/3] Building Flutter app...
cd /d "D:\QuickServe\pos resturant - only\restaurant_system"
call "C:\flutter\src\flutter\bin\flutter.bat" clean
call "C:\flutter\src\flutter\bin\flutter.bat" pub get
call "C:\flutter\src\flutter\bin\flutter.bat" build windows --release

if %ERRORLEVEL% NEQ 0 (
    echo ❌ Flutter build failed!
    pause
    exit /b 1
)

echo ✅ Flutter build complete
echo.

:: Step 2: Build Installer
echo [2/3] Building installer...
mkdir "D:\QuickServe\pos resturant - only\installer\output" 2>nul

"C:\Program Files (x86)\Inno Setup 6\ISCC.exe" "D:\QuickServe\pos resturant - only\installer\quickserve_setup.iss"

if %ERRORLEVEL% NEQ 0 (
    echo ❌ Installer build failed!
    pause
    exit /b 1
)

echo ✅ Installer built
echo.

:: Step 3: Clean up
echo [3/3] Cleaning up...
rmdir /s /q "D:\QuickServe\pos resturant - only\restaurant_system\build\windows\x64\runner\Debug" 2>nul
rmdir /s /q "D:\QuickServe\pos resturant - only\restaurant_system\.dart_tool" 2>nul

echo.
echo ═══════════════════════════════════════════
echo   ✅ DONE!
echo   Installer: installer\output\QuickServe_POS_Setup_v1.0.0.exe
echo ═══════════════════════════════════════════
echo.

:: Open output folder
explorer "D:\QuickServe\pos resturant - only\installer\output"
pause
