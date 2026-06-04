import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/shifts/current
router.get('/current', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const shift = await prisma.cashierShift.findFirst({
      where: { branchId: bId as string, endedAt: null },
      orderBy: { startedAt: 'desc' },
    });
    res.json(shift);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/shifts/open
router.post('/open', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.body.branchId || req.branchId;
    const existing = await prisma.cashierShift.findFirst({
      where: { branchId: bId!, endedAt: null },
    });
    if (existing) return res.status(400).json({ error: 'Shift already open' });

    const shift = await prisma.cashierShift.create({
      data: {
        branchId: bId!,
        cashierId: req.body.cashierId || req.userId,
        shiftName: req.body.shiftName || null,
      },
    });
    res.status(201).json(shift);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/shifts/close
router.post('/close', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.body.branchId || req.branchId;
    const shift = await prisma.cashierShift.findFirst({
      where: { branchId: bId!, endedAt: null },
    });
    if (!shift) return res.status(400).json({ error: 'No open shift' });

    const updated = await prisma.cashierShift.update({
      where: { id: shift.id },
      data: {
        endedAt: new Date(),
        endReason: req.body.endReason || null,
      },
    });
    res.json(updated);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/pos/shifts/history
router.get('/history', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const shifts = await prisma.cashierShift.findMany({
      where: { branchId: bId as string },
      orderBy: { startedAt: 'desc' },
      take: 100,
    });
    res.json(shifts);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
