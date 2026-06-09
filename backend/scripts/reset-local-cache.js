const fs = require('fs');
const path = require('path');
const os = require('os');

console.log('━'.repeat(50));
console.log('  🗑️  LOCAL POS CACHE RESET');
console.log('━'.repeat(50));

const platform = process.platform;
let dbDir;
if (platform === 'win32') {
  dbDir = path.join(os.homedir(), 'AppData', 'Roaming', 'com.example.restaurant_system');
} else if (platform === 'darwin') {
  dbDir = path.join(os.homedir(), 'Library', 'Application Support', 'com.example.restaurant_system');
} else {
  dbDir = path.join(os.homedir(), '.local', 'share', 'com.example.restaurant_system');
}

let deletedAny = false;
if (fs.existsSync(dbDir)) {
  const entries = fs.readdirSync(dbDir);
  for (const entry of entries) {
    const fullPath = path.join(dbDir, entry);
    try {
      fs.rmSync(fullPath, { recursive: true, force: true });
      console.log(`  ✅ Deleted: ${fullPath}`);
      deletedAny = true;
    } catch (err) {
      console.log(`  ⚠️  Could not delete ${fullPath}: ${err.message}`);
    }
  }
}

// Also check common alternative Flutter data directories
const altDirs = [
  path.join(os.homedir(), 'AppData', 'Local', 'com.example.restaurant_system'),
  path.join(os.homedir(), 'AppData', 'Roaming', 'quickserve'),
];

for (const dir of altDirs) {
  if (fs.existsSync(dir)) {
    for (const entry of fs.readdirSync(dir)) {
      if (entry.endsWith('.db') || entry.endsWith('.sqlite') || entry.endsWith('.json')) {
        const fullPath = path.join(dir, entry);
        try {
          fs.unlinkSync(fullPath);
          console.log(`  ✅ Deleted: ${fullPath}`);
          deletedAny = true;
        } catch (err) {
          console.log(`  ⚠️  Could not delete ${fullPath}: ${err.message}`);
        }
      }
    }
  }
}

if (!deletedAny) {
  console.log('  ℹ️  No local POS cache found.');
  console.log(`     Looked in: ${dbDir}`);
}

console.log('━'.repeat(50));
console.log('  ✅  LOCAL POS CACHE RESET COMPLETE');
console.log('━'.repeat(50));
