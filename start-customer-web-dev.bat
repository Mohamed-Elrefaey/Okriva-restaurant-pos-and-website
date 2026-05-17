@echo off
title QuickServe Customer Web (Dev Mode)
echo ============================================
echo   QuickServe Customer Web - Dev Mode
echo ============================================
echo.
echo Make sure backend is running in another terminal:
echo   cd backend ^&^& npm run dev
echo.
echo Starting Flutter web with HTML renderer...
echo.
cd /d D:\pos resturant\customer_Web
flutter run -d chrome --web-renderer html
pause
