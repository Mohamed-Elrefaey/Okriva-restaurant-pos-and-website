@echo off
setlocal
REM ── Build the Windows POS release and compile the installer ─────────────────
REM Paths derive from this script's own location (%~dp0) so the repo can move.

set "ROOT=%~dp0"
set "FLUTTER=C:\flutter\src\flutter\bin\flutter.bat"
set "ISCC=C:\Program Files (x86)\Inno Setup 6\ISCC.exe"

echo ===============================================
echo   RestoPOS - Build Installer
echo ===============================================
echo.

if not exist "%FLUTTER%" (echo Flutter not found at "%FLUTTER%". & pause & exit /b 1)
if not exist "%ISCC%"    (echo Inno Setup not found at "%ISCC%". & pause & exit /b 1)

:: Step 1: Build Flutter Release
echo [1/3] Building Flutter app...
cd /d "%ROOT%restaurant_system" || (echo Cannot find "%ROOT%restaurant_system" & pause & exit /b 1)

REM Remove the CMake cache rather than running a full `flutter clean`: the cache
REM pins the Visual Studio install path, so it breaks whenever VS is moved or
REM reinstalled, and clearing just this is far faster than a clean rebuild.
if exist "build\windows" rmdir /s /q "build\windows"

call "%FLUTTER%" pub get
call "%FLUTTER%" build windows --release

if errorlevel 1 (
    echo Flutter build failed!
    pause
    exit /b 1
)

echo Flutter build complete
echo.

:: Step 2: Build Installer
echo [2/3] Building installer...
mkdir "%ROOT%QuickServe installer\output" 2>nul

"%ISCC%" "%ROOT%QuickServe installer\quickserve_setup.iss"

if errorlevel 1 (
    echo Installer build failed!
    pause
    exit /b 1
)

echo Installer built
echo.

:: Step 3: Clean up
echo [3/3] Cleaning up...
rmdir /s /q "%ROOT%restaurant_system\build\windows\x64\runner\Debug" 2>nul

echo.
echo ===============================================
echo   DONE!
echo   Installer: QuickServe installer\output\RestoPOS_Setup.exe
echo ===============================================
echo.
pause
endlocal
