import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

// GET /api/customer/restaurants — List all active restaurants with web-orders status
router.get('/restaurants', async (req, res) => {
  try {
    const restaurants = await prisma.restaurant.findMany({
      where: { isActive: true },
      include: {
        branches: {
          where: { isActive: true },
          select: {
            id: true,
            acceptingWebOrders: true,
            branchStatus: { select: { isPosConnected: true } },
          },
        },
        _count: { select: { branches: { where: { isActive: true } } } },
      },
      orderBy: { name: 'asc' },
    });

    res.json(
      restaurants.map((r) => ({
        id: r.id,
        name: r.name,
        nameAr: r.nameAr,
        slug: r.slug,
        isActive: r.isActive,
        branchCount: r._count.branches,
        // Accepting only when admin enabled it AND POS is live
        acceptingWebOrders: r.branches.some(
          (b) => b.acceptingWebOrders && b.branchStatus?.isPosConnected === true,
        ),
      })),
    );
  } catch (error: any) {
    console.error('Get customer restaurants error:', error);
    res.status(500).json({ error: error.message });
  }
});

// GET /api/customer/restaurant?slug=X — Restaurant details plus branches
router.get('/restaurant', async (req, res) => {
  try {
    const { slug } = req.query;

    if (!slug) {
      return res.status(400).json({ error: 'slug مطلوب' });
    }

    const restaurant = await prisma.restaurant.findUnique({
      where: { slug: slug as string, isActive: true },
      include: {
        branches: {
          where: { isActive: true },
          select: {
            id: true,
            name: true,
            nameAr: true,
            slug: true,
            acceptingWebOrders: true,
            isMain: true,
            branchStatus: { select: { isPosConnected: true } },
          },
          orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
        },
        _count: { select: { branches: { where: { isActive: true } } } },
      },
    });

    if (!restaurant) {
      return res.status(404).json({ error: 'المطعم غير موجود' });
    }

    // A branch is "live" only when admin enabled it AND the POS is connected
    const isBranchLive = (b: { acceptingWebOrders: boolean; branchStatus: { isPosConnected: boolean } | null }) =>
      b.acceptingWebOrders && b.branchStatus?.isPosConnected === true;

    const acceptingWebOrders = restaurant.branches.some(isBranchLive);

    res.json({
      id: restaurant.id,
      name: restaurant.name,
      nameAr: restaurant.nameAr,
      slug: restaurant.slug,
      isActive: restaurant.isActive,
      acceptingWebOrders,
      branches: restaurant.branches.map((b) => ({
        id: b.id,
        name: b.name,
        nameAr: b.nameAr,
        slug: b.slug,
        acceptingWebOrders: isBranchLive(b),
        isMain: b.isMain,
      })),
      branchCount: restaurant._count.branches,
    });
  } catch (error: any) {
    console.error('Get customer restaurant error:', error);
    res.status(500).json({ error: error.message });
  }
});

// GET /api/customer/areas/all?restaurantSlug=X
router.get('/areas/all', async (req, res) => {
  try {
    const { restaurantSlug } = req.query;

    if (!restaurantSlug) {
      return res.status(400).json({ error: 'restaurantSlug مطلوب' });
    }

    const restaurant = await prisma.restaurant.findUnique({
      where: { slug: restaurantSlug as string },
    });

    if (!restaurant) {
      return res.status(404).json({ error: 'المطعم غير موجود' });
    }

    const areas = await prisma.area.findMany({
      where: {
        branch: { restaurantId: restaurant.id, isActive: true, acceptingWebOrders: true },
        isActive: true,
      },
      include: {
        branch: {
          select: {
            id: true,
            name: true,
            nameAr: true,
            isMain: true,
          },
        },
      },
      orderBy: [{ branch: { isMain: 'desc' } }, { nameAr: 'asc' }],
    });

    console.log(`🌍 Areas query: restaurant=${restaurant.nameAr}(${restaurant.id}), found=${areas.length} areas from ${new Set(areas.map(a => a.branchId)).size} branch(es)`);

    res.json(
      areas.map((a) => ({
        id: a.id,
        name: a.name,
        nameAr: a.nameAr,
        deliveryFee: a.deliveryFee,
        estimatedTime: a.estimatedTime,
        minOrder: a.minOrder,
        branchId: a.branch.id,
        branchName: a.branch.nameAr || a.branch.name,
        isMainBranch: a.branch.isMain,
        branch: {
          id: a.branch.id,
          name: a.branch.name,
          nameAr: a.branch.nameAr,
          isMain: a.branch.isMain,
          acceptingWebOrders: true, // guaranteed by DB where clause
        },
      })),
    );
  } catch (error: any) {
    console.error('Get all areas error:', error);
    res.status(500).json({ error: error.message });
  }
});

// GET /api/customer/web-orders-status?branchId=X — Fresh status with no-cache
router.get('/web-orders-status', async (req, res) => {
  try {
    const { branchId } = req.query;
    if (!branchId) {
      return res.status(400).json({ error: 'branchId مطلوب' });
    }

    const branch = await prisma.branch.findUnique({
      where: { id: branchId as string },
      select: { acceptingWebOrders: true },
    });
    const status = await prisma.branchStatus.findUnique({
      where: { branchId: branchId as string },
      select: { isPosConnected: true },
    });

    res.set('Cache-Control', 'no-store, no-cache, must-revalidate');
    res.json({
      branchId,
      acceptingWebOrders: branch?.acceptingWebOrders ?? false,
      isPosConnected: status?.isPosConnected ?? false,
    });
  } catch (error: any) {
    console.error('Get web orders status error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
