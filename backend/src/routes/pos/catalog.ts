import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import type { AuthRequest } from '../../middleware/auth';

const prisma = new PrismaClient();
const router = Router();

/**
 * Resolve the active branch the JWT user is operating on.  Falls back to the
 * first active branch so the POS can sync before the JWT carries a branchId.
 */
async function activeBranchId(req: AuthRequest): Promise<string | null> {
  if (req.user?.branchId) {
    const hit = await prisma.branch.findFirst({
      where: { id: req.user.branchId, isActive: true },
      select: { id: true },
    });
    if (hit) return hit.id;
  }
  const any = await prisma.branch.findFirst({
    where: { isActive: true },
    select: { id: true },
  });
  return any?.id ?? null;
}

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
      await prisma.category.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, branchId },
        update: { name: name || nameAr, nameAr: nameAr || name, branchId },
      });
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync categories:', err);
    return res.status(500).json({ error: err.message });
  }
});

// POST /api/pos/catalog/products — skips orphan categoryIds rather than 500-ing
router.post('/products', async (req: AuthRequest, res) => {
  try {
    const branchId = await activeBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    let skipped  = 0;
    for (const it of items) {
      const id = pickString(it.id);
      if (!id) continue;

      const categoryId = pickString(it.categoryId ?? it.category_id);
      if (!categoryId) { skipped++; continue; }

      // Ensure the category exists on the server (rebind it to this branch).
      const cat = await prisma.category.findUnique({ where: { id: categoryId } });
      if (!cat) { skipped++; continue; }

      const name        = pickString(it.name   ?? it.nameAr);
      const nameAr      = pickString(it.nameAr ?? it.name);
      const price       = pickNumber(it.price);
      const isActive    = pickBool(it.isActive    ?? it.is_active,    true);
      const isAvailable = pickBool(it.isAvailable ?? it.is_available, true);

      await prisma.product.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, price, branchId, categoryId, isActive, isAvailable },
        update: { name: name || nameAr, nameAr: nameAr || name, price, branchId, categoryId, isActive, isAvailable },
      });
      upserted++;
    }
    return res.json({ success: true, count: upserted, skipped });
  } catch (err: any) {
    console.error('POS sync products:', err);
    return res.status(500).json({ error: err.message });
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
      if (id) {
        await prisma.area.upsert({
          where:  { id },
          create: { id, name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
          update: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
        });
      } else {
        await prisma.area.upsert({
          where:  { name_branchId: { name: name || nameAr, branchId } },
          create: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
          update: { nameAr: nameAr || name, deliveryFee },
        });
      }
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync areas:', err);
    return res.status(500).json({ error: err.message });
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
    return res.status(500).json({ error: err.message });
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
      await prisma.globalExtra.upsert({
        where:  { id },
        create: { id, name: name || nameAr, nameAr: nameAr || name, price, branchId, isActive },
        update: { name: name || nameAr, nameAr: nameAr || name, price, branchId, isActive },
      });
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS sync extras:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
