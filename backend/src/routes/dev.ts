import { Router } from 'express';
import { prisma } from '../index';

const router = Router();

// GET /api/dev/restaurants/active - Active restaurants for login dropdown
router.get('/restaurants/active', async (_req, res) => {
  try {
    const restaurants = await prisma.restaurant.findMany({
      where: { isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true },
      orderBy: { name: 'asc' },
    });
    res.json(restaurants);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب المطاعم النشطة' });
  }
});

// GET /api/dev/restaurants/:slug/branches - Active branches for login screen
router.get('/restaurants/:slug/branches', async (req, res) => {
  try {
    const restaurant = await prisma.restaurant.findUnique({
      where: { slug: req.params.slug },
    });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });

    const branches = await prisma.branch.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
      orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
    });
    res.json(branches);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الفروع' });
  }
});

// GET /api/dev/restaurants/:id - Get single restaurant with branches
router.get('/restaurants/:id', async (req, res) => {
  try {
    const restaurant = await prisma.restaurant.findUnique({
      where: { id: req.params.id },
      include: {
        branches: {
          include: {
            _count: { select: { users: true, orders: true, products: true, customers: true, areas: true, categories: true } },
          },
        },
        _count: { select: { branches: true } },
      },
    });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });
    res.json({ restaurant, _count: restaurant._count });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// PUT /api/dev/restaurants/:id - Update restaurant
router.put('/restaurants/:id', async (req, res) => {
  try {
    const { name, nameAr, isActive } = req.body;
    const restaurant = await prisma.restaurant.update({
      where: { id: req.params.id },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(isActive !== undefined && { isActive }),
      },
    });
    res.json(restaurant);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// DELETE /api/dev/restaurants/:id - Delete restaurant and all data (cascade)
router.delete('/restaurants/:id', async (req, res) => {
  try {
    const restaurant = await prisma.restaurant.findUnique({ where: { id: req.params.id } });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });
    await prisma.restaurant.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// PUT /api/dev/restaurants/:restaurantId/users/:userId/pin - Reset user PIN
router.put('/restaurants/:restaurantId/users/:userId/pin', async (req, res) => {
  try {
    const { pin } = req.body;
    if (!pin || !/^\d{4}$/.test(pin)) {
      return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4 أرقام' });
    }
    const user = await prisma.user.update({
      where: { id: req.params.userId },
      data: { pin },
      select: { id: true, name: true, role: true },
    });
    res.json({ success: true, user, pin });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// PUT /api/dev/branches/:branchId/users/:userId/pin - Reset branch user PIN
router.put('/branches/:branchId/users/:userId/pin', async (req, res) => {
  try {
    const { pin } = req.body;
    if (!pin || !/^\d{4}$/.test(pin)) {
      return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4 أرقام' });
    }
    const user = await prisma.user.update({
      where: { id: req.params.userId, branchId: req.params.branchId },
      data: { pin },
      select: { id: true, name: true, role: true },
    });
    res.json({ success: true, user, pin });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

export default router;
