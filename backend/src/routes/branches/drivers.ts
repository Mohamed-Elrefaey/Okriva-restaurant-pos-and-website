import { Router } from 'express';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { deviceAdminAuth } from '../../middleware/apiKeyAuth';
import { guardBranch, resolveSyncBranch } from './_branchGuard';

const router = Router({ mergeParams: true });

// ── Bulk-sync: POS pushes its local drivers catalog to the server ─────────────
router.post('/bulk-sync', deviceAdminAuth, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    const { items } = req.body as { items: Record<string, unknown>[] };
    if (!Array.isArray(items)) return res.status(400).json({ error: 'items array required' });
    const targetBranchId = await resolveSyncBranch(req, res, branchId);
    if (!targetBranchId) return;

    let upserted = 0;
    for (const d of items) {
      const id = (d['id'] as string | undefined)?.trim();
      const name = (d['name'] as string | undefined)?.trim();
      const phone = (d['phone'] as string | undefined)?.trim();
      if (!id || !name || !phone) continue;
      await prisma.driver.upsert({
        where: { id },
        create: {
          id, branchId: targetBranchId, name, phone,
          isActive: (d['is_active'] ?? d['isActive'] ?? true) !== 0,
          totalDeliveries: Number(d['total_deliveries'] ?? d['totalDeliveries'] ?? 0),
          totalCollected: Number(d['total_collected'] ?? d['totalCollected'] ?? 0),
        },
        update: {
          branchId: targetBranchId, name, phone,
          isActive: (d['is_active'] ?? d['isActive'] ?? true) !== 0,
          totalDeliveries: Number(d['total_deliveries'] ?? d['totalDeliveries'] ?? 0),
          totalCollected: Number(d['total_collected'] ?? d['totalCollected'] ?? 0),
        },
      });
      upserted++;
    }
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync drivers error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { isActive } = req.query;
    const where: any = { branchId };
    if (isActive !== undefined) where.isActive = isActive === 'true';
    const drivers = await prisma.driver.findMany({ where, orderBy: { name: 'asc' } });
    res.json(drivers);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.get('/:driverId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, driverId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const driver = await prisma.driver.findFirst({ where: { id: driverId, branchId } });
    if (!driver) return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
    res.json(driver);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { name, phone } = req.body;
    if (!name || !phone) return res.status(400).json({ error: 'الاسم والهاتف مطلوبان' });
    const driver = await prisma.driver.create({
      data: { branchId, name, phone, isActive: true, totalDeliveries: 0, totalCollected: 0 },
    });
    console.log(`✅ Driver created in branch ${branchId}: ${driver.name}`);
    res.status(201).json(driver);
  } catch (e: any) {
    console.error('Create driver error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:driverId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, driverId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.driver.findFirst({ where: { id: driverId, branchId } });
    if (!existing) return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
    const { name, phone, isActive } = req.body;
    const driver = await prisma.driver.update({
      where: { id: driverId },
      data: {
        ...(name !== undefined && { name }),
        ...(phone !== undefined && { phone }),
        ...(isActive !== undefined && { isActive }),
      },
    });
    console.log(`✅ Driver updated in branch ${branchId}: ${driver.name}`);
    res.json(driver);
  } catch (e: any) {
    console.error('Update driver error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:driverId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, driverId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const driver = await prisma.driver.findFirst({ where: { id: driverId, branchId } });
    if (!driver) return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
    const deliveryCount = await prisma.order.count({ where: { driverId } });
    if (deliveryCount > 0) {
      await prisma.driver.update({ where: { id: driverId }, data: { isActive: false } });
      return res.json({ success: true, softDelete: true, message: 'تم تعطيل السائق لوجود طلبات مرتبطة به' });
    }
    await prisma.driver.delete({ where: { id: driverId } });
    console.log(`🗑️ Driver deleted from branch ${branchId}: ${driver.name}`);
    res.json({ success: true, hardDelete: true, message: 'تم حذف السائق بنجاح' });
  } catch (e: any) {
    console.error('Delete driver error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:driverId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, driverId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const driver = await prisma.driver.findFirst({ where: { id: driverId, branchId } });
    if (!driver) return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
    const updated = await prisma.driver.update({
      where: { id: driverId },
      data: { isActive: true },
    });
    console.log(`✅ Driver reactivated in branch ${branchId}: ${updated.name}`);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate driver error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:driverId/force', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, driverId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const driver = await prisma.driver.findFirst({ where: { id: driverId, branchId } });
    if (!driver) return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
    const deliveryCount = await prisma.order.count({ where: { driverId } });
    // Null out driverId on orders first (driverId is nullable, no SetNull on schema)
    // then DriverDelivery records cascade-delete with the driver
    await prisma.order.updateMany({ where: { driverId }, data: { driverId: null, driverName: null } });
    await prisma.driver.delete({ where: { id: driverId } });
    console.log(`💥 Driver FORCE DELETED from branch ${branchId}: ${driver.name} (${deliveryCount} deliveries preserved)`);
    res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للسائق', deliveryCount });
  } catch (e: any) {
    console.error('Force delete driver error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
