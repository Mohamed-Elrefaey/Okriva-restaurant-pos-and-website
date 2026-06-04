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

export default router;
