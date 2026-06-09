import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import type { AuthRequest } from '../../middleware/auth';
import { emitWebOrdersStatusChanged } from '../../socket';

const prisma = new PrismaClient();
const router = Router();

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
    return res.status(500).json({ error: err.message });
  }
});

export default router;
