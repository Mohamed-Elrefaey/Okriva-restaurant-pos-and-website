param(
    [switch]$SkipFlutterBuild,
    [switch]$SkipBackendBuild
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host "╔══════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║       QuickServe — Full Build Pipeline          ║" -ForegroundColor Cyan
Write-Host "║     Flutter Setup.exe + Node.js Backend.exe     ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════╝" -ForegroundColor Cyan

# ── Step 1: Build Flutter Setup.exe ──────────────────────────────────────
Write-Host "`n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" -ForegroundColor Magenta
Write-Host "  STEP 1: Flutter Desktop Setup.exe" -ForegroundColor Magenta
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" -ForegroundColor Magenta

$flutterScript = "$RootDir\restaurant_system\build-setup.ps1"
if (-not $SkipFlutterBuild -and (Test-Path $flutterScript)) {
    & $flutterScript
    if ($LASTEXITCODE -ne 0) { throw "Flutter build failed" }
} elseif ($SkipFlutterBuild) {
    Write-Host "  Skipped (--SkipFlutterBuild)" -ForegroundColor Yellow
} else {
    Write-Host "  WARNING: Flutter script not found at $flutterScript" -ForegroundColor Yellow
}

# ── Step 2: Build Backend.exe ────────────────────────────────────────────
Write-Host "`n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" -ForegroundColor Magenta
Write-Host "  STEP 2: Node.js Backend.exe" -ForegroundColor Magenta
Write-Host "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" -ForegroundColor Magenta

$backendScript = "$RootDir\backend\build-backend.ps1"
if (-not $SkipBackendBuild -and (Test-Path $backendScript)) {
    & $backendScript
    if ($LASTEXITCODE -ne 0) { throw "Backend build failed" }
} elseif ($SkipBackendBuild) {
    Write-Host "  Skipped (--SkipBackendBuild)" -ForegroundColor Yellow
} else {
    Write-Host "  WARNING: Backend script not found at $backendScript" -ForegroundColor Yellow
}

# ── Summary ──────────────────────────────────────────────────────────────
Write-Host "`n╔══════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║              BUILD COMPLETE!                    ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════╝" -ForegroundColor Green

$flutterSetup = Get-ChildItem -Path "$RootDir\restaurant_system\build\windows\x64\installer\Release" -Filter "*.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($flutterSetup) {
    $size = [math]::Round($flutterSetup.Length / 1MB, 2)
    Write-Host "  ✅ RestaurantSetup.exe — ${size} MB" -ForegroundColor Green
    Write-Host "     $($flutterSetup.FullName)" -ForegroundColor Gray
} else {
    Write-Host "  ❌ RestaurantSetup.exe — NOT BUILT" -ForegroundColor Red
}

$backendExe = Get-Item "$RootDir\backend\Backend.exe" -ErrorAction SilentlyContinue
if ($backendExe) {
    $size = [math]::Round($backendExe.Length / 1MB, 2)
    Write-Host "  ✅ Backend.exe — ${size} MB" -ForegroundColor Green
    Write-Host "     $($backendExe.FullName)" -ForegroundColor Gray
} else {
    Write-Host "  ❌ Backend.exe — NOT BUILT" -ForegroundColor Red
}

Write-Host "`nOutput files ready for client delivery!" -ForegroundColor Cyan
