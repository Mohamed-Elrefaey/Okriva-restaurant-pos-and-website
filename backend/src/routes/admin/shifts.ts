import { Router, Request } from 'express';
import { prisma } from '../../db';
import { resolveBranchIdFromHeader } from '../_helpers';
import { fail } from '../../http-errors';

const router = Router();

// GET /api/admin/shifts — list all shifts for the branch
router.get('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.json([]);
    const shifts = await prisma.shift.findMany({
      where: { branchId },
      include: { orders: { include: { items: true, customer: true } } },
      orderBy: { startedAt: 'desc' },
    });
    res.json(shifts);
  } catch (err: any) {
    fail(res, err, 'routes/admin/shifts GET /');
  }
});

// POST /api/admin/shifts — create/open a shift
router.post('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { id, cashierId, cashierName, shiftName, startedAt } = req.body || {};
    if (!cashierId || !cashierName) {
      return res.status(400).json({ error: 'cashierId and cashierName are required' });
    }
    const shift = await prisma.shift.create({
      data: {
        id: id || undefined,
        branchId,
        cashierId,
        cashierName,
        shiftName: shiftName || null,
        startedAt: startedAt ? new Date(startedAt) : new Date(),
      },
    });
    res.status(201).json(shift);
  } catch (err: any) {
    fail(res, err, 'routes/admin/shifts POST /');
  }
});

// PATCH /api/admin/shifts/:id — close/update a shift
router.patch('/:id', async (req: Request, res) => {
  try {
    const { endedAt, endReason } = req.body || {};
    const data: Record<string, unknown> = {};
    if (endedAt) data.endedAt = new Date(endedAt);
    if (endReason) data.endReason = endReason;
    const shift = await prisma.shift.update({
      where: { id: req.params.id },
      data,
    });
    res.json(shift);
  } catch (err: any) {
    fail(res, err, 'routes/admin/shifts PATCH /:id');
  }
});

export default router;
