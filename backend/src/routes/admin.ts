import { Router, Request } from 'express';
import { emitWebOrdersStatusChanged, getIO } from '../socket';
import crypto from 'crypto';
import path from 'path';
import fs from 'fs';
import { requireRoles } from '../middleware/auth';
import { prisma } from '../db';
import { resolveBranchIdFromHeader } from './_helpers';
import { fail } from '../http-errors';

const router = Router();

function emitMenuUpdated(branchId: string, reason: string): void {
  getIO()?.emit('menu:updated', { branchId, reason, updatedAt: new Date().toISOString() });
}

// ── Products ──────────────────────────────────────────────────────────────

router.get('/products', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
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
    return fail(res, err, 'routes/admin GET /products');
  }
});

router.post('/products', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, description, imageUrl, type, price, cost, prepTime, categoryId, isActive, isAvailable, showOnWeb, sizes } = req.body;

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
        showOnWeb:    showOnWeb   ?? true,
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
              showOnWeb:   s.showOnWeb   ?? true,
            })),
        } : undefined,
      },
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
      },
    });
    emitMenuUpdated(branchId, 'product-created');
    return res.status(201).json(product);
  } catch (err: any) {
    return fail(res, err, 'routes/admin POST /products');
  }
});

router.put('/products/:id', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, description, imageUrl, type, price, cost, prepTime, categoryId, isActive, isAvailable, showOnWeb, sizes } = req.body;

    const sizesList: any[] = Array.isArray(sizes) ? sizes : [];
    const incomingSizes = sizesList.filter((s: any) => s?.name || s?.nameAr);

    // Reconcile sizes by id instead of delete-then-recreate. The old replace
    // strategy regenerated every ProductSize.id on each save and reset flags the
    // payload doesn't carry (notably showOnWeb) back to their defaults — so an
    // unrelated price edit silently republished sizes the admin had hidden.
    // Note the POS assigns timestamp ids to sizes added in the form, so only ids
    // that actually exist in the DB count as updates; the rest are creates.
    const existingSizes = await prisma.productSize.findMany({
      where: { productId: req.params.id },
      select: { id: true },
    });
    const existingIds = new Set(existingSizes.map((s) => s.id));
    const keptIds = new Set(
      incomingSizes.map((s: any) => s?.id).filter((id: any) => typeof id === 'string' && existingIds.has(id)),
    );

    const sizeOps: any[] = [];
    for (const s of incomingSizes) {
      const base = {
        name:     s.name   || s.nameAr || '',
        nameAr:   s.nameAr || s.name   || '',
        price:    Number(s.price ?? 0),
        sku:      s.sku    ?? null,
        cost:     Number(s.cost ?? 0),
        prepTime: Number(s.prepTime ?? 15),
      };
      if (typeof s.id === 'string' && existingIds.has(s.id)) {
        sizeOps.push(
          prisma.productSize.update({
            where: { id: s.id },
            data: {
              ...base,
              // Only overwrite the flags when the caller actually sent them.
              isAvailable: s.isAvailable !== undefined ? s.isAvailable : undefined,
              showOnWeb:   s.showOnWeb   !== undefined ? s.showOnWeb   : undefined,
            },
          }),
        );
      } else {
        sizeOps.push(
          prisma.productSize.create({
            data: {
              ...base,
              productId:   req.params.id,
              isAvailable: s.isAvailable ?? true,
              showOnWeb:   s.showOnWeb   ?? true,
            },
          }),
        );
      }
    }
    const removedIds = existingSizes.map((s) => s.id).filter((id) => !keptIds.has(id));
    if (removedIds.length > 0) {
      sizeOps.push(prisma.productSize.deleteMany({ where: { id: { in: removedIds } } }));
    }
    if (sizeOps.length > 0) await prisma.$transaction(sizeOps);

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
        showOnWeb,
        // sizes are reconciled above, before this update
      },
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
      },
    });
    emitMenuUpdated(branchId, 'product-updated');
    return res.json(product);
  } catch (err: any) {
    return fail(res, err, 'routes/admin PUT /products/:id');
  }
});

router.delete('/products/:id', async (req: Request, res) => {
  try {
    const product = await prisma.product.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    emitMenuUpdated(product.branchId, 'product-deactivated');
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /products/:id');
  }
});

// ── Categories ────────────────────────────────────────────────────────────

router.get('/categories', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.json([]);
    const categories = await prisma.category.findMany({
      where: { branchId },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    const withOrder = categories.map((c) => ({ ...c, orderIndex: c.displayOrder }));
    return res.json(withOrder);
  } catch (err: any) {
    return fail(res, err, 'routes/admin GET /categories');
  }
});

router.post('/categories', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, imageUrl, orderIndex, isActive, showOnWeb } = req.body;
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
      data: {
        name,
        nameAr,
        imageUrl: imageUrl || null,
        branchId,
        displayOrder,
        isActive:  isActive  ?? true,
        showOnWeb: showOnWeb ?? true,
      },
    });
    emitMenuUpdated(branchId, 'category-created');
    return res.status(201).json({ ...category, orderIndex: category.displayOrder });
  } catch (err: any) {
    return fail(res, err, 'routes/admin POST /categories');
  }
});

// Batch-persist a new drag-and-drop order for categories.
// Body: { orderedIds: string[] } — index in the array becomes the new displayOrder.
// NOTE: must be registered before PUT /categories/:id, otherwise Express would
// match "reorder" as the :id param and this route would never be reached.
router.put('/categories/reorder', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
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
    return fail(res, err, 'routes/admin PUT /categories/reorder');
  }
});

router.put('/categories/:id', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, imageUrl, orderIndex, isActive, showOnWeb } = req.body;
    const category = await prisma.category.update({
      where: { id: req.params.id },
      data: {
        name,
        nameAr,
        ...(imageUrl !== undefined ? { imageUrl: imageUrl || null } : {}),
        ...(Number.isFinite(orderIndex) ? { displayOrder: Number(orderIndex) } : {}),
        // Both flags were previously dropped here, so the admin UI's "نشط"
        // checkbox silently no-opped. Persist them when the caller sends them.
        ...(typeof isActive  === 'boolean' ? { isActive }  : {}),
        ...(typeof showOnWeb === 'boolean' ? { showOnWeb } : {}),
      },
    });
    emitMenuUpdated(branchId, 'category-updated');
    return res.json({ ...category, orderIndex: category.displayOrder });
  } catch (err: any) {
    return fail(res, err, 'routes/admin PUT /categories/:id');
  }
});

router.delete('/categories/:id', async (req: Request, res) => {
  try {
    const category = await prisma.category.delete({ where: { id: req.params.id } });
    emitMenuUpdated(category.branchId, 'category-deleted');
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /categories/:id');
  }
});

// ── Areas ─────────────────────────────────────────────────────────────────

router.get('/areas', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(areas);
  } catch (err: any) {
    return fail(res, err, 'routes/admin GET /areas');
  }
});

router.post('/areas', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
    if (!name) return res.status(400).json({ error: 'name is required' });
    // Upsert by (name, branchId) to prevent duplicates
    const area = await prisma.area.upsert({
      where: { name_branchId: { name, branchId } },
      create: {
        name,
        nameAr: nameAr || name,
        deliveryFee: Number(deliveryFee ?? 0),
        minOrder: Number(minOrder ?? 0),
        estimatedTime: Number(estimatedTime ?? 30),
        isActive: isActive ?? true,
        branchId,
      },
      update: {
        nameAr: nameAr || name,
        deliveryFee: Number(deliveryFee ?? 0),
        minOrder: Number(minOrder ?? 0),
        estimatedTime: Number(estimatedTime ?? 30),
        isActive: isActive ?? true,
      },
    });
    return res.status(201).json(area);
  } catch (err: any) {
    return fail(res, err, 'routes/admin POST /areas');
  }
});

router.put('/areas/:id', async (req: Request, res) => {
  try {
    const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
    const area = await prisma.area.update({
      where: { id: req.params.id },
      data: {
        name: name ?? undefined,
        nameAr: nameAr ?? undefined,
        deliveryFee: deliveryFee !== undefined ? Number(deliveryFee) : undefined,
        minOrder: minOrder !== undefined ? Number(minOrder) : undefined,
        estimatedTime: estimatedTime !== undefined ? Number(estimatedTime) : undefined,
        isActive: typeof isActive === 'boolean' ? isActive : undefined,
      },
    });
    return res.json(area);
  } catch (err: any) {
    return fail(res, err, 'routes/admin PUT /areas/:id');
  }
});

router.delete('/areas/:id', async (req: Request, res) => {
  try {
    await prisma.customerAddress.updateMany({ where: { areaId: req.params.id }, data: { areaId: null } });
    await prisma.area.delete({ where: { id: req.params.id } });
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /areas/:id');
  }
});

// ── Drivers ───────────────────────────────────────────────────────────────

router.get('/drivers', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.json([]);
    const drivers = await prisma.driver.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(drivers);
  } catch (err: any) {
    return fail(res, err, 'routes/admin GET /drivers');
  }
});

router.post('/drivers', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, phone, isActive } = req.body;
    const driver = await prisma.driver.create({
      data: { name, phone, branchId, isActive: isActive ?? true },
    });
    return res.status(201).json(driver);
  } catch (err: any) {
    return fail(res, err, 'routes/admin POST /drivers');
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
    return fail(res, err, 'routes/admin PUT /drivers/:id');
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
    return fail(res, err, 'routes/admin DELETE /drivers/:id');
  }
});

// ── Extras ────────────────────────────────────────────────────────────────

router.get('/extras', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.json([]);
    const extras = await prisma.globalExtra.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(extras);
  } catch (err: any) {
    return fail(res, err, 'routes/admin GET /extras');
  }
});

router.post('/extras', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { name, nameAr, price, isActive, showOnWeb } = req.body;
    const extra = await prisma.globalExtra.create({
      data: {
        name,
        nameAr,
        price:     Number(price ?? 0),
        branchId,
        isActive:  isActive  ?? true,
        showOnWeb: showOnWeb ?? true,
      },
    });
    emitMenuUpdated(branchId, 'extra-created');
    return res.status(201).json(extra);
  } catch (err: any) {
    return fail(res, err, 'routes/admin POST /extras');
  }
});

router.put('/extras/:id', async (req: Request, res) => {
  try {
    const { name, nameAr, price, isActive, showOnWeb } = req.body;
    const extra = await prisma.globalExtra.update({
      where: { id: req.params.id },
      data: { name, nameAr, price: price ? Number(price) : undefined, isActive, showOnWeb },
    });
    emitMenuUpdated(extra.branchId, 'extra-updated');
    return res.json(extra);
  } catch (err: any) {
    return fail(res, err, 'routes/admin PUT /extras/:id');
  }
});

router.delete('/extras/:id', async (req: Request, res) => {
  try {
    const extra = await prisma.globalExtra.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    emitMenuUpdated(extra.branchId, 'extra-deactivated');
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /extras/:id');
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
        announcementEnabled: false,
        announcementText: null,
        announcementDirection: 'rtl',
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
      announcementEnabled: r.announcementEnabled,
      announcementText: r.announcementText,
      announcementDirection: r.announcementDirection,
    });
  } catch (err: any) {
    return fail(res, err, 'routes/admin GET /settings');
  }
});

router.put('/settings', async (req: Request, res) => {
  try {
    const { name, nameAr, slug, phones, announcementEnabled, announcementText, announcementDirection } = req.body;
    const safeAnnouncementDirection = announcementDirection === 'ltr' ? 'ltr' : 'rtl';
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
          announcementEnabled: announcementEnabled === true,
          announcementText: typeof announcementText === 'string' ? announcementText.trim() || null : null,
          announcementDirection: safeAnnouncementDirection,
        },
      });
      return res.status(201).json({
        id: created.id,
        name: created.name,
        nameAr: created.nameAr,
        slug: created.slug,
        logoUrl: created.logoUrl,
        phones: created.phones ? JSON.parse(created.phones) : [],
        announcementEnabled: created.announcementEnabled,
        announcementText: created.announcementText,
        announcementDirection: created.announcementDirection,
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
        announcementEnabled: announcementEnabled !== undefined ? announcementEnabled === true : r.announcementEnabled,
        announcementText: announcementText !== undefined
          ? (typeof announcementText === 'string' ? announcementText.trim() || null : null)
          : r.announcementText,
        announcementDirection: announcementDirection !== undefined
          ? safeAnnouncementDirection
          : r.announcementDirection,
      },
    });
    return res.json({
      id: updated.id,
      name: updated.name,
      nameAr: updated.nameAr,
      slug: updated.slug,
      logoUrl: updated.logoUrl,
      phones: updated.phones ? JSON.parse(updated.phones) : [],
      announcementEnabled: updated.announcementEnabled,
      announcementText: updated.announcementText,
      announcementDirection: updated.announcementDirection,
    });
  } catch (err: any) {
    return fail(res, err, 'routes/admin PUT /settings');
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
    return fail(res, err, 'routes/admin POST /toggle-web-orders');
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
    return fail(res, err, 'routes/admin GET /web-orders-status');
  }
});

// ── Orders ────────────────────────────────────────────────────────────────

router.post('/orders', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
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
      return fail(res, err, 'routes/admin POST /orders');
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
    return fail(res, err, 'routes/admin GET /offers');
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
    return fail(res, err, 'routes/admin POST /offers');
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
    return fail(res, err, 'routes/admin PUT /offers/:id');
  }
});

router.delete('/offers/:id', async (req: Request, res) => {
  try {
    await prisma.$executeRawUnsafe(`DELETE FROM OfferItem WHERE offerId=?`, req.params.id);
    await prisma.$executeRawUnsafe(`DELETE FROM Offer WHERE id=?`, req.params.id);
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /offers/:id');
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
    return fail(res, err, 'routes/admin POST /offers/:id/toggle');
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
    return fail(res, err, 'routes/admin GET /slides');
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
    return fail(res, err, 'routes/admin POST /slides');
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
    return fail(res, err, 'routes/admin PUT /slides/:id');
  }
});

router.delete('/slides/:id', async (req: Request, res) => {
  try {
    await prisma.slide.delete({ where: { id: req.params.id } });
    return res.json({ success: true });
  } catch (err: any) {
    return fail(res, err, 'routes/admin DELETE /slides/:id');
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
    return fail(res, err, 'routes/admin GET /reset-data/counts');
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
    return fail(res, err, 'routes/admin POST /reset-data');
  }
});

export default router;
