import { Router } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

// GET /api/branches?restaurantId=xxx — defaults to the only restaurant
router.get('/', async (req, res) => {
  try {
    let { restaurantId } = req.query as { restaurantId?: string };
    if (!restaurantId) {
      const r = await prisma.restaurant.findFirst();
      restaurantId = r?.id;
    }
    if (!restaurantId) return res.json([]);

    const branches = await prisma.branch.findMany({
      where: { restaurantId, isActive: true },
      orderBy: { name: 'asc' },
      select: {
        id: true, name: true, nameAr: true, restaurantId: true,
        isActive: true, acceptingWebOrders: true,
      },
    });
    return res.json(branches);
  } catch (err: any) {
    console.error('GET /branches:', err);
    return res.status(500).json({ error: err.message });
  }
});

// GET /api/restaurants — single restaurant
router.get('/_restaurant', async (_req, res) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true } } },
    });
    return res.json(restaurant);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

export default router;
