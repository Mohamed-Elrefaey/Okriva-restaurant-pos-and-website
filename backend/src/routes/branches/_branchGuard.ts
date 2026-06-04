import { prisma } from '../../index';
import { AuthRequest } from '../../middleware/auth';
import { Response } from 'express';

/**
 * Verify that branchId from URL belongs to the authenticated user's restaurant.
 * Returns the branch on success, sends 403 and returns null on failure.
 */
export async function guardBranch(
  req: AuthRequest,
  res: Response,
  branchId: string,
) {
  const restaurantId = req.user?.restaurantId;
  if (!restaurantId) {
    res.status(401).json({ error: 'غير مصرح' });
    return null;
  }
  const branch = await prisma.branch.findFirst({
    where: { id: branchId, restaurantId, isActive: true },
  });
  if (!branch) {
    res.status(403).json({ error: 'لا يحق لك الوصول إلى هذا الفرع' });
    return null;
  }
  return branch;
}

/**
 * Resolve a usable server-side branch for catalog bulk-sync pushes from the POS.
 *
 * The POS is offline-first and may push under a *local* branch id (a UUID
 * generated locally) that does not exist on the server, whose branch ids are
 * cuids. A naive `guardBranch` check rejects these with 403, so the pushed
 * catalog (areas, products, …) never persists and the customer web shows
 * nothing — even though the POS logs "pushed N areas" because the request is
 * fire-and-forget and the error is swallowed.
 *
 * Instead we resolve the authenticated user's real branch, scoped to their own
 * restaurant (so there is no cross-tenant leak):
 *   1. the requested branchId, if it belongs to the user's restaurant
 *   2. the JWT branchId, if valid
 *   3. the restaurant's main branch (else first active branch)
 *
 * Returns the resolved branch id, or null after sending a 4xx when none found.
 */
export async function resolveSyncBranch(
  req: AuthRequest,
  res: Response,
  requestedBranchId: string,
): Promise<string | null> {
  const restaurantId = req.user?.restaurantId;
  if (!restaurantId) {
    res.status(401).json({ error: 'غير مصرح' });
    return null;
  }

  // 1. Requested branch, scoped to the user's restaurant.
  const requested = await prisma.branch.findFirst({
    where: { id: requestedBranchId, restaurantId, isActive: true },
    select: { id: true },
  });
  if (requested) return requested.id;

  // 2. JWT branch (the user's logged-in branch).
  if (req.branchId && req.branchId !== requestedBranchId) {
    const jwtBranch = await prisma.branch.findFirst({
      where: { id: req.branchId, restaurantId, isActive: true },
      select: { id: true },
    });
    if (jwtBranch) return jwtBranch.id;
  }

  // 3. Main branch, else first active branch of the restaurant.
  const fallback = await prisma.branch.findFirst({
    where: { restaurantId, isActive: true },
    orderBy: { isMain: 'desc' },
    select: { id: true },
  });
  if (fallback) {
    console.log(
      `🔀 bulk-sync: requested branch ${requestedBranchId} not found; ` +
      `routed to ${fallback.id} for restaurant ${restaurantId}`,
    );
    return fallback.id;
  }

  res.status(403).json({ error: 'لا يوجد فرع صالح لهذا المطعم' });
  return null;
}
