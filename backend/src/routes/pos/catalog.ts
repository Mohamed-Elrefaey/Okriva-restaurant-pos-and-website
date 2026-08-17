import { Router } from 'express';
import type { AuthRequest } from '../../middleware/auth';
import { prisma } from '../../db';
import { resolveBranchIdForRequest } from './_helpers';
import { fail } from '../../http-errors';
import { getIO } from '../../socket';

const router = Router();

/**
 * Resolve the active branch the POS is syncing for. Falls back to the first
 * active branch so the POS can sync before the JWT carries a branchId.
 * (posOrApiKey sets req.branch and req.user.branchId to the same branch, so
 * the shared resolver's req.branch preference gives the same answer this
 * file's local copy did.)
 */
const activeBranchId = (req: AuthRequest) => resolveBranchIdForRequest(req);

function pickString(v: unknown, fallback = ''): string {
  return typeof v === 'string' ? v : fallback;
}
function pickNumber(v: unknown, fallback = 0): number {
  const n = typeof v === 'number' ? v : Number(v);
  return Number.isFinite(n) ? n : fallback;
}
function pickBool(v: unknown, fallback = true): boolean {
  if (typeof v === 'boolean') return v;
  if (v === 0 || v === '0' || v === 'false') return false;
  if (v === 1 || v === '1' || v === 'true')  return true;
  return fallback;
}

function emitMenuUpdated(branchId: string, reason: string): void {
  getIO()?.emit('menu:updated', { branchId, reason, updatedAt: new Date().toISOString() });
}

// POST /api/pos/catalog/categories
router.post('/categories', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    for (const it of items) {
      const id = pickString(it.id);
      if (!id) continue;
      const name   = pickString(it.name   ?? it.nameAr);
      const nameAr = pickString(it.nameAr ?? it.name);
      if (!name && !nameAr) continue;
      // Only touch showOnWeb when the client actually sent it — an older POS
      // that omits the field must not republish a category hidden from the web.
      const showOnWeb = it.showOnWeb ?? it.show_on_web;
      const webFlag = showOnWeb !== undefined ? { showOnWeb: pickBool(showOnWeb, true) } : {};
      const imageUrl = pickString(it.imageUrl ?? it.image_url) || null;
      await prisma.category.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, imageUrl, branchId, ...webFlag },
        update: { name: name || nameAr, nameAr: nameAr || name, imageUrl, branchId, ...webFlag },
      });
      upserted++;
    }
    if (upserted > 0) emitMenuUpdated(branchId, 'pos-categories-synced');
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync categories:', err);
    return fail(res, err, 'routes/pos/catalog POST /categories');
  }
});

// POST /api/pos/catalog/products — skips orphan categoryIds rather than 500-ing
router.post('/products', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];

    // Resolve every referenced category in ONE query instead of a findUnique
    // per product — a 500-product sync was issuing 500 extra round trips.
    const referencedCategoryIds = [
      ...new Set(
        items
          .map((it) => pickString(it.categoryId ?? it.category_id))
          .filter((cid): cid is string => cid.length > 0),
      ),
    ];
    const existingCategoryIds = new Set(
      referencedCategoryIds.length === 0
        ? []
        : (
            await prisma.category.findMany({
              where:  { id: { in: referencedCategoryIds } },
              select: { id: true },
            })
          ).map((c) => c.id),
    );

    let upserted = 0;
    let skipped  = 0;
    for (const it of items) {
      const id = pickString(it.id);
      if (!id) continue;

      const categoryId = pickString(it.categoryId ?? it.category_id);
      if (!categoryId) { skipped++; continue; }

      // Ensure the category exists on the server (rebind it to this branch).
      if (!existingCategoryIds.has(categoryId)) { skipped++; continue; }

      const name        = pickString(it.name   ?? it.nameAr);
      const nameAr      = pickString(it.nameAr ?? it.name);
      const price       = pickNumber(it.price);
      const isActive    = pickBool(it.isActive    ?? it.is_active,    true);
      const isAvailable = pickBool(it.isAvailable ?? it.is_available, true);
      // Only touch showOnWeb when the client actually sent it — an older POS
      // that omits the field must not republish a product hidden from the web.
      const rawShowOnWeb = it.showOnWeb ?? it.show_on_web;
      const webFlag = rawShowOnWeb !== undefined ? { showOnWeb: pickBool(rawShowOnWeb, true) } : {};

      await prisma.product.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, price, branchId, categoryId, isActive, isAvailable, ...webFlag },
        update: { name: name || nameAr, nameAr: nameAr || name, price, branchId, categoryId, isActive, isAvailable, ...webFlag },
      });
      upserted++;
    }
    if (upserted > 0) emitMenuUpdated(branchId, 'pos-products-synced');
    return res.json({ success: true, count: upserted, skipped });
  } catch (err: any) {
    console.error('POS sync products:', err);
    return fail(res, err, 'routes/pos/catalog POST /products');
  }
});

// POST /api/pos/catalog/areas
router.post('/areas', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    for (const it of items) {
      const id = pickString(it.id);
      const name   = pickString(it.name   ?? it.nameAr);
      const nameAr = pickString(it.nameAr ?? it.name);
      if (!name && !nameAr) continue;
      const deliveryFee = pickNumber(it.deliveryFee ?? it.delivery_fee);
      const minOrder = pickNumber(it.minOrder ?? it.min_order);
      const estimatedTime = pickNumber(it.estimatedTime ?? it.estimated_time) || 30;
      const isActive = it.isActive ?? it.is_active ?? true;
      if (id) {
        await prisma.area.upsert({
          where:  { id },
          create: { id, name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee, minOrder, estimatedTime, isActive },
          update: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee, minOrder, estimatedTime, isActive },
        });
      } else {
        await prisma.area.upsert({
          where:  { name_branchId: { name: name || nameAr, branchId } },
          create: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee, minOrder, estimatedTime, isActive },
          update: { nameAr: nameAr || name, deliveryFee, minOrder, estimatedTime, isActive },
        });
      }
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync areas:', err);
    return fail(res, err, 'routes/pos/catalog POST /areas');
  }
});

// POST /api/pos/catalog/drivers
router.post('/drivers', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    for (const it of items) {
      const id = pickString(it.id);
      if (!id) continue;
      const name  = pickString(it.name);
      if (!name) continue;
      const phone    = pickString(it.phone) || null;
      const isActive = pickBool(it.isActive ?? it.is_active, true);
      await prisma.driver.upsert({
        where:  { id },
        create: { id, name, phone, branchId, isActive },
        update: { name, phone, branchId, isActive },
      });
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync drivers:', err);
    return fail(res, err, 'routes/pos/catalog POST /drivers');
  }
});

// POST /api/pos/catalog/extras
router.post('/extras', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    for (const it of items) {
      const id = pickString(it.id);
      if (!id) continue;
      const name   = pickString(it.name   ?? it.nameAr);
      const nameAr = pickString(it.nameAr ?? it.name);
      if (!name && !nameAr) continue;
      const price    = pickNumber(it.price);
      const isActive = pickBool(it.isActive ?? it.is_active, true);
      // Only touch showOnWeb when the client actually sent it — an older POS
      // that omits the field must not republish an extra hidden from the web.
      const rawShowOnWeb = it.showOnWeb ?? it.show_on_web;
      const webFlag = rawShowOnWeb !== undefined ? { showOnWeb: pickBool(rawShowOnWeb, true) } : {};
      await prisma.globalExtra.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, price, branchId, isActive, ...webFlag },
        update: { name: name || nameAr, nameAr: nameAr || name, price, branchId, isActive, ...webFlag },
      });
      upserted++;
    }
    if (upserted > 0) emitMenuUpdated(branchId, 'pos-extras-synced');
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync extras:', err);
    return fail(res, err, 'routes/pos/catalog POST /extras');
  }
});

export default router;
