import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/drivers
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const drivers = await prisma.driver.findMany({
      where: { branchId: bId as string, isActive: true },
      orderBy: { name: 'asc' },
    });
    res.json(drivers);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/drivers
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const driver = await prisma.driver.create({
      data: {
        branchId: req.body.branchId || req.branchId!,
        name: req.body.name,
        phone: req.body.phone || null,
      },
    });
    res.status(201).json(driver);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/drivers/:id
router.put('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const driver = await prisma.driver.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(driver);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/drivers/:id
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.driver.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// POST /api/pos/drivers/bulk
router.post('/bulk', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { items } = req.body;
    if (!items?.length) return res.json({ count: 0 });
    const bool = (v: any) => v == true || v == 1;
    const results = await prisma.$transaction(
      items.map((item: any) => {
        const bId = item.branch_id || item.branchId || req.branchId!;
        return prisma.driver.upsert({
          where: { id: item.id },
          create: {
            id: item.id,
            branchId: bId,
            name: item.name || item.name_ar || 'سائق',
            phone: item.phone || null,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
          update: {
            name: item.name || item.name_ar || 'سائق',
            phone: item.phone || null,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
        });
      })
    );
    res.json({ count: results.length });
  } catch (e: any) { res.status(500).json({ error: e.message, details: e.meta }); }
});

export default router;
