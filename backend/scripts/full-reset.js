const { execSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const os = require('os');

console.log('');
console.log('█'.repeat(55));
console.log('  🗑️  FULL SYSTEM RESET — QuickServe POS');
console.log('█'.repeat(55));
console.log('');

// ── Step 1: Delete server SQLite database ──────────────────────────────
console.log('📡  Step 1/3: Deleting server database file...');
console.log('─'.repeat(50));

const envPath = path.join(__dirname, '..', '.env');
const envContent = fs.readFileSync(envPath, 'utf-8');
const urlMatch = envContent.match(/^DATABASE_URL\s*=\s*["']?(.+?)["']?\s*$/m);
const rawUrl = urlMatch ? urlMatch[1] : 'file:./dev.db';
const dbRelative = rawUrl.replace(/^file:/, '').replace(/^["']|["']$/g, '');

// Prisma resolves relative file: paths from the prisma/ directory
const dbPath = path.resolve(__dirname, '..', 'prisma', dbRelative);

let deletedAny = false;
for (const suffix of ['', '-wal', '-shm']) {
  const p = dbPath + suffix;
  if (fs.existsSync(p)) {
    fs.unlinkSync(p);
    console.log(`  ✅ Deleted: ${path.relative(path.join(__dirname, '..'), p)}`);
    deletedAny = true;
  }
}
if (!deletedAny) {
  console.log('  ℹ️  No database file found.');
  console.log(`     Looked for: ${dbPath}`);
}
console.log('');

// ── Step 2: Recreate schema via Prisma db push ─────────────────────────
console.log('📡  Step 2/3: Recreating database schema...');
console.log('─'.repeat(50));

try {
  execSync('npx prisma db push --accept-data-loss --skip-generate', {
    cwd: path.join(__dirname, '..'),
    stdio: 'inherit',
    env: { ...process.env },
  });
  console.log('  ✅ Schema created');
  console.log('');
} catch (err) {
  console.error('❌ Schema creation failed:', err.message);
  process.exit(1);
}

// ── Step 3: Delete local POS cache ─────────────────────────────────────
console.log('💻  Step 3/3: Resetting local POS cache...');
console.log('─'.repeat(50));

const platform = process.platform;
let dbDir;
if (platform === 'win32') {
  dbDir = path.join(os.homedir(), 'AppData', 'Roaming', 'com.example.restaurant_system');
} else if (platform === 'darwin') {
  dbDir = path.join(os.homedir(), 'Library', 'Application Support', 'com.example.restaurant_system');
} else {
  dbDir = path.join(os.homedir(), '.local', 'share', 'com.example.restaurant_system');
}

if (fs.existsSync(dbDir)) {
  const entries = fs.readdirSync(dbDir);
  for (const entry of entries) {
    const fullPath = path.join(dbDir, entry);
    try {
      fs.rmSync(fullPath, { recursive: true, force: true });
      console.log(`  ✅ Cleared: ${fullPath}`);
    } catch (err) {
      console.log(`  ⚠️  Could not clear ${fullPath}: ${err.message}`);
    }
  }
} else {
  console.log('  ℹ️  No local POS cache found.');
}

// ── Summary ─────────────────────────────────────────────────────────────
console.log('');
console.log('█'.repeat(55));
console.log('  🎉  FULL SYSTEM RESET COMPLETE!');
console.log('█'.repeat(55));
console.log('');
console.log('  System now has:');
console.log('    • 0 users      • 0 orders');
console.log('    • 0 products   • 0 categories');
console.log('    • 0 customers  • 0 areas');
console.log('    • 0 drivers    • 0 shifts');
console.log('    • 0 offers     • 0 slides');
console.log('    • 0 printers');
console.log('');
  console.log('  No default data — system starts completely empty.');
console.log('');
console.log('  Next steps:');
console.log('    1. Restart backend:  npm run dev');
console.log('    2. Restart POS:      flutter run -d windows');
console.log('    3. First launch  →  setup screen');
console.log('    4. Create first user (DEVELOPER)');
console.log('');
console.log('█'.repeat(55));
console.log('');
