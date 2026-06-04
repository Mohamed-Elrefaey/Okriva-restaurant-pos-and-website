import { prisma } from '../../index';
import { AuthRequest } from '../../middleware/auth';
import { Response } from 'express';

/**
 * Verify the branch exists and is active (single restaurant — no cross-tenant check).
 */
export async function guardBranch(
  req: AuthRequest,
  res: Response,
  branchId: string,
) {
  const branch = await prisma.branch.findUnique({
    where: { id: branchId },
    select: { id: true, isActive: true },
  });
  if (!branch || !branch.isActive) {
    res.status(403).json({ error: 'الفرع غير موجود أو غير نشط' });
    return null;
  }
  return branch;
}

/**
 * Resolve a usable server-side branch for catalog bulk-sync pushes from the POS.
 *
 * Single restaurant mode. The POS may push under a local UUID that doesn't
 * exist on the server. We resolve: requested → JWT branch → main branch.
 */
export async function resolveSyncBranch(
  req: AuthRequest,
  res: Response,
  requestedBranchId: string,
): Promise<string | null> {
  // 1. Requested branch if active.
  const requested = await prisma.branch.findUnique({
    where: { id: requestedBranchId },
    select: { id: true, isActive: true },
  });
  if (requested?.isActive) return requested.id;

  // 2. JWT branch.
  if (req.branchId && req.branchId !== requestedBranchId) {
    const jwtBranch = await prisma.branch.findUnique({
      where: { id: req.branchId },
      select: { id: true, isActive: true },
    });
    if (jwtBranch?.isActive) return jwtBranch.id;
  }

  // 3. Main branch, else first active branch.
  const fallback = await prisma.branch.findFirst({
    where: { isActive: true },
    orderBy: { isMain: 'desc' },
    select: { id: true },
  });
  if (fallback) {
    console.log(
      `🔀 bulk-sync: requested branch ${requestedBranchId} not found; routed to ${fallback.id}`,
    );
    return fallback.id;
  }

  res.status(403).json({ error: 'لا يوجد فرع صالح' });
  return null;
}
