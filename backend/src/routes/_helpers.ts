import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

/**
 * Public catalog routes accept an optional ?branchId=.  When the caller omits
 * it (or passes the local POS UUID that isn't on the server), we fall back to
 * the first active branch — a sensible default for single-restaurant deployments.
 */
export async function resolveBranchId(
  requested?: string,
): Promise<string | null> {
  if (requested) {
    const hit = await prisma.branch.findFirst({
      where: { id: requested, isActive: true },
      select: { id: true },
    });
    if (hit) return hit.id;
  }
  const fallback = await prisma.branch.findFirst({
    where: { isActive: true },
    orderBy: { name: 'asc' },
    select: { id: true },
  });
  return fallback?.id ?? null;
}
