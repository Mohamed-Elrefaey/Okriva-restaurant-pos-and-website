#Requires -Version 5.1
<#
.SYNOPSIS
  Full database reset + reseed for QuickServe / قصر الشام.

.DESCRIPTION
  Run from the repo root:
    powershell -ExecutionPolicy Bypass -File backend\scripts\Reset-All.ps1

  What it does:
    1. Kills any process on port 4000
    2. Deletes dev.db and journal files
    3. Deletes local Flutter/Dart POS databases
    4. Runs prisma db push --force-reset
    5. Runs prisma generate
    6. Runs the seed (prisma/seed.ts)
    7. Prints isolation summary
#>

$ErrorActionPreference = 'Stop'
$BACKEND = Split-Path $PSScriptRoot -Parent
Set-Location $BACKEND

function Header($msg) { Write-Host "`n$msg" -ForegroundColor Cyan }
function Ok($msg)     { Write-Host "  ✅ $msg" -ForegroundColor Green }
function Warn($msg)   { Write-Host "  ⚠️  $msg" -ForegroundColor Yellow }
function Fail($msg)   { Write-Host "  ❌ $msg" -ForegroundColor Red }

Write-Host ""
Write-Host "════════════════════════════════════════════════" -ForegroundColor Magenta
Write-Host "  QuickServe — Full Reset & Reseed" -ForegroundColor Magenta
Write-Host "  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Magenta
Write-Host "════════════════════════════════════════════════" -ForegroundColor Magenta

# ── 1. Kill anything on port 4000 ─────────────────────────────────────────
Header "⏹  Stopping any process on port 4000..."
$conn = Get-NetTCPConnection -LocalPort 4000 -ErrorAction SilentlyContinue
if ($conn) {
    $conn | ForEach-Object {
        $proc = Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue
        if ($proc) {
            Stop-Process -Id $proc.Id -Force
            Ok "Killed PID $($proc.Id) ($($proc.ProcessName))"
        }
    }
} else {
    Warn "Nothing running on port 4000"
}

# ── 2. Delete SQLite files ─────────────────────────────────────────────────
Header "🗑️   Deleting backend database files..."
@('prisma\dev.db','prisma\dev.db-journal','prisma\dev.db-shm','prisma\dev.db-wal') | ForEach-Object {
    $p = Join-Path $BACKEND $_
    if (Test-Path $p) { Remove-Item $p -Force; Ok "Deleted $_" }
}

# ── 3. Delete local POS databases ─────────────────────────────────────────
Header "🗑️   Deleting local POS databases..."
$searchRoots = @(
    "$env:LOCALAPPDATA",
    "$env:APPDATA",
    "$env:USERPROFILE\AppData\Roaming\com.quickserve",
    "$env:USERPROFILE\.local\share\quickserve"
)
$patterns = @('quickserve_offline.db','quickserve_local.db','quickserve_branch_*.db',
              'quickserve*.db-journal','quickserve*.db-shm','quickserve*.db-wal')
foreach ($root in $searchRoots) {
    if (-not (Test-Path $root)) { continue }
    foreach ($pat in $patterns) {
        Get-ChildItem -Path $root -Filter $pat -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item $_.FullName -Force
            Ok "Deleted $($_.FullName)"
        }
    }
}

# ── 4. Prisma: force-reset schema ─────────────────────────────────────────
Header "📐  Pushing fresh Prisma schema (force-reset)..."
& npx prisma db push --force-reset --skip-generate
if ($LASTEXITCODE -ne 0) { Fail "prisma db push failed"; exit 1 }
Ok "Schema pushed"

# ── 5. Prisma: generate client ────────────────────────────────────────────
Header "⚙️   Generating Prisma client..."
& npx prisma generate
if ($LASTEXITCODE -ne 0) { Fail "prisma generate failed"; exit 1 }
Ok "Client generated"

# ── 6. Seed ───────────────────────────────────────────────────────────────
Header "🌱  Seeding database..."
& npx ts-node --transpile-only prisma\seed.ts
if ($LASTEXITCODE -ne 0) { Fail "Seed failed"; exit 1 }

# ── 7. Done ───────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "════════════════════════════════════════════════" -ForegroundColor Magenta
Write-Host "  🎉  Reset complete!  Fresh database ready." -ForegroundColor Green
Write-Host ""
Write-Host "  Next steps:" -ForegroundColor White
Write-Host "    cd backend && npm run dev      # start backend" -ForegroundColor Gray
Write-Host "    npx prisma studio              # browse data" -ForegroundColor Gray
Write-Host "════════════════════════════════════════════════" -ForegroundColor Magenta
Write-Host ""
