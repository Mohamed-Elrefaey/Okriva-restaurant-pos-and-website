import { Router } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

// GET /api/restaurants — returns the single restaurant + active branches
router.get('/', async (_req, res) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({
      select: {
        id: true, name: true, nameAr: true, slug: true, logoUrl: true,
        phones: true, createdAt: true, updatedAt: true,
        branches: {
          where: { isActive: true },
          select: {
            id: true, name: true, nameAr: true, restaurantId: true,
            isActive: true, acceptingWebOrders: true,
          },
        },
      },
    });
    if (!restaurant) return res.status(404).json({ error: 'No restaurant configured' });
    return res.json(restaurant);
  } catch (err: any) {
    console.error('GET /restaurants:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
