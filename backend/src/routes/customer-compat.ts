// Compatibility router for the existing Flutter customer_Web Dart app.
//
// The customer_Web codebase calls /api/customer/* with shapes inherited from
// the previous backend.  Reshape the new minimal data here so the Dart app
// works without modification.  This file is the only place that adapts shapes —
// once customer_Web is migrated to the new endpoints, delete it.

import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';
import { getPosStatusFromCache } from '../socket';

const prisma = new PrismaClient();
const router = Router();

router.get('/logo', async (_req, res) => {
  try {
    const restaurant = await prisma.restaurant.findFirst({
      select: { logoUrl: true },
    });
    const logoUrl = restaurant?.logoUrl?.trim();
    if (!logoUrl) return res.sendStatus(404);
    if (/^https?:\/\//i.test(logoUrl)) return res.redirect(logoUrl);

    const match = /^data:([^;,]+);base64,(.+)$/s.exec(logoUrl);
    if (!match) return res.sendStatus(404);

    res.setHeader('Cache-Control', 'public, max-age=86400');
    res.type(match[1]);
    return res.send(Buffer.from(match[2], 'base64'));
  } catch (e: any) {
    return res.status(500).json({ error: e.message });
  }
});

// GET /api/customer/restaurant — RestaurantDetail
router.get('/restaurant', async (req, res) => {
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true }, orderBy: { name: 'asc' } } },
    });
    if (!r) return res.status(404).json({ error: 'No restaurant' });
    res.json({
      id:                  r.id,
      name:                r.name,
      nameAr:              r.nameAr,
      slug:                r.slug,
      isActive:            true,
      acceptingWebOrders:  r.branches.some((b) => b.acceptingWebOrders),
      logoUrl:             r.logoUrl?.startsWith('data:')
        ? `${req.protocol}://${req.get('host')}/api/customer/logo`
        : r.logoUrl,
      branchCount:         r.branches.length,
      branches: r.branches.map((b) => ({
        id:                  b.id,
        name:                b.name,
        nameAr:              b.nameAr,
        slug:                b.id,
        acceptingWebOrders:  b.acceptingWebOrders,
        isMain:              true,
      })),
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/web-orders-status?branchId=X
router.get('/web-orders-status', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) {
      console.log(`Web orders status check: branchId=null, returning all false`);
      return res.json({ acceptingWebOrders: false, isPosConnected: false, hasActiveCashier: false, hasActiveShift: false });
    }
    const branch = await prisma.branch.findUnique({
      where:  { id: branchId },
      select: { acceptingWebOrders: true },
    });
    // Read POS status from in-memory cache (instant, no DB race).
    const cached = getPosStatusFromCache(branchId);
    console.log(`Web orders status: branchId=${branchId}, acceptingWebOrders=${branch?.acceptingWebOrders}, isPosConnected=${cached?.isPosConnected}, hasActiveCashier=${cached?.hasActiveCashier}, hasActiveShift=${cached?.hasActiveShift}`);
    res.json({
      acceptingWebOrders: branch?.acceptingWebOrders ?? false,
      isPosConnected:     cached?.isPosConnected ?? false,
      hasActiveCashier:   cached?.hasActiveCashier ?? false,
      hasActiveShift:     cached?.hasActiveShift ?? false,
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/unified-menu — { products, categories, branches }
router.get('/unified-menu', async (_req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where:   { isActive: true },
      orderBy: { name: 'asc' },
    });
    if (branches.length === 0) {
      return res.json({ products: [], categories: [], branches: [] });
    }

    const branchIds = branches.map((b) => b.id);
    const categories = await prisma.category.findMany({
      where:   { branchId: { in: branchIds } },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    const products = await prisma.product.findMany({
      where:   { branchId: { in: branchIds }, isActive: true },
      include: { sizes: { where: { isAvailable: true }, orderBy: { price: 'asc' } } },
      orderBy: { name: 'asc' },
    });
    const extras = await prisma.globalExtra.findMany({
      where:   { branchId: { in: branchIds }, isActive: true },
    });

    const branchById   = new Map(branches.map((b) => [b.id, b]));
    const categoryById = new Map(categories.map((c) => [c.id, c]));

    // Merge identically-named products across branches.
    type Merged = {
      id: string;
      name: string;
      nameAr: string;
      imageUrl: string | null;
      description: string | null;
      type: string;
      categoryId: string;
      categoryName: string;
      branches: Array<{ branchId: string; branchName: string; price: number; sizes: any[]; extras: any[] }>;
      mergedSizes: any[];
      mergedExtras: any[];
    };
    const merged = new Map<string, Merged>();
    for (const p of products) {
      const cat = categoryById.get(p.categoryId);
      const key = `${p.name}__${p.nameAr}__${p.categoryId}`;
      const entry = merged.get(key) ?? {
        id:           p.id,
        name:         p.name,
        nameAr:       p.nameAr,
        imageUrl:     (p as any).imageUrl ?? null,
        description:  (p as any).description ?? null,
        type:         p.type,
        categoryId:   p.categoryId,
        categoryName: cat?.nameAr ?? cat?.name ?? '',
        branches:     [],
        mergedSizes:  [],
        mergedExtras: extras
          .filter((e) => e.branchId === p.branchId)
          .map((e) => ({ name: e.name, nameAr: e.nameAr, minPrice: e.price, maxPrice: e.price, isActive: e.isActive })),
      };
      const b = branchById.get(p.branchId);
      entry.branches.push({
        branchId:   p.branchId,
        branchName: b?.nameAr ?? b?.name ?? '',
        price:      p.price,
        sizes:      p.sizes.map((s) => ({
          id:          s.id,
          productId:   s.productId,
          name:        s.name,
          nameAr:      s.nameAr,
          price:       s.price,
          sku:         s.sku,
          cost:        s.cost,
          prepTime:    s.prepTime,
          isAvailable: s.isAvailable,
        })),
        extras:     [],
      });
      merged.set(key, entry);
    }

    // Merge same-named sizes across branches while retaining the per-branch
    // lists above for availability and fulfilment decisions.
    const normalizeName = (value: string) =>
      value.trim().replace(/\s+/g, ' ').toLocaleLowerCase('ar');
    for (const entry of merged.values()) {
      const sizeGroups = new Map<string, {
        name: string;
        nameAr: string;
        minPrice: number;
        maxPrice: number;
        isAvailable: boolean;
      }>();
      for (const branch of entry.branches) {
        for (const size of branch.sizes) {
          const key = normalizeName(size.nameAr || size.name);
          const existing = sizeGroups.get(key);
          if (existing) {
            existing.minPrice = Math.min(existing.minPrice, size.price);
            existing.maxPrice = Math.max(existing.maxPrice, size.price);
            existing.isAvailable ||= size.isAvailable;
          } else {
            sizeGroups.set(key, {
              name: size.name,
              nameAr: size.nameAr,
              minPrice: size.price,
              maxPrice: size.price,
              isAvailable: size.isAvailable,
            });
          }
        }
      }
      entry.mergedSizes = Array.from(sizeGroups.values());
    }

    res.json({
      products:   Array.from(merged.values()),
      categories: categories.map((c) => ({
        id:           c.id,
        name:         c.name,
        nameAr:       c.nameAr,
        sortOrder:    c.displayOrder,
        productCount: products.filter((p) => p.categoryId === c.id).length,
      })),
      branches: branches.map((b) => ({
        id:                 b.id,
        name:               b.name,
        nameAr:             b.nameAr,
        acceptingWebOrders: b.acceptingWebOrders,
      })),
    });
  } catch (e: any) {
    console.error('unified-menu:', e);
    res.status(500).json({ error: e.message });
  }
});

// GET /api/customer/areas/all — flat list of areas with their branch info
router.get('/areas/all', async (_req, res) => {
  try {
    const areas = await prisma.area.findMany({
      include: { branch: { select: { id: true, name: true, nameAr: true, isActive: true, acceptingWebOrders: true } } },
      orderBy: { name: 'asc' },
    });
    res.json(areas.filter((a) => a.branch.isActive).map((a) => ({
      id:           a.id,
      name:         a.name,
      nameAr:       a.nameAr,
      deliveryFee:  a.deliveryFee,
      branchId:     a.branchId,
      branchName:   a.branch.nameAr || a.branch.name,
      isMainBranch: true,
      branch: {
        id:                 a.branch.id,
        name:               a.branch.name,
        nameAr:             a.branch.nameAr,
        isMain:             true,
        acceptingWebOrders: a.branch.acceptingWebOrders,
      },
    })));
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/branches/accepting
router.get('/branches/accepting', async (_req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where:   { isActive: true, acceptingWebOrders: true },
      orderBy: { name: 'asc' },
    });
    res.json(branches.map((b) => ({
      id:                 b.id,
      name:               b.name,
      nameAr:             b.nameAr,
      slug:               b.id,
      acceptingWebOrders: b.acceptingWebOrders,
      isMain:             true,
    })));
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/check-availability?areaId=...|branchId=...&productIds=a,b
router.get('/check-availability', async (req, res) => {
  try {
    const { areaId, branchId } = req.query as { areaId?: string; branchId?: string };
    let resolvedBranchId: string | null = branchId ?? null;
    let deliveryFee = 0;

    if (areaId) {
      const a = await prisma.area.findUnique({
        where: { id: areaId },
        include: { branch: true },
      });
      if (a) {
        resolvedBranchId = a.branchId;
        deliveryFee      = a.deliveryFee;
      }
    }
    if (!resolvedBranchId) {
      resolvedBranchId = await resolveBranchId(undefined);
    }
    if (!resolvedBranchId) {
      return res.json({ available: false, message: 'لا يوجد فرع مفعّل' });
    }
    const branch = await prisma.branch.findUnique({ where: { id: resolvedBranchId } });
    res.json({
      available:            branch?.acceptingWebOrders ?? false,
      message:              branch?.acceptingWebOrders ? null : 'الفرع لا يقبل طلبات الويب',
      branchId:             branch?.id,
      branchName:           branch?.nameAr ?? branch?.name,
      deliveryFee,
      unavailableProducts:  [],
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/customer/offers — active offers with their items
router.get('/offers', async (_req, res) => {
  try {
    const now = new Date().toISOString();
    const rows = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
      SELECT * FROM Offer
      WHERE isActive = 1
        AND (startDate IS NULL OR startDate <= ?)
        AND (endDate IS NULL OR endDate >= ?)
      ORDER BY displayOrder ASC, createdAt DESC
    `, now, now);
    const offers = await Promise.all((rows as any[]).map(async (o) => {
      const items = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
        SELECT * FROM OfferItem WHERE offerId = ?
      `, o.id);
      return {
        id:               o.id,
        name:             o.name,
        nameAr:           o.nameAr,
        imageUrl:         o.imageUrl,
        normalPrice:      o.normalPrice,
        offerPrice:       o.offerPrice,
        discountPercent:  o.discountPercent ?? null,
        discountAmount:   Math.round((o.normalPrice - o.offerPrice) * 100) / 100,
        startDate:        o.startDate?.toISOString?.() ?? null,
        endDate:          o.endDate?.toISOString?.() ?? null,
        isActive:         o.isActive === 1 || o.isActive === true,
        displayOrder:     o.displayOrder ?? 0,
        branchId:         o.branchId,
        items:            (items as any[]).map((i) => ({
          id:           i.id,
          offerId:      i.offerId,
          productId:    i.productId,
          productName:  i.productName,
          sizeId:       i.sizeId,
          sizeName:     i.sizeName,
          quantity:     i.quantity ?? 1,
          unitPrice:    i.unitPrice ?? null,
          totalPrice:   i.totalPrice ?? null,
        })),
      };
    }));
    res.json({ offers });
  } catch (e: any) {
    console.error('GET /customer/offers error:', e);
    res.json({ offers: [] });
  }
});

export default router;
