import dotenv from 'dotenv';
dotenv.config();

import http from 'http';
import fs   from 'fs';
import path from 'path';
import { Server as IOServer } from 'socket.io';

import { buildApp }    from './server';
import { setupSocket }       from './socket';
import { slidesUploadsDir } from './config/uploadPaths';
import { prisma } from './db';

const PORT = Number(process.env.PORT) || 3000;
const socketCorsOrigins = (process.env.CORS_ORIGIN ?? '')
  .split(',')
  .map((origin) => origin.trim())
  .filter((origin) => origin.length > 0 && origin !== '*');

const app    = buildApp();
const server = http.createServer(app);
const io     = new IOServer(server, {
  cors: {
    origin: socketCorsOrigins.length > 0 ? socketCorsOrigins : false,
    credentials: true,
  },
  pingTimeout:  60000,
  pingInterval: 25000,
});
setupSocket(io);


/** Ensure all tables and columns exist — runs idempotent DDL.
 *  Covers new installs and DB schema upgrades for portable deployments. */
async function ensureSchema(): Promise<void> {
  try {
    // ProductSize table — added in migration add_product_sizes
    await prisma.$executeRawUnsafe(`
      CREATE TABLE IF NOT EXISTS "ProductSize" (
        "id"          TEXT NOT NULL PRIMARY KEY,
        "productId"   TEXT NOT NULL,
        "name"        TEXT NOT NULL,
        "nameAr"      TEXT NOT NULL,
        "price"       REAL NOT NULL,
        "sku"         TEXT,
        "cost"        REAL NOT NULL DEFAULT 0,
        "prepTime"    INTEGER NOT NULL DEFAULT 15,
        "isAvailable" BOOLEAN NOT NULL DEFAULT 1,
        "showOnWeb"   BOOLEAN NOT NULL DEFAULT 1,
        CONSTRAINT "ProductSize_productId_fkey"
          FOREIGN KEY ("productId") REFERENCES "Product" ("id") ON DELETE CASCADE ON UPDATE CASCADE
      )
    `);
    await prisma.$executeRawUnsafe(
      `CREATE INDEX IF NOT EXISTS "ProductSize_productId_idx" ON "ProductSize"("productId")`
    );

    // Product table — add missing columns for existing installs (SQLite ALTER TABLE ADD COLUMN is idempotent-safe via try/catch)
    const productColumns: [string, string][] = [
      ['description', 'TEXT'],
      ['imageUrl',    'TEXT'],
      ['type',        "TEXT NOT NULL DEFAULT 'FIXED'"],
      ['cost',        'REAL NOT NULL DEFAULT 0'],
      ['prepTime',    'INTEGER NOT NULL DEFAULT 15'],
    ];
    for (const [col, colDef] of productColumns) {
      try {
        await prisma.$executeRawUnsafe(`ALTER TABLE "Product" ADD COLUMN "${col}" ${colDef}`);
      } catch (_) { /* column already exists */ }
    }

    // ProductSize — add cost column for existing installs
    try {
      await prisma.$executeRawUnsafe(`ALTER TABLE "ProductSize" ADD COLUMN "cost" REAL NOT NULL DEFAULT 0`);
    } catch (_) { /* already exists */ }

    // Category — add displayOrder column for existing installs
    try {
      await prisma.$executeRawUnsafe(`ALTER TABLE "Category" ADD COLUMN "displayOrder" INTEGER NOT NULL DEFAULT 0`);
    } catch (_) { /* already exists */ }
    try {
      await prisma.$executeRawUnsafe(`ALTER TABLE "Category" ADD COLUMN "imageUrl" TEXT`);
    } catch (_) { /* already exists */ }

    // showOnWeb — web-only visibility, independent of isActive (POS) and isAvailable (stock).
    // Defaults to 1 so existing rows stay visible on the customer site after upgrading.
    for (const table of ['Category', 'Product', 'ProductSize', 'GlobalExtra']) {
      try {
        await prisma.$executeRawUnsafe(
          `ALTER TABLE "${table}" ADD COLUMN "showOnWeb" BOOLEAN NOT NULL DEFAULT 1`
        );
      } catch (_) { /* already exists */ }
    }

    for (const [col, colDef] of [
      ['announcementEnabled', 'BOOLEAN NOT NULL DEFAULT 0'],
      ['announcementText', 'TEXT'],
      ['announcementDirection', 'TEXT NOT NULL DEFAULT \'rtl\''],
    ] as const) {
      try {
        await prisma.$executeRawUnsafe(`ALTER TABLE "Restaurant" ADD COLUMN "${col}" ${colDef}`);
      } catch (_) { /* already exists */ }
    }

    // Area delivery settings. These shipped as a Prisma migration only, and on
    // any deployment where `migrate deploy` doesn't run — the packaged .exe, or
    // a database that drifted — the columns were simply absent while the Prisma
    // schema still declared them. Every "add a delivery area" then failed at
    // runtime, which also left the cashier with an empty area list.
    for (const [col, colDef] of [
      ['minOrder', 'REAL NOT NULL DEFAULT 0'],
      ['estimatedTime', 'INTEGER NOT NULL DEFAULT 30'],
      ['isActive', 'BOOLEAN NOT NULL DEFAULT 1'],
    ] as const) {
      try {
        await prisma.$executeRawUnsafe(`ALTER TABLE "Area" ADD COLUMN "${col}" ${colDef}`);
      } catch (_) { /* already exists */ }
    }

    console.log('✅ Schema check complete');
  } catch (e: any) {
    console.warn('⚠️  Schema ensure failed (non-fatal):', e.message);
  }
}

/**
 * One-time migration: before the `trust proxy` fix, uploaded image URLs were
 * stored with http:// instead of https:// (Railway's proxy terminates TLS
 * and forwards plain HTTP internally, and req.protocol wasn't told to trust
 * X-Forwarded-Proto). Any such URL is now blocked by the CSP connect-src
 * directive and flagged as mixed content — rewrite them to https:// in
 * place. Idempotent (WHERE clause only matches remaining http:// rows).
 */
async function fixInsecureImageUrls(): Promise<void> {
  try {
    const tables: Array<[string, string]> = [
      ['Restaurant', 'logoUrl'],
      ['Product', 'imageUrl'],
      ['Slide', 'imageUrl'],
      ['Offer', 'imageUrl'],
    ];
    for (const [table, column] of tables) {
      const result: unknown = await prisma.$executeRawUnsafe(
        `UPDATE "${table}" SET "${column}" = REPLACE("${column}", 'http://', 'https://') ` +
        `WHERE "${column}" LIKE 'http://%'`,
      );
      if (typeof result === 'number' && result > 0) {
        console.log(`✅ Fixed ${result} insecure http:// URL(s) in ${table}.${column}`);
      }
    }
  } catch (e: any) {
    console.warn('⚠️  fixInsecureImageUrls failed (non-fatal):', e.message);
  }
}

/**
 * One-time migration: Slide.imageUrl used to store the raw image as a base64
 * string directly in the JSON response (5 MB+ payloads, heavy client-side
 * base64/JSON decode on every menu load). Convert any leftover base64 slides
 * to real files under uploads/slides/ and rewrite the column to a URL, same
 * as how product/offer images already work. Idempotent — skips rows that
 * already look like a URL.
 */
async function migrateSlideImagesToFiles(): Promise<void> {
  try {
    const slides = await prisma.slide.findMany({ select: { id: true, imageUrl: true } });
    const legacy = slides.filter((s) => !/^https?:\/\//i.test(s.imageUrl));
    if (legacy.length === 0) return;

    const slidesDir = slidesUploadsDir;
    fs.mkdirSync(slidesDir, { recursive: true });

    const serverUrl = (process.env.SERVER_URL ?? '').replace(/\/$/, '');

    for (const slide of legacy) {
      try {
        // Some rows may carry a data: URI prefix (data:image/png;base64,...),
        // others just the raw base64 body — handle both.
        const match = slide.imageUrl.match(/^data:image\/(\w+);base64,(.+)$/);
        const ext = match ? (match[1] === 'jpeg' ? 'jpg' : match[1]) : 'jpg';
        const raw = match ? match[2] : slide.imageUrl;
        const bytes = Buffer.from(raw, 'base64');
        const filename = `${slide.id}.${ext}`;
        fs.writeFileSync(path.join(slidesDir, filename), bytes);

        const url = serverUrl
          ? `${serverUrl}/uploads/slides/${filename}`
          : `/uploads/slides/${filename}`;
        await prisma.slide.update({ where: { id: slide.id }, data: { imageUrl: url } });
      } catch (e: any) {
        console.warn(`⚠️  Slide ${slide.id} migration failed (non-fatal):`, e.message);
      }
    }
    console.log(`✅ Migrated ${legacy.length} slide image(s) from base64 to files`);
  } catch (e: any) {
    console.warn('⚠️  Slide migration failed (non-fatal):', e.message);
  }
}

server.listen(PORT, '0.0.0.0', async () => {
  console.log(`🚀 RestoPOS API running on port ${PORT}`);
  console.log(`📡 LAN: http://192.168.1.6:${PORT}`);
  console.log(`🔌 Socket.io ready`);
  await ensureSchema();
  await migrateSlideImagesToFiles();
  await fixInsecureImageUrls();
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true } } },
    });
    if (!r) {
      console.warn('⚠️  No restaurant found.');
    } else {
      console.log(`🏪 Restaurant: ${r.name}`);
    }
    const userCount = await prisma.user.count();
    console.log(`📊 Users in DB: ${userCount}`);
    if (userCount > 0) {
      const users = await prisma.user.findMany({
        select: { id: true, name: true, role: true, isActive: true },
        orderBy: { role: 'asc' },
      });
      users.forEach(u => console.log(`     ${u.name} (${u.role}) active=${u.isActive}`));
    }
    console.log(`✅ Server ready — API: http://localhost:${PORT}/api`);
    console.log(`📡 Server status: ONLINE`);
  } catch (e: any) {
    console.warn('⚠️  DB check failed:', e.message);
  }
});

function shutdown(reason: string) {
  console.log(`👋 shutting down (${reason})`);
  server.close(() => {
    prisma.$disconnect().finally(() => process.exit(0));
  });
}
process.on('SIGINT',  () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
