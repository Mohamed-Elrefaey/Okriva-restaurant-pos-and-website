import { Router } from 'express';
import { prisma } from '../index';

const router = Router();

// Simple JSON status — replaces the old multi-restaurant HTML dashboard
router.get('/', (_req, res) => {
  res.json({
    service: 'QuickServe API',
    status:  'running',
    version: '2.0.0',
    time:    new Date().toISOString(),
  });
});

// Kept for Flutter app branch discovery (used by initial setup / QR scan flow)
router.get('/api/dev/restaurants/active', async (_req, res) => {
  try {
    const restaurants = await prisma.restaurant.findMany({
      where: { isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isActive: true },
    });
    res.json(restaurants);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/api/dev/restaurants/:slug/branches', async (req, res) => {
  try {
    const restaurant = await prisma.restaurant.findUnique({ where: { slug: req.params.slug } });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });
    const branches = await prisma.branch.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
      orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
    });
    res.json(branches);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

export default router;
