import { PrismaClient } from '@prisma/client';

/**
 * The single PrismaClient for the whole process.
 *
 * Every route file used to construct its own (`new PrismaClient()` appeared in
 * 38 places), which meant 38 independent connection pools against one SQLite
 * file — a well-known source of SQLITE_BUSY under concurrent writes, plus the
 * memory cost of duplicated engines. Import this instead.
 *
 * The globalThis cache keeps a single instance across ts-node-dev / nodemon
 * reloads in development, where the module registry is torn down but the
 * process is not.
 */
const globalForPrisma = globalThis as unknown as { prisma?: PrismaClient };

export const prisma: PrismaClient = globalForPrisma.prisma ?? new PrismaClient();

if (process.env.NODE_ENV !== 'production') {
  globalForPrisma.prisma = prisma;
}

export default prisma;
