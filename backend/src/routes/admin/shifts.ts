import { Router, Request } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

async function resolveBranchId(req: Request): Promise<string | null> {
  const headerId = req.headers['x-branch-id'] as string | undefined;
  if (headerId) {
    const b = await prisma.branch.findUnique({ where: { id: headerId }, select: { id: true } });
    if (b) return b.id;
  }
  const b = await prisma.branch.findFirst({ where: { isActive: true }, select: { id: true }, orderBy: { name: 'asc' } });
  return b?.id ?? null;
}

// GET /api/admin/shifts — list all shifts for the branch
router.get('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const shifts = await prisma.shift.findMany({
      where: { branchId },
      include: { orders: { include: { items: true, customer: true } } },
      orderBy: { startedAt: 'desc' },
    });
    res.json(shifts);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

// POST /api/admin/shifts — create/open a shift
router.post('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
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
    res.status(500).json({ error: err.message });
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
    res.status(500).json({ error: err.message });
  }
});

export default router;
