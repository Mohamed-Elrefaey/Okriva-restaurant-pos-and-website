import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

/**
 * Resolve the active branch for a POS sync request. Order:
 *   1. req.branch (set by API key middleware when X-Api-Key is sent).
 *   2. req.user.branchId (set by JWT middleware).
 *   3. First active branch — single restaurant fallback.
 */
export async function resolveBranchIdForRequest(req: any): Promise<string | null> {
  if (req.branch?.id) return req.branch.id;
  if (req.user?.branchId) {
    const b = await prisma.branch.findFirst({
      where: { id: req.user.branchId, isActive: true },
      select: { id: true },
    });
    if (b) return b.id;
  }
  const any = await prisma.branch.findFirst({
    where:  { isActive: true },
    select: { id: true },
  });
  return any?.id ?? null;
}
