// Build portable QuickServe Server package
// esbuild bundle + prisma files + portable node.exe → Inno Setup installer

const { execSync, spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const https = require('https');
const http = require('http');

const ROOT        = path.resolve(__dirname, '..');
const BUILD       = path.join(ROOT, 'build');
const OUTPUT_DIR  = path.resolve(ROOT, '..', 'installer', 'output');
const ISS_FILE    = path.resolve(ROOT, '..', 'installer', 'server_setup.iss');

const NODE_VERSION = '18.20.4';
const NODE_URL = `https://nodejs.org/dist/v${NODE_VERSION}/win-x64/node.exe`;

function run(cmd, opts = {}) {
  console.log(`  > ${cmd.slice(0, 120)}`);
  execSync(cmd, { cwd: ROOT, stdio: 'inherit', shell: true, ...opts });
}

function copyDir(src, dest) {
  fs.mkdirSync(dest, { recursive: true });
  for (const entry of fs.readdirSync(src)) {
    const s = path.join(src, entry);
    const d = path.join(dest, entry);
    if (fs.statSync(s).isDirectory()) copyDir(s, d);
    else fs.copyFileSync(s, d);
  }
}

function download(url, dest) {
  return new Promise((resolve, reject) => {
    const file = fs.createWriteStream(dest);
    const proto = url.startsWith('https') ? https : http;
    function get(u) {
      proto.get(u, res => {
        if (res.statusCode === 301 || res.statusCode === 302) {
          return get(res.headers.location);
        }
        if (res.statusCode !== 200) return reject(new Error(`HTTP ${res.statusCode}`));
        res.pipe(file);
        file.on('finish', () => { file.close(resolve); });
      }).on('error', reject);
    }
    get(url);
  });
}

async function main() {
  console.log('\n════════════════════════════════════════');
  console.log('  QuickServe Server — Portable Build');
  console.log('════════════════════════════════════════\n');

  // ── Step 1: Clean build dir ──
  console.log('[1/7] Cleaning build directory...');
  if (fs.existsSync(BUILD)) fs.rmSync(BUILD, { recursive: true, force: true });
  fs.mkdirSync(BUILD, { recursive: true });
  fs.mkdirSync(path.join(BUILD, 'data'), { recursive: true });
  fs.mkdirSync(path.join(BUILD, 'prisma'), { recursive: true });
  fs.mkdirSync(OUTPUT_DIR, { recursive: true });

  // ── Step 2: Bundle with esbuild ──
  console.log('\n[2/7] Bundling with esbuild...');
  const esbuildBin = path.join(ROOT, 'node_modules', '@esbuild', 'win32-x64', 'esbuild.exe');
  run(
    `"${esbuildBin}" src/index.ts` +
    ` --bundle --platform=node --target=node18` +
    ` --outfile=build/server.js --format=cjs --minify` +
    ` --external:@prisma/client --external:.prisma/client` +
    ` --external:prisma --external:bcrypt`
  );

  // ── Step 3: Create startup wrapper ──
  console.log('\n[3/7] Creating startup wrapper...');
  const wrapper = `// QuickServe Server startup wrapper
const path = require('path');
const fs   = require('fs');

// Resolve paths relative to the exe / script location
const baseDir = path.dirname(process.execPath || __filename);

// Set DATABASE_URL pointing to writable data dir
if (!process.env.DATABASE_URL) {
  const dbPath = path.join(baseDir, 'data', 'quickserve.db');
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  process.env.DATABASE_URL = 'file:' + dbPath;
}

// Point Prisma engine at bundled DLL
const enginePath = path.join(baseDir, 'node_modules', '.prisma', 'client', 'query_engine-windows.dll.node');
if (fs.existsSync(enginePath)) {
  process.env.PRISMA_QUERY_ENGINE_LIBRARY = enginePath;
}

// Point Prisma schema
const schemaPath = path.join(baseDir, 'prisma', 'schema.prisma');
if (fs.existsSync(schemaPath)) {
  process.env.PRISMA_SCHEMA_PATH = schemaPath;
}

// Load env defaults if no env vars set
if (!process.env.PORT)            process.env.PORT            = '5000';
if (!process.env.JWT_SECRET)      process.env.JWT_SECRET      = 'quickserve-production-secret';
if (!process.env.NODE_ENV)        process.env.NODE_ENV        = 'production';
if (!process.env.RESTAURANT_NAME) process.env.RESTAURANT_NAME = 'Qasr El Sham';
if (!process.env.RESTAURANT_NAME_AR) process.env.RESTAURANT_NAME_AR = '\\u0642\\u0635\\u0631 \\u0627\\u0644\\u0634\\u0627\\u0645';
if (!process.env.RESTAURANT_SLUG) process.env.RESTAURANT_SLUG = 'qasr-elsham';
if (!process.env.CORS_ORIGIN)     process.env.CORS_ORIGIN     = '*';
if (!process.env.ADMIN_PIN)       process.env.ADMIN_PIN       = '1234';

require('./server');
`;
  fs.writeFileSync(path.join(BUILD, 'startup.js'), wrapper);

  // ── Step 4: Copy Prisma files ──
  console.log('\n[4/7] Copying Prisma engine and client...');

  // schema.prisma
  fs.copyFileSync(
    path.join(ROOT, 'prisma', 'schema.prisma'),
    path.join(BUILD, 'prisma', 'schema.prisma')
  );

  // .prisma/client (contains query_engine-windows.dll.node)
  const prismaClientSrc  = path.join(ROOT, 'node_modules', '.prisma', 'client');
  const prismaClientDest = path.join(BUILD, 'node_modules', '.prisma', 'client');
  copyDir(prismaClientSrc, prismaClientDest);

  // @prisma/client (JS + types)
  const prismaJsSrc  = path.join(ROOT, 'node_modules', '@prisma', 'client');
  const prismaJsDest = path.join(BUILD, 'node_modules', '@prisma', 'client');
  copyDir(prismaJsSrc, prismaJsDest);

  console.log('  Prisma files copied.');

  // ── Step 5: Download portable Node.js ──
  console.log('\n[5/7] Checking portable Node.js...');
  const nodeExe = path.join(BUILD, 'node.exe');
  if (fs.existsSync(nodeExe)) {
    const size = fs.statSync(nodeExe).size;
    console.log(`  node.exe already exists (${(size/1e6).toFixed(1)} MB), skipping download.`);
  } else {
    console.log(`  Downloading Node.js v${NODE_VERSION} portable...`);
    await download(NODE_URL, nodeExe);
    const size = fs.statSync(nodeExe).size;
    console.log(`  Downloaded: ${(size/1e6).toFixed(1)} MB`);
  }

  // ── Step 6: Create launcher scripts ──
  console.log('\n[6/7] Creating launcher scripts...');

  // Visible launcher (with console window — for debugging)
  const launcherBat = `@echo off
cd /d "%~dp0"
set DATABASE_URL=file:./data/quickserve.db
set PORT=5000
set JWT_SECRET=quickserve-production-secret
set NODE_ENV=production
set RESTAURANT_NAME=Qasr El Sham
set RESTAURANT_NAME_AR=قصر الشام
set RESTAURANT_SLUG=qasr-elsham
set CORS_ORIGIN=*
set ADMIN_PIN=1234

echo.
echo ═══════════════════════════════════════════
echo   QuickServe Server v1.0.0
echo   Port: 5000
echo   Database: SQLite
echo ═══════════════════════════════════════════
echo.
echo السيرفر شغال... لا تغلق هذه النافذة
echo.

"%~dp0node.exe" "%~dp0startup.js"
pause
`;
  fs.writeFileSync(path.join(BUILD, 'QuickServe_Server.bat'), launcherBat, { encoding: 'utf8' });

  // Silent launcher (no console window — for auto-start)
  const silentVbs = `Set WshShell = CreateObject("WScript.Shell")
Dim scriptDir
scriptDir = Left(WScript.ScriptFullName, InStrRev(WScript.ScriptFullName, "\\"))
WshShell.Run Chr(34) & scriptDir & "QuickServe_Server.bat" & Chr(34), 0, False
`;
  fs.writeFileSync(path.join(BUILD, 'QuickServe_Server_Silent.vbs'), silentVbs);

  // Stop server script
  const stopBat = `@echo off
taskkill /F /IM node.exe 2>nul
echo.
echo السيرفر تم ايقافه
timeout /t 2 /nobreak >nul
`;
  fs.writeFileSync(path.join(BUILD, 'stop-server.bat'), stopBat, { encoding: 'utf8' });

  // ── Step 7: Build Inno Setup installer ──
  console.log('\n[7/7] Building Inno Setup installer...');
  const iscc = 'C:\\Program Files (x86)\\Inno Setup 6\\ISCC.exe';
  run(`"${iscc}" "${ISS_FILE}"`);

  // ── Report ──
  const exePath = path.join(OUTPUT_DIR, 'QuickServe_Server_Setup_v1.0.0.exe');
  if (fs.existsSync(exePath)) {
    const mb = (fs.statSync(exePath).size / 1e6).toFixed(1);
    console.log('\n════════════════════════════════════════');
    console.log(`  ✅ SUCCESS! Installer: ${mb} MB`);
    console.log(`  ${exePath}`);
    console.log('════════════════════════════════════════\n');
  } else {
    throw new Error('Installer EXE not found after build!');
  }
}

main().catch(err => {
  console.error('\n❌ Build failed:', err.message);
  process.exit(1);
});
