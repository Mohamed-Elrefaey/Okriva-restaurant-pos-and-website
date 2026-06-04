import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/expenses
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const where: any = { branchId: bId as string };
    if (req.query.shiftId) where.shiftId = req.query.shiftId as string;
    if (req.query.date) {
      const d = new Date(req.query.date as string);
      const next = new Date(d.getTime() + 86400000);
      where.createdAt = { gte: d, lt: next };
    }
    const expenses = await prisma.expense.findMany({
      where,
      orderBy: { createdAt: 'desc' },
    });
    res.json(expenses);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/expenses
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const expense = await prisma.expense.create({
      data: {
        branchId: req.body.branchId || req.branchId!,
        shiftId: req.body.shiftId || null,
        name: req.body.name || 'نفقة',
        amount: req.body.amount ?? 0,
        category: req.body.category || 'عام',
      },
    });
    res.status(201).json(expense);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/expenses/:id
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.expense.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
