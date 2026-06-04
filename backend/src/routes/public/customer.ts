import { Router, Request, Response } from 'express';
import { prisma } from '../../index';

const router = Router();

// GET /api/customer/restaurant
router.get('/restaurant', async (_req: Request, res: Response) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({ where: { isActive: true } });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });

    const branches = await prisma.branch.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      orderBy: { isMain: 'desc' },
    });

    res.json({
      id: restaurant.id,
      name: restaurant.name,
      nameAr: restaurant.name,
      slug: restaurant.slug,
      isActive: restaurant.isActive,
      logoUrl: null,
      acceptingWebOrders: branches.some(b => b.acceptingWebOrders),
      branches: branches.map(b => ({
        id: b.id,
        name: b.name,
        nameAr: b.name,
        slug: b.name.toLowerCase().replace(/\s+/g, '-'),
        acceptingWebOrders: b.acceptingWebOrders,
        isMain: b.isMain,
      })),
      branchCount: branches.length,
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/web-orders-status?branchId=...
router.get('/web-orders-status', async (req: Request, res: Response) => {
  try {
    const branchId = req.query.branchId as string;
    const branch = branchId
      ? await prisma.branch.findUnique({ where: { id: branchId } })
      : await prisma.branch.findFirst({ where: { isMain: true, isActive: true } });

    const acceptingWebOrders = branch?.acceptingWebOrders ?? false;

    const activeShift = branch
      ? await prisma.cashierShift.findFirst({ where: { branchId: branch.id, endedAt: null } })
      : null;
    const hasActiveShift = !!activeShift;

    const io = req.app.get('io');
    let isPosConnected = false;
    if (io && branch) {
      const room = io.sockets.adapter.rooms.get(`pos_${branch.id}`);
      isPosConnected = !!room && room.size > 0;
    }

    const isActive = acceptingWebOrders && hasActiveShift && isPosConnected;

    res.json({
      acceptingWebOrders,
      hasActiveShift,
      isPosConnected,
      isActive,
      branchId: branch?.id ?? null,
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/unified-menu
router.get('/unified-menu', async (_req: Request, res: Response) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({ where: { isActive: true } });
    if (!restaurant) return res.status(404).json({ error: 'المطعم غير موجود' });

    const branches = await prisma.branch.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      orderBy: { isMain: 'desc' },
    });

    const categories = await prisma.category.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      orderBy: { sortOrder: 'asc' },
    });

    const products = await prisma.product.findMany({
      where: { isActive: true, branchId: { in: branches.map(b => b.id) } },
      include: { sizes: true, category: true },
    });

    const extras = await prisma.extra.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
    });

    // Group products by normalized name across branches
    const norm = (s: string) => s.trim().replace(/\s+/g, ' ').toLowerCase();
    const grouped = new Map<string, {
      names: Set<string>;
      categoryIds: Set<string>;
      categoryNames: Map<string, string>;
      branchProducts: { branchId: string; branchName: string; price: number; product: any }[];
      allSizes: any[];
      allExtras: any[];
    }>();

    const branchMap = new Map(branches.map(b => [b.id, b]));

    for (const p of products) {
      const key = norm(p.name);
      if (!grouped.has(key)) {
        grouped.set(key, {
          names: new Set(),
          categoryIds: new Set(),
          categoryNames: new Map(),
          branchProducts: [],
          allSizes: [],
          allExtras: [],
        });
      }
      const g = grouped.get(key)!;
      g.names.add(p.name);
      if (p.categoryId) g.categoryIds.add(p.categoryId!);
      if (p.category && p.categoryId) g.categoryNames.set(p.categoryId, p.category.name);
      const branch = branchMap.get(p.branchId);
      g.branchProducts.push({
        branchId: p.branchId,
        branchName: branch?.name ?? '',
        price: p.price,
        product: p,
      });
      g.allSizes.push(...p.sizes.map(s => ({ ...s, branchId: p.branchId })));
    }

    const mergedProducts: any[] = [];
    for (const [, g] of grouped) {
      const firstName = g.names.values().next().value || '';
      const firstBranch = g.branchProducts[0];
      const firstProduct = firstBranch.product;

      mergedProducts.push({
        id: firstProduct.id,
        name: firstName,
        nameAr: firstName,
        description: firstProduct.description,
        imageUrl: firstProduct.imageUrl,
        categoryId: g.categoryIds.values().next().value || null,
        categoryName: g.categoryNames.values().next().value || '',
        type: 'FIXED',
        mergedSizes: null,
        mergedExtras: null,
        branches: g.branchProducts.map(bp => ({
          branchId: bp.branchId,
          branchName: bp.branchName,
          price: bp.price,
          sizes: bp.product.sizes.map((s: any) => ({
            id: s.id,
            name: s.name,
            nameAr: s.name,
            price: s.price,
          })),
          extras: extras.map(e => ({
            id: e.id,
            name: e.name,
            nameAr: e.name,
            price: e.price,
            isActive: true,
          })),
        })),
      });
    }

    res.json({
      products: mergedProducts,
      categories: categories.map(c => ({
        id: c.id,
        name: c.name,
        nameAr: c.name,
        imageUrl: c.imageUrl,
        sortOrder: c.sortOrder,
      })),
      branches: branches.map(b => ({
        id: b.id,
        name: b.name,
        nameAr: b.name,
        slug: b.name.toLowerCase().replace(/\s+/g, '-'),
        address: b.address,
        phone: b.phone,
        isMain: b.isMain,
        acceptingWebOrders: b.acceptingWebOrders,
      })),
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/areas/all
router.get('/areas/all', async (_req: Request, res: Response) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      orderBy: { isMain: 'desc' },
    });

    const areas = await prisma.area.findMany({
      where: { isActive: true, branchId: { in: branches.map(b => b.id) } },
      include: { branch: true },
      orderBy: { name: 'asc' },
    });

    res.json(areas.map(a => ({
      id: a.id,
      name: a.name,
      nameAr: a.name,
      deliveryFee: a.deliveryFee,
      estimatedTime: null,
      branchId: a.branchId,
      branchName: a.branch?.name ?? '',
      isMainBranch: a.branch?.isMain ?? false,
      branchAcceptingWebOrders: a.branch?.acceptingWebOrders ?? false,
      branch: a.branch ? {
        id: a.branch.id,
        name: a.branch.name,
        nameAr: a.branch.name,
        isMain: a.branch.isMain,
        acceptingWebOrders: a.branch.acceptingWebOrders,
      } : null,
    })));
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/branches/accepting
router.get('/branches/accepting', async (_req: Request, res: Response) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true, acceptingWebOrders: true },
      orderBy: { isMain: 'desc' },
    });

    res.json(branches.map(b => ({
      id: b.id,
      name: b.name,
      nameAr: b.name,
      slug: b.name.toLowerCase().replace(/\s+/g, '-'),
      acceptingWebOrders: b.acceptingWebOrders,
      isMain: b.isMain,
    })));
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/check-availability?areaId=X&productIds=... or ?branchId=X&productIds=...
router.get('/check-availability', async (req: Request, res: Response) => {
  try {
    const { areaId, branchId, productIds } = req.query;
    const ids = (productIds as string || '').split(',').filter(Boolean);

    let targetBranch = null;
    if (branchId) {
      targetBranch = await prisma.branch.findUnique({ where: { id: branchId as string } });
    } else if (areaId) {
      const area = await prisma.area.findUnique({ where: { id: areaId as string } });
      if (area) targetBranch = await prisma.branch.findUnique({ where: { id: area.branchId } });
    }

    if (!targetBranch) {
      return res.json({ available: false, message: 'الفرع غير متاح', unavailableProducts: [] });
    }

    const availableProducts = await prisma.product.findMany({
      where: { branchId: targetBranch.id, isActive: true, id: { in: ids } },
    });

    const availableIds = new Set(availableProducts.map(p => p.id));
    const unavailable = ids.filter(id => !availableIds.has(id));

    res.json({
      available: unavailable.length === 0,
      branchId: targetBranch.id,
      branchName: targetBranch.name,
      deliveryFee: 0,
      estimatedTime: null,
      unavailableProducts: unavailable.map(id => ({ productId: id })),
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/offers
router.get('/offers', async (_req: Request, res: Response) => {
  res.json([]);
});

export default router;
