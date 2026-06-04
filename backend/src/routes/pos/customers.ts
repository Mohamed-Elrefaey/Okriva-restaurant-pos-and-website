import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/customers
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const { q } = req.query;
    const where: any = { branchId: bId as string };
    if (q) {
      where.OR = [
        { name: { contains: q as string } },
        { phone: { contains: q as string } },
      ];
    }
    const customers = await prisma.customer.findMany({
      where,
      orderBy: { name: 'asc' },
      take: 200,
    });
    res.json(customers);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/customers (find-or-create)
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { phone, name } = req.body;
    if (!phone) return res.status(400).json({ error: 'Phone required' });

    let customer = await prisma.customer.findFirst({
      where: { branchId: req.branchId, phone },
    });
    if (!customer) {
      customer = await prisma.customer.create({
        data: {
          branchId: req.branchId!,
          name: name || phone,
          phone,
        },
      });
    }
    res.json(customer);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/customers/:id
router.put('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const customer = await prisma.customer.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(customer);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/customers/:id
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.customer.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
