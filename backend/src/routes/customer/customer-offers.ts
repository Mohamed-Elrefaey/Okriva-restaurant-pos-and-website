import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

// GET /api/customer/offers — active offers visible to customers (single restaurant)
router.get('/', async (req, res) => {
  try {
    const now = new Date();

    const offers = await prisma.offer.findMany({
      where: {
        branch: { isActive: true },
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
