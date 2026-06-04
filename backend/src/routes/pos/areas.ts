import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/areas
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const areas = await prisma.area.findMany({
      where: { branchId: bId as string, isActive: true },
      orderBy: { name: 'asc' },
    });
    res.json(areas);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/areas
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const area = await prisma.area.create({
      data: {
        branchId: req.body.branchId || req.branchId!,
        name: req.body.name,
        deliveryFee: req.body.deliveryFee ?? 0,
      },
    });
    res.status(201).json(area);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/areas/:id
router.put('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const area = await prisma.area.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(area);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/areas/:id
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.area.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
