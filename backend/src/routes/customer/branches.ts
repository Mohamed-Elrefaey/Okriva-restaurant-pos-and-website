import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

/**
 * GET /api/customer/branches/accepting?restaurantSlug=X
 * Returns all active branches that accept web orders, each with their active areas.
 * Used by customer web to populate the area selector.
 */
router.get('/accepting', async (req, res) => {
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

    const branches = await prisma.branch.findMany({
      where: {
        restaurantId: restaurant.id,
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
      `🌐 Customer branches for ${restaurant.nameAr || restaurant.name}: found ${branches.length} accepting branch(es) (restaurantId=${restaurant.id})`,
    );
    if (branches.length === 0) {
      const totalBranches = await prisma.branch.count({ where: { restaurantId: restaurant.id } });
      const activeBranches = await prisma.branch.count({ where: { restaurantId: restaurant.id, isActive: true } });
      const acceptingBranches = await prisma.branch.count({ where: { restaurantId: restaurant.id, isActive: true, acceptingWebOrders: true } });
      console.log(`⚠️ Branch breakdown: total=${totalBranches}, active=${activeBranches}, acceptingWebOrders=${acceptingBranches}`);
    }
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
