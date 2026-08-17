import { Router, Request } from 'express';
import { getIO } from '../../socket';
import { prisma } from '../../db';
import { resolveBranchIdFromHeader } from '../_helpers';
import { fail } from '../../http-errors';

const router = Router();

/**
 * GET /api/admin/web-visibility
 *
 * The full catalog tree for the active branch, deliberately unfiltered: the POS
 * screen must be able to show and restore rows that are hidden from the web
 * (showOnWeb=false) as well as rows deactivated on the POS itself (isActive=false).
 */
router.get('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) {
      return res.json({
        branchId: null,
        categories: [],
        extras: [],
        summary: {
          categories: 0, categoriesOnWeb: 0,
          products: 0, productsOnWeb: 0,
          sizes: 0, sizesOnWeb: 0,
          extras: 0, extrasOnWeb: 0,
        },
      });
    }

    const [categoryRows, extraRows] = await Promise.all([
      prisma.category.findMany({
        where: { branchId },
        orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
        include: {
          products: {
            orderBy: { name: 'asc' },
            include: { sizes: { orderBy: { price: 'asc' } } },
          },
        },
      }),
      prisma.globalExtra.findMany({
        where: { branchId },
        orderBy: { name: 'asc' },
      }),
    ]);

    const categories = categoryRows.map((c) => ({
      id:           c.id,
      name:         c.name,
      nameAr:       c.nameAr,
      imageUrl:     c.imageUrl,
      displayOrder: c.displayOrder,
      isActive:     c.isActive,
      showOnWeb:    c.showOnWeb,
      products: c.products.map((p) => ({
        id:          p.id,
        name:        p.name,
        nameAr:      p.nameAr,
        price:       p.price,
        imageUrl:    p.imageUrl,
        isActive:    p.isActive,
        isAvailable: p.isAvailable,
        showOnWeb:   p.showOnWeb,
        sizes: p.sizes.map((s) => ({
          id:          s.id,
          name:        s.name,
          nameAr:      s.nameAr,
          price:       s.price,
          isAvailable: s.isAvailable,
          showOnWeb:   s.showOnWeb,
        })),
      })),
    }));

    const extras = extraRows.map((e) => ({
      id:        e.id,
      name:      e.name,
      nameAr:    e.nameAr,
      price:     e.price,
      isActive:  e.isActive,
      showOnWeb: e.showOnWeb,
    }));

    const allProducts = categories.flatMap((c) => c.products);
    const allSizes    = allProducts.flatMap((p) => p.sizes);

    return res.json({
      branchId,
      categories,
      extras,
      summary: {
        categories:      categories.length,
        categoriesOnWeb: categories.filter((c) => c.showOnWeb).length,
        products:        allProducts.length,
        productsOnWeb:   allProducts.filter((p) => p.showOnWeb).length,
        sizes:           allSizes.length,
        sizesOnWeb:      allSizes.filter((s) => s.showOnWeb).length,
        extras:          extras.length,
        extrasOnWeb:     extras.filter((e) => e.showOnWeb).length,
      },
    });
  } catch (err: any) {
    console.error('GET /admin/web-visibility:', err);
    return fail(res, err, 'routes/admin/web-visibility GET /');
  }
});

type VisibilityType = 'category' | 'product' | 'size' | 'extra';
const VISIBILITY_TYPES: VisibilityType[] = ['category', 'product', 'size', 'extra'];
const MAX_ITEMS = 2000;

/**
 * PATCH /api/admin/web-visibility
 * Body: { items: [{ type: 'category'|'product'|'size'|'extra', id, showOnWeb }] }
 *
 * Grouped into at most 8 branch-scoped updateMany calls inside one transaction,
 * so a bulk "hide this whole category" is a single atomic request.
 */
router.patch('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No branch resolved' });

    const items = req.body?.items;
    if (!Array.isArray(items)) {
      return res.status(400).json({ error: 'items must be an array' });
    }
    if (items.length > MAX_ITEMS) {
      return res.status(400).json({ error: `Too many items (max ${MAX_ITEMS})` });
    }
    if (items.length === 0) return res.json({ success: true, updated: 0 });

    // Bucket by (type, value) so each combination becomes one updateMany.
    const buckets = new Map<string, { type: VisibilityType; value: boolean; ids: string[] }>();
    for (const item of items) {
      const type = item?.type;
      const id = item?.id;
      const value = item?.showOnWeb;
      if (!VISIBILITY_TYPES.includes(type)) {
        return res.status(400).json({ error: `Invalid type: ${String(type)}` });
      }
      if (typeof id !== 'string' || id.length === 0) {
        return res.status(400).json({ error: 'Each item needs a string id' });
      }
      if (typeof value !== 'boolean') {
        return res.status(400).json({ error: 'showOnWeb must be a boolean' });
      }
      const key = `${type}:${value}`;
      const bucket = buckets.get(key) ?? { type, value, ids: [] };
      bucket.ids.push(id);
      buckets.set(key, bucket);
    }

    // Every where clause is branch-scoped so a token cannot reach another branch.
    const operations = Array.from(buckets.values()).map(({ type, value, ids }) => {
      const data = { showOnWeb: value };
      switch (type) {
        case 'category':
          return prisma.category.updateMany({ where: { id: { in: ids }, branchId }, data });
        case 'product':
          return prisma.product.updateMany({ where: { id: { in: ids }, branchId }, data });
        case 'extra':
          return prisma.globalExtra.updateMany({ where: { id: { in: ids }, branchId }, data });
        case 'size':
          return prisma.productSize.updateMany({
            where: { id: { in: ids }, product: { branchId } },
            data,
          });
      }
    });

    const results = await prisma.$transaction(operations);
    const updated = results.reduce((sum, r) => sum + r.count, 0);

    // Nudge open customer tabs to refetch instead of waiting out their 120s poll.
    try {
      getIO()?.emit('menu:updated', { branchId, reason: 'web-visibility' });
    } catch (_) { /* socket not initialised — non-fatal */ }

    return res.json({ success: true, updated });
  } catch (err: any) {
    console.error('PATCH /admin/web-visibility:', err);
    return fail(res, err, 'routes/admin/web-visibility PATCH /');
  }
});

export default router;
