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
