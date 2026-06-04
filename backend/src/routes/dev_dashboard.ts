import { Router } from 'express';
import { prisma } from '../index';

const router = Router();

// Simple JSON status — moved off '/' so the customer web app (served by the
// backend) owns the root path. Available at GET /status.
router.get('/status', (_req, res) => {
  res.json({
    service: 'QuickServe API',
    status:  'running',
    version: '2.0.0',
    time:    new Date().toISOString(),
  });
});

// Flutter POS setup/QR scan flow — single restaurant, returns branches directly
router.get('/api/dev/restaurants/active', async (_req, res) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({
      where: { isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isActive: true },
    });
    res.json(restaurant ? [restaurant] : []);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/api/dev/restaurants/:slug/branches', async (req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
      orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
    });
    res.json(branches);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

export default router;
