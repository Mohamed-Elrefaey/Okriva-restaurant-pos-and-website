import dotenv from 'dotenv';
dotenv.config();

import http from 'http';
import { Server as IOServer } from 'socket.io';
import { PrismaClient } from '@prisma/client';

import { buildApp }    from './server';
import { setupSocket }       from './socket';

const PORT = Number(process.env.PORT) || 3000;

const app    = buildApp();
const server = http.createServer(app);
const io     = new IOServer(server, {
  cors: { origin: true, credentials: true },
  pingTimeout:  60000,
  pingInterval: 25000,
});
setupSocket(io);

const prisma = new PrismaClient();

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

    console.log('✅ Schema check complete');
  } catch (e: any) {
    console.warn('⚠️  Schema ensure failed (non-fatal):', e.message);
  }
}

server.listen(PORT, '0.0.0.0', async () => {
  console.log(`🚀 QuickServe API running on port ${PORT}`);
  console.log(`📡 LAN: http://192.168.1.6:${PORT}`);
  console.log(`🔌 Socket.io ready`);
  await ensureSchema();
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
