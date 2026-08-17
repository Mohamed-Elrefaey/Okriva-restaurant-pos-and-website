import { Router } from 'express';
import type { AuthRequest } from '../../middleware/auth';
import { emitWebOrdersStatusChanged } from '../../socket';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

/**
 * GET /api/pos/branches/status
 * Returns the persisted web-order setting for the authenticated cashier's
 * branch. Cashiers may read and control this setting without admin access.
 */
router.get('/status', async (req: AuthRequest, res) => {
  try {
    let branchId = req.user?.branchId ?? '';
    if (!branchId) {
      const branch = await prisma.branch.findFirst({
        where: { isActive: true },
        select: { id: true },
        orderBy: { name: 'asc' },
      });
      branchId = branch?.id ?? '';
    }
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { acceptingWebOrders: true, isActive: true },
    });
    if (!branch) return res.status(404).json({ error: 'Branch not found' });
    return res.json({
      acceptingWebOrders: branch.acceptingWebOrders,
      isActive: branch.isActive,
    });
  } catch (err: any) {
    console.error('POS get web-orders status:', err);
    return fail(res, err, 'routes/pos/status GET /status');
  }
});

/**
 * POST /api/pos/branches/status
 * Body: { acceptingWebOrders: boolean }
 * Toggles the JWT-resolved branch (or the first active branch).
 */
router.post('/status', async (req: AuthRequest, res) => {
  try {
    const accepting = req.body?.acceptingWebOrders === true;
    let branchId = req.user?.branchId ?? '';

    if (!branchId) {
      const b = await prisma.branch.findFirst({
        where:   { isActive: true },
        select:  { id: true },
        orderBy: { name: 'asc' },
      });
      branchId = b?.id ?? '';
    }
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const updated = await prisma.branch.update({
      where: { id: branchId },
      data:  { acceptingWebOrders: accepting },
      select: { id: true, name: true, nameAr: true, acceptingWebOrders: true },
    });

    // Broadcast via cache-based helper (instant, no DB round-trip).
    emitWebOrdersStatusChanged(updated.id, updated.acceptingWebOrders);
    console.log(`🔄 Web orders toggled to: ${updated.acceptingWebOrders ? '✅' : '❌'} for branch ${updated.name} (${updated.id})`);
    return res.json(updated);
  } catch (err: any) {
    console.error('POS toggle web-orders:', err);
    return fail(res, err, 'routes/pos/status POST /status');
  }
});

export default router;
