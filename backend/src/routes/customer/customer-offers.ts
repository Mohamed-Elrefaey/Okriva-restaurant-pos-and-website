import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

// GET /api/customer/offers?restaurantSlug=X — active offers visible to customers
router.get('/', async (req, res) => {
  try {
    const { restaurantSlug } = req.query;
    if (!restaurantSlug) {
      return res.status(400).json({ error: 'restaurantSlug مطلوب' });
    }

    const restaurant = await prisma.restaurant.findUnique({
      where: { slug: restaurantSlug as string, isActive: true },
    });
    if (!restaurant) {
      return res.status(404).json({ error: 'المطعم غير موجود' });
    }

    const now = new Date();

    const offers = await prisma.offer.findMany({
      where: {
        branch: { restaurantId: restaurant.id, isActive: true },
        isActive: true,
        AND: [
          { OR: [{ startDate: null }, { startDate: { lte: now } }] },
          { OR: [{ endDate: null }, { endDate: { gte: now } }] },
        ],
      },
      include: { items: true },
      orderBy: { displayOrder: 'asc' },
    });

    res.json({ success: true, offers });
  } catch (error: any) {
    console.error('Get customer offers error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
