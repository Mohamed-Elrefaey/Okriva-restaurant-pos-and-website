@echo off
title QuickServe Customer Web
echo ============================================
echo   QuickServe Customer Web - Local Server
echo ============================================
echo.
echo [1/2] Make sure backend is running first:
echo   cd D:\pos resturant\backend
echo   npm run dev
echo.
echo [2/2] Building Customer Web with HTML renderer...
echo.
cd /d D:\pos resturant\customer_Web
call flutter build web --web-renderer html --release
if %errorlevel% neq 0 (
    echo ERROR: Flutter build failed!
    pause
    exit /b 1
)
echo.
echo [3/3] Starting HTTP server for Customer Web...
echo.
set BUILD_DIR=D:\pos resturant\customer_Web\build\web
cd /d "%BUILD_DIR%"
echo Server URL:    http://localhost:8000
echo Access app at: http://localhost:8000/#/qasr-alsham
echo.
echo Press Ctrl+C to stop the server
echo ============================================
python -m http.server 8000
pause
