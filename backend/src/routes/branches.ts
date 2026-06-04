import { Router } from 'express';
import crypto from 'crypto';
import { prisma } from '../index';
import { requireAdmin, AuthRequest } from '../middleware/auth';
import { deviceAdminAuth } from '../middleware/apiKeyAuth';

const router = Router();

/**
 * GET /api/branches
 * Returns all branches for the authenticated admin's restaurant
 */
router.get('/', requireAdmin, async (req: any, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { restaurantId: req.restaurantId },
      select: {
        id: true,
        name: true,
        nameAr: true,
        slug: true,
        address: true,
        phone: true,
        isMain: true,
        isActive: true,
        acceptingWebOrders: true,
        createdAt: true,
        _count: { select: { users: true, orders: true, products: true, categories: true, customers: true, areas: true, drivers: true } },
      },
      orderBy: [{ isMain: 'desc' }, { createdAt: 'asc' }],
    });
    res.json(branches);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * POST /api/branches/bulk-sync
 * Offline-first POS pushes its local branch list so the server reflects the
 * same branch topology.  Each item is upserted by id.  Required fields:
 *   id, name|name_ar, is_main, is_active
 * Optional: slug, address, phone
 *
 * Slug uniqueness: local branches may have been created with a hand-typed slug
 * or none at all.  We derive one from nameAr/name and append the branch id
 * suffix if it would collide with a different branch.
 */
router.post('/bulk-sync', deviceAdminAuth, async (req: any, res) => {
  try {
    const restaurantId: string = req.restaurantId;
    if (!restaurantId) return res.status(401).json({ error: 'غير مصرح' });

    const { items } = req.body as { items: Record<string, unknown>[] };
    if (!Array.isArray(items) || items.length === 0) {
      return res.json({ success: true, count: 0 });
    }

    let upserted = 0;
    for (const item of items) {
      const id     = (item['id'] as string | undefined)?.trim();
      const nameAr = ((item['name_ar'] ?? item['nameAr'] ?? item['name']) as string | undefined)?.trim();
      const name   = ((item['name'] ?? item['nameAr']) as string | undefined)?.trim();
      if (!id || !nameAr) continue;

      const isMain   = (item['is_main'] ?? item['isMain'] ?? 0) !== 0;
      const isActive = (item['is_active'] ?? item['isActive'] ?? 1) !== 0;

      // Derive a safe unique slug
      const rawSlug = ((item['slug'] as string | undefined)?.trim()) ||
        (nameAr ?? name ?? '').toLowerCase().replace(/\s+/g, '-').replace(/[^\w-]/g, '');
      const baseSlug = rawSlug || `branch-${id.slice(0, 8)}`;

      // Only conflict-check against OTHER branches (not this one's own existing slug)
      const conflict = await prisma.branch.findFirst({
        where: { slug: baseSlug, id: { not: id } },
      });
      const slug = conflict ? `${baseSlug}-${id.slice(0, 8)}` : baseSlug;

      await prisma.branch.upsert({
        where: { id },
        create: {
          id,
          restaurantId,
          name: name ?? nameAr,
          nameAr,
          slug,
          address:  (item['address'] as string | undefined)?.trim() ?? null,
          phone:    (item['phone']   as string | undefined)?.trim() ?? null,
          isMain,
          isActive,
          acceptingWebOrders: true,
          apiKey: (item['api_key'] ?? item['apiKey'] as string | undefined) as string | undefined ?? undefined,
        },
        update: {
          name: name ?? nameAr,
          nameAr,
          address:  (item['address'] as string | undefined)?.trim() ?? null,
          phone:    (item['phone']   as string | undefined)?.trim() ?? null,
          isMain,
          isActive,
        },
      });
      upserted++;
    }

    console.log(`🔀 branches bulk-sync: upserted ${upserted} branch(es) for restaurant ${restaurantId}`);
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync branches error:', e);
    res.status(500).json({ error: e.message });
  }
});

/**
 * GET /api/branches/:branchId
 * Returns a single branch (must belong to admin's restaurant)
 */
router.get('/:branchId', requireAdmin, async (req: any, res) => {
  try {
    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
      include: {
        _count: { select: { users: true, orders: true, customers: true } },
      },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });
    res.json(branch);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * PUT /api/branches/:branchId
 * Update branch info
 */
router.put('/:branchId', requireAdmin, async (req: any, res) => {
  try {
    const { name, nameAr, address, phone, isActive, acceptingWebOrders } = req.body;

    const existing = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
    });
    if (!existing) return res.status(404).json({ error: 'الفرع غير موجود' });

    const branch = await prisma.branch.update({
      where: { id: req.params.branchId },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(address !== undefined && { address }),
        ...(phone !== undefined && { phone }),
        ...(isActive !== undefined && { isActive }),
        ...(acceptingWebOrders !== undefined && { acceptingWebOrders }),
      },
    });
    res.json(branch);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * PATCH /api/branches/:branchId/toggle-web-orders
 * Toggle web orders for a specific branch
 */
router.patch('/:branchId/toggle-web-orders', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    const { acceptingWebOrders } = req.body;
    const restaurantId = req.restaurantId!;

    if (acceptingWebOrders === undefined) {
      return res.status(400).json({ error: 'acceptingWebOrders مطلوب' });
    }

    const branch = await prisma.branch.findFirst({
      where: { id: branchId, restaurantId, isActive: true },
      include: { restaurant: { select: { slug: true } } }
    });

    if (!branch) {
      return res.status(404).json({ error: 'الفرع غير موجود' });
    }

    const restaurantSlug = branch.restaurant.slug;

    const updatedBranch = await prisma.branch.update({
      where: { id: branchId },
      data: { acceptingWebOrders },
    });

    console.log(`🔄 Branch ${branch.nameAr}: Web orders ${acceptingWebOrders ? 'ENABLED' : 'DISABLED'}`);

    const io = req.app.get('io');

    // Fetch current POS connection status
    const branchStatus = await prisma.branchStatus.findUnique({
      where: { branchId },
      select: { isPosConnected: true },
    });
    const isPosConnected = branchStatus?.isPosConnected ?? false;

    // Notify POS of this branch
    io.to(`pos_${branchId}`).emit('web_orders_status_changed', {
      branchId,
      acceptingWebOrders,
      restaurantSlug,
      isPosConnected,
    });

    // Notify customer web clients
    const customerEventData = {
      branchId,
      branchName: branch.nameAr,
      acceptingWebOrders,
      isPosConnected,
    };
    io.to(`restaurant_${restaurantSlug}`).emit('branch_web_orders_changed', customerEventData);
    io.to(`branch:${branchId}:customers`).emit('web_orders_status_changed', {
      branchId,
      acceptingWebOrders,
      isPosConnected,
    });

    // Notify admin panel
    io.to(`admin_${restaurantId}`).emit('branch_updated', {
      branchId,
      acceptingWebOrders
    });

    res.json({
      success: true,
      branch: updatedBranch,
      message: acceptingWebOrders
        ? 'تم تفعيل استقبال الطلبات لهذا الفرع'
        : 'تم إيقاف استقبال الطلبات لهذا الفرع'
    });

  } catch (error: any) {
    console.error('Toggle web orders error:', error);
    res.status(500).json({ error: error.message });
  }
});

/**
 * PUT /api/branches/:branchId/users/:userId/pin
 * Reset PIN for a user in the branch
 */
router.put('/:branchId/users/:userId/pin', requireAdmin, async (req: any, res) => {
  try {
    const { pin } = req.body;
    if (!pin || pin.length < 4) {
      return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4 أرقام على الأقل' });
    }

    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });

    const user = await prisma.user.findFirst({
      where: { id: req.params.userId, branchId: req.params.branchId },
    });
    if (!user) return res.status(404).json({ error: 'المستخدم غير موجود' });

    await prisma.user.update({
      where: { id: req.params.userId },
      data: { pin },
    });

    res.json({ success: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * GET /api/branches/:branchId/users
 * List users for a branch
 */
router.get('/:branchId/users', requireAdmin, async (req: any, res) => {
  try {
    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });

    const users = await prisma.user.findMany({
      where: { branchId: req.params.branchId },
      select: { id: true, name: true, username: true, pin: true, role: true, isActive: true, branchId: true, createdAt: true },
    });
    res.json(users);
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * DELETE /api/branches/:branchId
 * Delete a branch (and all its data via cascade). Cannot delete the main branch.
 */
router.delete('/:branchId', requireAdmin, async (req: any, res) => {
  try {
    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });
    if (branch.isMain) return res.status(400).json({ error: 'لا يمكن حذف الفرع الرئيسي' });

    await prisma.branch.delete({ where: { id: req.params.branchId } });
    res.json({ success: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ── generateApiKey helper ────────────────────────────────────────────────────
function generateApiKey(): string {
  return 'qs_' + crypto.randomBytes(32).toString('hex');
}

/**
 * POST /api/branches
 * Create a new branch with an auto-generated API key.
 * Returns the branch data including the apiKey (shown once).
 */
router.post('/', requireAdmin, async (req: any, res) => {
  try {
    const { name, nameAr, address, phone, isMain } = req.body;
    if (!name) return res.status(400).json({ error: 'اسم الفرع مطلوب' });

    const restaurantId: string = req.restaurantId;
    if (!restaurantId) return res.status(400).json({ error: 'معرف المطعم مطلوب' });

    // Build unique slug from name
    const baseSlug = (nameAr ?? name)
      .toLowerCase()
      .replace(/\s+/g, '-')
      .replace(/[^\w-]/g, '');
    let slug = baseSlug || `branch-${Date.now()}`;
    // Ensure uniqueness
    const existing = await prisma.branch.findUnique({ where: { slug } });
    if (existing) slug = `${slug}-${Date.now()}`;

    const apiKey = generateApiKey();

    // If this branch is flagged as main, clear isMain on others
    if (isMain) {
      await prisma.branch.updateMany({
        where: { restaurantId },
        data: { isMain: false },
      });
    }

    const branch = await prisma.branch.create({
      data: {
        restaurantId,
        name: name.trim(),
        nameAr: nameAr?.trim() ?? name.trim(),
        slug,
        address: address?.trim(),
        phone: phone?.trim(),
        isMain: isMain ?? false,
        apiKey,
      },
      select: {
        id: true, name: true, nameAr: true, slug: true,
        address: true, phone: true, isMain: true, isActive: true,
        apiKey: true, createdAt: true,
      },
    });

    res.status(201).json({
      ...branch,
      _note: 'احفظ الـ apiKey الآن — لن يظهر مجدداً بالكامل',
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * POST /api/branches/:branchId/regenerate-key
 * Generate a new API key for a branch (invalidates the old one).
 */
router.post('/:branchId/regenerate-key', requireAdmin, async (req: any, res) => {
  try {
    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });

    const newKey = generateApiKey();
    await prisma.branch.update({
      where: { id: branch.id },
      data: { apiKey: newKey },
    });

    res.json({
      success: true,
      branchId: branch.id,
      apiKey: newKey,
      _note: 'يجب تحديث الجهاز المرتبط بهذا الفرع بالـ API key الجديد',
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

/**
 * GET /api/branches/:branchId/qr-config
 * Returns the QR code data for setting up a branch device.
 * Admin only. Does NOT expose the full apiKey in logs.
 */
router.get('/:branchId/qr-config', requireAdmin, async (req: any, res) => {
  try {
    const branch = await prisma.branch.findFirst({
      where: { id: req.params.branchId, restaurantId: req.restaurantId },
      select: { id: true, name: true, nameAr: true, apiKey: true, isMain: true },
    });
    if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });
    if (!branch.apiKey) {
      return res.status(400).json({
        error: 'لا يوجد API key لهذا الفرع. أنشئ واحداً عبر POST /regenerate-key',
      });
    }

    const serverUrl = process.env.SERVER_URL ?? `http://localhost:${process.env.PORT ?? 4000}`;

    res.json({
      serverUrl,
      branchId: branch.id,
      apiKey: branch.apiKey,
      branchName: branch.nameAr ?? branch.name,
      isMain: branch.isMain,
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

export default router;
