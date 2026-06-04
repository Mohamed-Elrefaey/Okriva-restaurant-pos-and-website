@echo off
REM ── Build the Flutter Web customer app and let the backend serve it ──────────
REM The backend serves customer_Web\build\web on the same origin as the API,
REM so there are NO CORS issues and it works on any host/port.

echo Building Flutter Web customer app...
echo.

cd /d "D:\QuickServe\pos resturant - only\customer_Web"

REM No SERVER_URL define: the web app uses its own origin (same server as API).
flutter build web --release

if errorlevel 1 (
  echo.
  echo Build FAILED. See errors above.
  pause
  exit /b 1
)

echo.
echo Build complete!
echo The web customer app is served by the backend.
echo   1. Start backend:  cd backend ^&^& npm run dev
echo   2. Open:           http://localhost:5000
echo      (or http://^<this-PC-IP^>:5000 from another device on the LAN)
pause
