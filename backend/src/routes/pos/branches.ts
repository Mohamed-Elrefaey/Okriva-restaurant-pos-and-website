import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, requireAdmin, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/branches
router.get('/', requireAuth, async (_req: AuthRequest, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      include: { restaurant: { select: { id: true, name: true, slug: true } } },
      orderBy: { isMain: 'desc' },
    });
    res.json(branches);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/branches/:id
router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branch = await prisma.branch.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(branch);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/branches/bulk
router.post('/bulk', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { items } = req.body;
    if (!items?.length) return res.json({ count: 0 });
    const bool = (v: any) => v == true || v == 1;
    const results = await prisma.$transaction(
      items.map((item: any) => {
        const rid = item.restaurant_id || item.restaurantId || req.restaurantId!;
        return prisma.branch.upsert({
          where: { id: item.id },
          create: {
            id: item.id,
            restaurantId: rid,
            name: item.name || item.name_ar || 'فرع',
            address: item.address || null,
            phone: item.phone || null,
            isMain: bool(item.is_main ?? item.isMain ?? false),
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
          update: {
            name: item.name || item.name_ar || 'فرع',
            address: item.address || null,
            phone: item.phone || null,
            isMain: bool(item.is_main ?? item.isMain ?? false),
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
        });
      })
    );
    res.json({ count: results.length });
  } catch (e: any) { res.status(500).json({ error: e.message, details: e.meta }); }
});

export default router;
