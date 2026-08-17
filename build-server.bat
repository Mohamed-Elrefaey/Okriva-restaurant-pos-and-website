@echo off
setlocal
REM ── QuickServe Server — portable build ──────────────────────────────────────
REM
REM NOTE: this script used to call `node scripts\build-portable.js` and open
REM `installer\output`. Neither exists any more: there is no backend\scripts
REM directory in the repo, and the old top-level `installer\` folder was
REM replaced by `QuickServe installer\`. It failed on every run.
REM
REM Until a portable-server build is restored, this does the part that does
REM work: compile the TypeScript so `npm start` can run from dist\.
REM
REM (backend\package.json also still references the missing scripts\full-reset.js,
REM  scripts\reset-local-cache.js and scripts\build-exe.js — the reset:all,
REM  reset:server, reset:local-cache and build:exe npm scripts are dead too.)

set "ROOT=%~dp0"

echo ===============================================
echo   QuickServe Server - Compile
echo ===============================================
echo.

cd /d "%ROOT%backend" || (echo Cannot find "%ROOT%backend" & pause & exit /b 1)

echo [1/2] Generating Prisma client...
call npx prisma generate --schema=prisma/schema.prisma
if errorlevel 1 (echo Prisma generate failed! & pause & exit /b 1)

echo.
echo [2/2] Compiling TypeScript...
call npm run build
if errorlevel 1 (echo Build failed! & pause & exit /b 1)

echo.
echo ===============================================
echo   DONE!
echo   Output: backend\dist
echo   Run:    cd backend ^&^& npm start
echo ===============================================
echo.
pause
endlocal
