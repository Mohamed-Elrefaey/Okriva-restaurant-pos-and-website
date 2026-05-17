#!/usr/bin/env bash
# reset_all.sh — Full database reset + reseed for قصر الشام
# Run from the repo root:  bash backend/scripts/reset_all.sh
# On Windows, run inside Git Bash or WSL.

set -e
BACKEND="$(cd "$(dirname "$0")/.." && pwd)"
cd "$BACKEND"

echo ""
echo "════════════════════════════════════════════════"
echo "  QuickServe — Full Reset & Reseed"
echo "  $(date '+%Y-%m-%d %H:%M:%S')"
echo "════════════════════════════════════════════════"
echo ""

# ── 1. Kill any running backend process on port 4000 ──────────────────────
echo "⏹  Stopping any process on port 4000..."
if command -v lsof &>/dev/null; then
  lsof -ti:4000 | xargs -r kill -9 2>/dev/null && echo "   Killed." || echo "   Nothing running."
else
  echo "   (lsof not available — skip port kill)"
fi

# ── 2. Delete SQLite database files ───────────────────────────────────────
echo ""
echo "🗑️   Deleting database files..."
rm -f prisma/dev.db prisma/dev.db-journal prisma/dev.db-shm prisma/dev.db-wal
echo "   Done."

# ── 3. Delete local POS offline databases (Windows AppData) ───────────────
echo ""
echo "🗑️   Deleting local POS databases..."
APPDATA_PATH="$USERPROFILE/AppData/Local"
for pattern in \
  "quickserve_offline.db" \
  "quickserve_local.db" \
  "quickserve_branch_*.db" \
  "quickserve*.db-journal" \
  "quickserve*.db-shm" \
  "quickserve*.db-wal"
do
  found=$(find "$APPDATA_PATH" -name "$pattern" 2>/dev/null || true)
  if [ -n "$found" ]; then
    echo "$found" | xargs rm -f
    echo "   Removed: $pattern"
  fi
done

# Also check Flutter/Dart default paths
for path in \
  "$HOME/.local/share/quickserve" \
  "$HOME/Library/Application Support/quickserve"
do
  if [ -d "$path" ]; then
    rm -f "$path"/*.db "$path"/*.db-journal "$path"/*.db-shm "$path"/*.db-wal
    echo "   Cleaned: $path"
  fi
done
echo "   Done."

# ── 4. Prisma: push schema (force-reset) ──────────────────────────────────
echo ""
echo "📐  Pushing fresh Prisma schema..."
npx prisma db push --force-reset --skip-generate
echo "   Done."

# ── 5. Prisma: generate client ────────────────────────────────────────────
echo ""
echo "⚙️   Generating Prisma client..."
npx prisma generate
echo "   Done."

# ── 6. Seed ───────────────────────────────────────────────────────────────
echo ""
echo "🌱  Seeding database..."
npx ts-node --transpile-only prisma/seed.ts

# ── 7. Quick SQL verification ─────────────────────────────────────────────
echo ""
echo "🔍  Quick isolation check..."
npx ts-node --transpile-only - <<'EOF'
import { PrismaClient } from '@prisma/client';
const p = new PrismaClient();
async function check() {
  const branches    = await p.branch.count();
  const categories  = await p.category.groupBy({ by: ['branchId'], _count: true });
  const products    = await p.product.groupBy({ by: ['branchId'], _count: true });
  const areas       = await p.area.groupBy({ by: ['branchId'], _count: true });
  const customers   = await p.customer.groupBy({ by: ['branchId'], _count: true });
  const orders      = await p.order.groupBy({ by: ['branchId'], _count: true });
  const drivers     = await p.driver.groupBy({ by: ['branchId'], _count: true });
  const extras      = await p.globalExtra.groupBy({ by: ['branchId'], _count: true });
  const users       = await p.user.findMany({ select: { name: true, role: true, pin: true, branch: { select: { slug: true } } } });

  console.log('\n══════════════════════════════════════════════════════════');
  console.log('  ISOLATION VERIFICATION REPORT');
  console.log('══════════════════════════════════════════════════════════');
  console.log(`  Branches:    ${branches}`);
  console.log(`  Categories:  per branch → ${categories.map(r => r._count).join(' | ')}`);
  console.log(`  Products:    per branch → ${products.map(r => r._count).join(' | ')}`);
  console.log(`  Areas:       per branch → ${areas.map(r => r._count).join(' | ')}`);
  console.log(`  Customers:   per branch → ${customers.map(r => r._count).join(' | ')}`);
  console.log(`  Orders:      per branch → ${orders.map(r => r._count).join(' | ')}`);
  console.log(`  Drivers:     per branch → ${drivers.map(r => r._count).join(' | ')}`);
  console.log(`  Extras:      per branch → ${extras.map(r => r._count).join(' | ')}`);
  console.log('\n  Users:');
  users.forEach(u => console.log(`    ${u.pin}  ${u.role.padEnd(8)} ${u.name}  [${u.branch?.slug ?? '—'}]`));

  const missingBranch = [
    ...await p.category.findMany({ where: { branchId: undefined as any } }),
    ...await p.product.findMany({ where: { branchId: undefined as any } }),
  ];
  if (missingBranch.length === 0) {
    console.log('\n  ✅ No entities without branchId — isolation OK');
  } else {
    console.log(`\n  ❌ ${missingBranch.length} entity(ies) missing branchId!`);
  }
  console.log('══════════════════════════════════════════════════════════\n');
}
check().finally(() => p.$disconnect());
EOF

echo ""
echo "🎉  Reset complete. Backend database is fresh."
echo "    Run 'npm run dev' from backend/ to start the server."
echo ""
