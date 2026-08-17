@echo off
setlocal
REM ── Build the Flutter Web customer app and deploy it into the backend ────────
REM The backend serves backend\web on the same origin as the API, so there are
REM NO CORS issues and it works on any host/port.
REM
REM Paths are derived from this script's own location (%~dp0), so the repo can
REM live anywhere — the previous hardcoded D:\QuickServe\... paths were stale
REM and made this script fail immediately.

set "ROOT=%~dp0"
set "FLUTTER=C:\flutter\src\flutter\bin\flutter.bat"

echo ===============================================
echo   QuickServe - Build ^& Deploy Customer Web
echo ===============================================
echo.

if not exist "%FLUTTER%" (
  echo Flutter not found at "%FLUTTER%".
  echo Edit the FLUTTER variable at the top of this script.
  pause
  exit /b 1
)

echo [1/2] Building Flutter Web...
cd /d "%ROOT%customer_Web" || (echo Cannot find "%ROOT%customer_Web" & pause & exit /b 1)

REM No SERVER_URL define: the web app uses its own origin (same server as API).
call "%FLUTTER%" build web --release

if errorlevel 1 (
  echo.
  echo Build FAILED. See errors above.
  pause
  exit /b 1
)

echo.
echo [2/2] Deploying into backend\web...
REM /MIR mirrors, so files removed from the build are removed from the deploy.
robocopy "%ROOT%customer_Web\build\web" "%ROOT%backend\web" /MIR /NFL /NDL /NJH /NP

REM robocopy uses exit codes 0-7 for success; 8+ is a real failure.
if %ERRORLEVEL% GEQ 8 (
  echo.
  echo Deploy FAILED ^(robocopy exit %ERRORLEVEL%^).
  pause
  exit /b 1
)

echo.
echo ===============================================
echo   DONE!
echo   Deployed to: %ROOT%backend\web
echo.
echo   Run it:  cd backend ^&^& npm run dev
echo   Open:    http://localhost:5000
echo ===============================================
echo.
pause
endlocal
