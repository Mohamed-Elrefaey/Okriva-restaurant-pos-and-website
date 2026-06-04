import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

/**
 * GET /api/customer/branches/accepting
 * Returns all active branches that accept web orders, each with their active areas.
 * Single restaurant mode — no restaurantSlug needed.
 */
router.get('/accepting', async (req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: {
        isActive: true,
        acceptingWebOrders: true,
      },
      select: {
        id: true,
        name: true,
        nameAr: true,
        slug: true,
        acceptingWebOrders: true,
        areas: {
          where: { isActive: true },
          select: {
            id: true,
            name: true,
            nameAr: true,
            deliveryFee: true,
            minOrder: true,
            estimatedTime: true,
            isActive: true,
          },
          orderBy: { deliveryFee: 'asc' },
        },
      },
      orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
    });

    console.log(
      `🌐 Accepting branches: found ${branches.length} branch(es)`,
    );
    res.json(branches);
  } catch (error: any) {
    console.error('Get accepting branches error:', error);
    res.status(500).json({ error: error.message });
  }
});

/**
 * GET /api/customer/branches/by-area?areaId=X
 * Returns the branch that owns the given area, used for pre-submission validation.
 */
router.get('/by-area', async (req, res) => {
  try {
    const { areaId } = req.query;

    if (!areaId) {
      return res.status(400).json({ error: 'areaId مطلوب' });
    }

    const area = await prisma.area.findUnique({
      where: { id: areaId as string },
      include: {
        branch: {
          select: {
            id: true,
            name: true,
            nameAr: true,
            slug: true,
            isActive: true,
            acceptingWebOrders: true,
          },
        },
      },
    });

    if (!area) {
      return res.status(404).json({ error: 'المنطقة غير موجودة' });
    }

    res.json({
      area: {
        id: area.id,
        nameAr: area.nameAr,
        deliveryFee: area.deliveryFee,
        isActive: area.isActive,
      },
      branch: area.branch,
    });
  } catch (error: any) {
    console.error('Get branch by area error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
