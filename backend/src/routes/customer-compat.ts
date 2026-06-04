// Compatibility router for the existing Flutter customer_Web Dart app.
//
// The customer_Web codebase calls /api/customer/* with shapes inherited from
// the previous backend.  Reshape the new minimal data here so the Dart app
// works without modification.  This file is the only place that adapts shapes —
// once customer_Web is migrated to the new endpoints, delete it.

import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';

const prisma = new PrismaClient();
const router = Router();

// GET /api/customer/restaurant — RestaurantDetail
router.get('/restaurant', async (_req, res) => {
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
      logoUrl:             r.logoUrl,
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
    if (!branchId) return res.json({ acceptingWebOrders: false });
    const b = await prisma.branch.findUnique({
      where:  { id: branchId },
      select: { acceptingWebOrders: true },
    });
    // isPosConnected: legacy field the customer-web Dart code ANDs with
    // acceptingWebOrders to gate the checkout. The new backend has no POS-
    // presence concept, so report true — the toggle is the only gate.
    res.json({
      acceptingWebOrders: b?.acceptingWebOrders ?? false,
      isPosConnected:     true,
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
      orderBy: { name: 'asc' },
    });
    const products = await prisma.product.findMany({
      where:   { branchId: { in: branchIds }, isActive: true },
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
      categoryId: string;
      categoryName: string;
      branches: Array<{ branchId: string; branchName: string; price: number; sizes: any[]; extras: any[] }>;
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
        categoryId:   p.categoryId,
        categoryName: cat?.nameAr ?? cat?.name ?? '',
        branches:     [],
        mergedExtras: extras
          .filter((e) => e.branchId === p.branchId)
          .map((e) => ({ name: e.name, nameAr: e.nameAr, minPrice: e.price, maxPrice: e.price, isActive: e.isActive })),
      };
      const b = branchById.get(p.branchId);
      entry.branches.push({
        branchId:   p.branchId,
        branchName: b?.nameAr ?? b?.name ?? '',
        price:      p.price,
        sizes:      [],
        extras:     [],
      });
      merged.set(key, entry);
    }

    res.json({
      products:   Array.from(merged.values()),
      categories: categories.map((c) => ({
        id:           c.id,
        name:         c.name,
        nameAr:       c.nameAr,
        sortOrder:    0,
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

// GET /api/customer/offers — no Offer model in the new schema
router.get('/offers', (_req, res) => res.json({ offers: [] }));

export default router;
