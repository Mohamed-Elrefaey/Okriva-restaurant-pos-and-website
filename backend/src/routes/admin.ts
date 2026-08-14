import { Router, Request } from 'express';
import { PrismaClient } from '@prisma/client';
import { emitWebOrdersStatusChanged, getIO } from '../socket';
import crypto from 'crypto';
import path from 'path';
import fs from 'fs';
import { requireRoles } from '../middleware/auth';

const prisma = new PrismaClient();
const router = Router();

async function defaultBranchId(): Promise<string | null> {
  const b = await prisma.branch.findFirst({
    where: { isActive: true },
    select: { id: true },
    orderBy: { name: 'asc' },
  });
  return b?.id ?? null;
}

/** Resolve branchId from X-Branch-Id header first (validated), then default. */
async function resolveBranchId(req: Request): Promise<string | null> {
  const headerId = req.headers['x-branch-id'] as string | undefined;
  if (headerId) {
    const b = await prisma.branch.findUnique({ where: { id: headerId }, select: { id: true } });
    if (b) return b.id;
  }
  return defaultBranchId();
}

// ── Products ──────────────────────────────────────────────────────────────

router.get('/products', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const products = await prisma.product.findMany({
      where: { branchId },
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
      },
      orderBy: { name: 'asc' },
    });
    return res.json(products);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/products', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, description, imageUrl, type, price, cost, prepTime, categoryId, isActive, isAvailable, sizes } = req.body;

    const sizesList: any[] = Array.isArray(sizes) ? sizes : [];

    const product = await prisma.product.create({
      data: {
        name,
        nameAr,
        description:  description  || null,
        imageUrl:     imageUrl     || null,
        type:         type === 'WEIGHT' ? 'WEIGHT' : 'FIXED',
        price:        Number(price ?? 0),
        cost:         Number(cost ?? 0),
        prepTime:     Number(prepTime ?? 15),
        categoryId,
        branchId,
        isActive:     isActive    ?? true,
        isAvailable:  isAvailable ?? true,
        sizes: sizesList.length > 0 ? {
          create: sizesList
            .filter((s: any) => s?.name || s?.nameAr)
            .map((s: any) => ({
              name:        s.name    || s.nameAr || '',
              nameAr:      s.nameAr  || s.name   || '',
              price:       Number(s.price ?? 0),
              sku:         s.sku     ?? null,
              cost:        Number(s.cost ?? 0),
              prepTime:    Number(s.prepTime ?? 15),
              isAvailable: s.isAvailable ?? true,
            })),
        } : undefined,
      },
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
      },
    });
    return res.status(201).json(product);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/products/:id', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, description, imageUrl, type, price, cost, prepTime, categoryId, isActive, isAvailable, sizes } = req.body;

    const sizesList: any[] = Array.isArray(sizes) ? sizes : [];

    // Delete existing sizes then create new ones (replace strategy)
    await prisma.productSize.deleteMany({ where: { productId: req.params.id } });

    const product = await prisma.product.update({
      where: { id: req.params.id },
      data: {
        name,
        nameAr,
        description:  description  !== undefined ? (description || null) : undefined,
        imageUrl:     imageUrl     !== undefined ? (imageUrl    || null) : undefined,
        type:         type         !== undefined ? (type === 'WEIGHT' ? 'WEIGHT' : 'FIXED') : undefined,
        price:        price        !== undefined ? Number(price) : undefined,
        cost:         cost         !== undefined ? Number(cost)  : undefined,
        prepTime:     prepTime     !== undefined ? Number(prepTime) : undefined,
        categoryId,
        branchId,
        isActive,
        isAvailable,
        sizes: sizesList.length > 0 ? {
          create: sizesList
            .filter((s: any) => s?.name || s?.nameAr)
            .map((s: any) => ({
              name:        s.name    || s.nameAr || '',
              nameAr:      s.nameAr  || s.name   || '',
              price:       Number(s.price ?? 0),
              sku:         s.sku     ?? null,
              cost:        Number(s.cost ?? 0),
              prepTime:    Number(s.prepTime ?? 15),
              isAvailable: s.isAvailable ?? true,
            })),
        } : undefined,
      },
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
      },
    });
    return res.json(product);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/products/:id', async (req: Request, res) => {
  try {
    await prisma.product.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Categories ────────────────────────────────────────────────────────────

router.get('/categories', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const categories = await prisma.category.findMany({
      where: { branchId },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    const withOrder = categories.map((c) => ({ ...c, orderIndex: c.displayOrder }));
    return res.json(withOrder);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/categories', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, orderIndex } = req.body;
    let displayOrder = Number.isFinite(orderIndex) ? Number(orderIndex) : undefined;
    if (displayOrder === undefined) {
      const last = await prisma.category.findFirst({
        where: { branchId },
        orderBy: { displayOrder: 'desc' },
        select: { displayOrder: true },
      });
      displayOrder = (last?.displayOrder ?? 0) + 1;
    }
    const category = await prisma.category.create({
      data: { name, nameAr, branchId, displayOrder },
    });
    return res.status(201).json({ ...category, orderIndex: category.displayOrder });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// Batch-persist a new drag-and-drop order for categories.
// Body: { orderedIds: string[] } — index in the array becomes the new displayOrder.
// NOTE: must be registered before PUT /categories/:id, otherwise Express would
// match "reorder" as the :id param and this route would never be reached.
router.put('/categories/reorder', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { orderedIds } = req.body as { orderedIds?: string[] };
    if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
      return res.status(400).json({ error: 'orderedIds is required' });
    }
    await prisma.$transaction(
      orderedIds.map((id, index) =>
        prisma.category.update({
          where: { id },
          data: { displayOrder: index },
        }),
      ),
    );
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/categories/:id', async (req: Request, res) => {
  try {
    const { name, nameAr, orderIndex } = req.body;
    const category = await prisma.category.update({
      where: { id: req.params.id },
      data: {
        name,
        nameAr,
        ...(Number.isFinite(orderIndex) ? { displayOrder: Number(orderIndex) } : {}),
      },
    });
    return res.json({ ...category, orderIndex: category.displayOrder });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/categories/:id', async (req: Request, res) => {
  try {
    await prisma.category.delete({ where: { id: req.params.id } });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Areas ─────────────────────────────────────────────────────────────────

router.get('/areas', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(areas);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/areas', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, deliveryFee } = req.body;
    if (!name) return res.status(400).json({ error: 'name is required' });
    // Upsert by (name, branchId) to prevent duplicates
    const area = await prisma.area.upsert({
      where: { name_branchId: { name, branchId } },
      create: { name, nameAr: nameAr || name, deliveryFee: Number(deliveryFee ?? 0), branchId },
      update: { nameAr: nameAr || name, deliveryFee: Number(deliveryFee ?? 0) },
    });
    return res.status(201).json(area);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/areas/:id', async (req: Request, res) => {
  try {
    const { name, nameAr, deliveryFee } = req.body;
    const area = await prisma.area.update({
      where: { id: req.params.id },
      data: { name, nameAr, deliveryFee: deliveryFee ? Number(deliveryFee) : undefined },
    });
    return res.json(area);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/areas/:id', async (req: Request, res) => {
  try {
    await prisma.customerAddress.updateMany({ where: { areaId: req.params.id }, data: { areaId: null } });
    await prisma.area.delete({ where: { id: req.params.id } });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Drivers ───────────────────────────────────────────────────────────────

router.get('/drivers', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const drivers = await prisma.driver.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(drivers);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/drivers', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, phone, isActive } = req.body;
    const driver = await prisma.driver.create({
      data: { name, phone, branchId, isActive: isActive ?? true },
    });
    return res.status(201).json(driver);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/drivers/:id', async (req: Request, res) => {
  try {
    const { name, phone, isActive } = req.body;
    const driver = await prisma.driver.update({
      where: { id: req.params.id },
      data: { name, phone, isActive },
    });
    return res.json(driver);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/drivers/:id', async (req: Request, res) => {
  try {
    await prisma.driver.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Extras ────────────────────────────────────────────────────────────────

router.get('/extras', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.json([]);
    const extras = await prisma.globalExtra.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(extras);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/extras', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, price, isActive } = req.body;
    const extra = await prisma.globalExtra.create({
      data: { name, nameAr, price: Number(price ?? 0), branchId, isActive: isActive ?? true },
    });
    return res.status(201).json(extra);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/extras/:id', async (req: Request, res) => {
  try {
    const { name, nameAr, price, isActive } = req.body;
    const extra = await prisma.globalExtra.update({
      where: { id: req.params.id },
      data: { name, nameAr, price: price ? Number(price) : undefined, isActive },
    });
    return res.json(extra);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/extras/:id', async (req: Request, res) => {
  try {
    await prisma.globalExtra.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Settings ──────────────────────────────────────────────────────────────

function generateSlug(name: string): string {
  const base = name
    .toLowerCase()
    .replace(/[^a-z0-9\s-]/g, '')
    .replace(/\s+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 30);
  return base || `restaurant-${Date.now().toString(36)}`;
}

router.get('/settings', async (_req: Request, res) => {
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true }, orderBy: { name: 'asc' } } },
    });
    if (!r) {
      // No restaurant configured yet — return empty settings
      return res.json({
        id: null,
        name: '',
        nameAr: '',
        slug: '',
        logoUrl: null,
        phones: [],
        acceptingWebOrders: false,
      });
    }
    const b = r.branches[0] ?? null;
    res.json({
      id: r.id,
      name: r.name,
      nameAr: r.nameAr,
      slug: r.slug,
      logoUrl: r.logoUrl,
      phones: r.phones ? JSON.parse(r.phones) : [],
      acceptingWebOrders: b?.acceptingWebOrders ?? false,
    });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/settings', async (req: Request, res) => {
  try {
    const { name, nameAr, slug, phones } = req.body;
    const r = await prisma.restaurant.findFirst();

    // No restaurant yet — create one with the provided data
    if (!r) {
      const finalSlug = slug || (name ? generateSlug(name) : `restaurant-${Date.now().toString(36)}`);

      // Validate slug uniqueness
      const slugRegex = /^[a-z0-9-]{1,30}$/;
      if (!slugRegex.test(finalSlug)) {
        return res.status(400).json({ error: 'Short URL must be 1-30 characters: lowercase letters, numbers, hyphens only' });
      }
      const existing = await prisma.restaurant.findUnique({ where: { slug: finalSlug } });
      if (existing) {
        return res.status(409).json({ error: 'Short URL already taken' });
      }

      const created = await prisma.restaurant.create({
        data: {
          name: name || '',
          nameAr: nameAr || '',
          slug: finalSlug,
          phones: phones ? JSON.stringify(phones) : null,
        },
      });
      return res.status(201).json({
        id: created.id,
        name: created.name,
        nameAr: created.nameAr,
        slug: created.slug,
        logoUrl: created.logoUrl,
        phones: created.phones ? JSON.parse(created.phones) : [],
      });
    }

    // Validate slug uniqueness if changed
    if (slug !== undefined && slug !== r.slug) {
      const slugRegex = /^[a-z0-9-]{1,30}$/;
      if (!slugRegex.test(slug)) {
        return res.status(400).json({ error: 'Short URL must be 1-30 characters: lowercase letters, numbers, hyphens only' });
      }
      const existing = await prisma.restaurant.findUnique({ where: { slug } });
      if (existing) {
        return res.status(409).json({ error: 'Short URL already taken by another restaurant' });
      }
    }

    const updated = await prisma.restaurant.update({
      where: { id: r.id },
      data: {
        name: name !== undefined ? name : r.name,
        nameAr: nameAr !== undefined ? nameAr : r.nameAr,
        slug: slug !== undefined ? slug : r.slug,
        phones: phones ? JSON.stringify(phones) : undefined,
      },
    });
    return res.json({
      id: updated.id,
      name: updated.name,
      nameAr: updated.nameAr,
      slug: updated.slug,
      logoUrl: updated.logoUrl,
      phones: updated.phones ? JSON.parse(updated.phones) : [],
    });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/toggle-web-orders', async (req: Request, res) => {
  try {
    const accepting = req.body?.accepting === true || req.body?.acceptingWebOrders === true;
    const b = await prisma.branch.findFirst({ where: { isActive: true }, orderBy: { name: 'asc' } });
    if (!b) return res.status(400).json({ error: 'No active branch' });
    const updated = await prisma.branch.update({
      where: { id: b.id },
      data: { acceptingWebOrders: accepting },
    });
    console.log(`🔄 Web orders toggled to: ${updated.acceptingWebOrders ? '✅' : '❌'} for branch ${b.name} (${b.id})`);

    // Broadcast via cache-based helper (instant, no DB round-trip).
    emitWebOrdersStatusChanged(b.id, updated.acceptingWebOrders);
    return res.json({ acceptingWebOrders: updated.acceptingWebOrders });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.get('/web-orders-status', async (_req: Request, res) => {
  try {
    const b = await prisma.branch.findFirst({
      where: { isActive: true },
      select: { acceptingWebOrders: true, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json({
      acceptingWebOrders: b?.acceptingWebOrders ?? false,
      isActive: b?.isActive ?? false,
    });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Orders ────────────────────────────────────────────────────────────────

router.post('/orders', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchId(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { items, customer, type, total, notes, paymentMethod } = req.body;
    const order = await prisma.order.create({
      data: {
        branch: { connect: { id: branchId } },
        type: type ?? 'PICKUP',
        status: 'NEW',
        total: Number(total ?? 0),
        notes,
        paymentMethod,
        customer: customer ? {
          connectOrCreate: {
            where: { phone: customer.phone ?? '' },
            create: { name: customer.name ?? '', phone: customer.phone ?? '', branch: { connect: { id: branchId } } },
          },
        } : undefined,
        items: items ? {
          create: items.map((item: any) => ({
            productId: item.productId,
            productName: item.productName,
            quantity: Number(item.quantity ?? 1),
            unitPrice: Number(item.unitPrice ?? 0),
            totalPrice: Number(item.totalPrice ?? 0),
          })),
        } : undefined,
      },
      include: { items: true, customer: true },
    });
    return res.status(201).json(order);
  } catch (err: any) {
      return res.status(500).json({ error: err.message });
    }
  }
);

// ── Admin: Offers ──────────────────────────────────────────────────────────

router.get('/offers', async (_req: Request, res) => {
  try {
    const rows = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
      SELECT * FROM Offer ORDER BY displayOrder ASC, createdAt DESC
    `);
    const offers = await Promise.all((rows as any[]).map(async (o) => {
      const items = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
        SELECT * FROM OfferItem WHERE offerId = ?
      `, o.id);
      return {
        id: o.id, name: o.name, nameAr: o.nameAr, imageUrl: o.imageUrl,
        normalPrice: o.normalPrice, offerPrice: o.offerPrice,
        discountPercent: o.discountPercent ?? null,
        discountAmount: Math.round((o.normalPrice - o.offerPrice) * 100) / 100,
        startDate: o.startDate?.toISOString?.() ?? null,
        endDate: o.endDate?.toISOString?.() ?? null,
        isActive: o.isActive === 1 || o.isActive === true,
        displayOrder: o.displayOrder ?? 0, branchId: o.branchId,
        items: (items as any[]).map((i) => ({
          id: i.id, offerId: i.offerId, productId: i.productId,
          productName: i.productName, sizeId: i.sizeId, sizeName: i.sizeName,
          quantity: i.quantity ?? 1, unitPrice: i.unitPrice ?? null,
          totalPrice: i.totalPrice ?? null,
        })),
      };
    }));
    return res.json(offers);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/offers', async (req: Request, res) => {
  try {
    const { name, nameAr, imageUrl, normalPrice, offerPrice, discountPercent,
            startDate, endDate, isActive, displayOrder, branchId, items } = req.body;
    const branch = await prisma.branch.findFirst({ where: { isActive: true } });
    const bid = branchId || branch?.id;
    if (!bid) return res.status(400).json({ error: 'No branch' });

    const oid = crypto.randomUUID();
    await prisma.$executeRawUnsafe(`
      INSERT INTO Offer (id, name, nameAr, imageUrl, normalPrice, offerPrice,
        discountPercent, startDate, endDate, isActive, displayOrder, branchId, createdAt, updatedAt)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, datetime('now'), datetime('now'))
    `, oid, name, nameAr, imageUrl ?? null, normalPrice, offerPrice,
       discountPercent ?? null, startDate ?? null, endDate ?? null,
       isActive ?? true, displayOrder ?? 0, bid);

    if (items && Array.isArray(items)) {
      for (const item of items) {
        const iid = crypto.randomUUID();
        await prisma.$executeRawUnsafe(`
          INSERT INTO OfferItem (id, offerId, productId, productName, sizeId,
            sizeName, quantity, unitPrice, totalPrice)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        `, iid, oid, item.productId, item.productName ?? null,
           item.sizeId ?? null, item.sizeName ?? null,
           item.quantity ?? 1, item.unitPrice ?? null, item.totalPrice ?? null);
      }
    }

    return res.json({ id: oid, success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/offers/:id', async (req: Request, res) => {
  try {
    const { id } = req.params;
    const { name, nameAr, imageUrl, normalPrice, offerPrice, discountPercent,
            startDate, endDate, isActive, displayOrder, branchId, items } = req.body;

    await prisma.$executeRawUnsafe(`
      UPDATE Offer SET name=?, nameAr=?, imageUrl=?, normalPrice=?, offerPrice=?,
        discountPercent=?, startDate=?, endDate=?, isActive=?, displayOrder=?,
        branchId=?, updatedAt=datetime('now')
      WHERE id=?
    `, name, nameAr, imageUrl ?? null, normalPrice, offerPrice,
       discountPercent ?? null, startDate ?? null, endDate ?? null,
       isActive ?? true, displayOrder ?? 0, branchId ?? '', id);

    // Replace items: delete old, insert new
    await prisma.$executeRawUnsafe(`DELETE FROM OfferItem WHERE offerId=?`, id);
    if (items && Array.isArray(items)) {
      for (const item of items) {
        const iid = crypto.randomUUID();
        await prisma.$executeRawUnsafe(`
          INSERT INTO OfferItem (id, offerId, productId, productName, sizeId,
            sizeName, quantity, unitPrice, totalPrice)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        `, iid, id, item.productId, item.productName ?? null,
           item.sizeId ?? null, item.sizeName ?? null,
           item.quantity ?? 1, item.unitPrice ?? null, item.totalPrice ?? null);
      }
    }

    return res.json({ id, success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/offers/:id', async (req: Request, res) => {
  try {
    await prisma.$executeRawUnsafe(`DELETE FROM OfferItem WHERE offerId=?`, req.params.id);
    await prisma.$executeRawUnsafe(`DELETE FROM Offer WHERE id=?`, req.params.id);
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/offers/:id/toggle', async (req: Request, res) => {
  try {
    const curr = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
      SELECT isActive FROM Offer WHERE id=?
    `, req.params.id);
    const active = !((curr as any[])[0]?.isActive === 1 || (curr as any[])[0]?.isActive === true);
    await prisma.$executeRawUnsafe(`
      UPDATE Offer SET isActive=?, updatedAt=datetime('now') WHERE id=?
    `, active ? 1 : 0, req.params.id);
    return res.json({ id: req.params.id, isActive: active });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Admin: Slides ──────────────────────────────────────────────────────────

router.get('/slides', async (_req: Request, res) => {
  try {
    const slides = await prisma.slide.findMany({
      orderBy: { displayOrder: 'asc' },
    });
    return res.json(slides);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/slides', async (req: Request, res) => {
  try {
    const { imageUrl, displayOrder, isActive } = req.body;
    const slide = await prisma.slide.create({
      data: {
        imageUrl,
        displayOrder: displayOrder ?? 0,
        isActive: isActive ?? true,
      },
    });
    return res.status(201).json(slide);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.put('/slides/:id', async (req: Request, res) => {
  try {
    const { imageUrl, displayOrder, isActive } = req.body;
    const slide = await prisma.slide.update({
      where: { id: req.params.id },
      data: {
        ...(imageUrl !== undefined && { imageUrl }),
        ...(displayOrder !== undefined && { displayOrder }),
        ...(isActive !== undefined && { isActive }),
      },
    });
    return res.json(slide);
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.delete('/slides/:id', async (req: Request, res) => {
  try {
    await prisma.slide.delete({ where: { id: req.params.id } });
    return res.json({ success: true });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

// ── Reset Data (Danger Zone) ──────────────────────────────────────────────

const RESET_VERSION_PATH = path.join(__dirname, '../../data/reset_version.json');

function getResetVersion(): string {
  try {
    if (fs.existsSync(RESET_VERSION_PATH)) {
      const data = JSON.parse(fs.readFileSync(RESET_VERSION_PATH, 'utf-8'));
      return String(data.version || '');
    }
  } catch {}
  return '';
}

function writeResetVersion(): void {
  try {
    const dir = path.dirname(RESET_VERSION_PATH);
    if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
    const version = Date.now().toString(36);
    fs.writeFileSync(RESET_VERSION_PATH, JSON.stringify({ version }));
  } catch {}
}

router.get('/reset-data/version', (_req, res) => {
  return res.json({ version: getResetVersion() || '0' });
});

router.get('/reset-data/counts', async (_req, res) => {
  try {
    const [orders, customers, areas, products, categories, drivers,
      extras, offers, slides, shifts, addresses] = await Promise.all([
      prisma.order.count(),
      prisma.customer.count(),
      prisma.area.count(),
      prisma.product.count(),
      prisma.category.count(),
      prisma.driver.count(),
      prisma.globalExtra.count(),
      prisma.offer.count(),
      prisma.slide.count(),
      prisma.shift.count(),
      prisma.customerAddress.count(),
    ]);
    return res.json({
      orders, customers, areas, products, categories, drivers,
      extras, offers, slides, shifts, addresses,
      total: orders + customers + areas + products + categories +
             drivers + extras + offers + slides + shifts + addresses,
    });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

router.post('/reset-data', requireRoles('DEVELOPER'), async (_req, res) => {
  try {
    const counts = await Promise.all([
      prisma.orderItem.count(),
      prisma.order.count(),
      prisma.shift.count(),
      prisma.customerAddress.count(),
      prisma.customer.count(),
      prisma.area.count(),
      prisma.driver.count(),
      prisma.globalExtra.count(),
      prisma.offerItem.count(),
      prisma.offer.count(),
      prisma.product.count(),
      prisma.category.count(),
      prisma.slide.count(),
    ]);

    const [
      orderItemCount, orderCount, shiftCount, addressCount, customerCount,
      areaCount, driverCount, extraCount, offerItemCount, offerCount,
      productCount, categoryCount, slideCount,
    ] = counts;

    // Delete in child-to-parent order
    await prisma.orderItem.deleteMany();
    await prisma.offerItem.deleteMany();
    await prisma.order.deleteMany();
    await prisma.shift.deleteMany();
    await prisma.customerAddress.deleteMany();
    await prisma.customer.deleteMany();
    await prisma.area.deleteMany();
    await prisma.driver.deleteMany();
    await prisma.globalExtra.deleteMany();
    await prisma.offer.deleteMany();
    await prisma.product.deleteMany();
    await prisma.category.deleteMany();
    await prisma.slide.deleteMany();

    // Reset auto-increment counters (SQLite)
    await prisma.$executeRawUnsafe("DELETE FROM sqlite_sequence");

    // Persist reset version marker for offline/startup detection
    writeResetVersion();

    // Notify all connected POS clients to clear their local cache
    try {
      const io = getIO();
      if (io) {
        io.emit('system:reset', {
          timestamp: new Date().toISOString(),
          message: 'تم إعادة ضبط النظام — يرجى تحديث البيانات',
        });
        console.log('📡 system:reset event sent to all connected clients');
      }
    } catch (_) {
      // Socket notification is best-effort
    }

    return res.json({
      success: true,
      deleted: {
        orderItems: orderItemCount,
        orders: orderCount,
        shifts: shiftCount,
        addresses: addressCount,
        customers: customerCount,
        areas: areaCount,
        drivers: driverCount,
        extras: extraCount,
        offerItems: offerItemCount,
        offers: offerCount,
        products: productCount,
        categories: categoryCount,
        slides: slideCount,
        total: counts.reduce((a, b) => a + b, 0),
      },
    });
  } catch (err: any) {
    return res.status(500).json({ error: err.message });
  }
});

export default router;
