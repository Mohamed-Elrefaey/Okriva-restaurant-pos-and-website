import { Router } from 'express';
import { prisma, socketIO } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { deviceAdminAuth } from '../../middleware/apiKeyAuth';
import { guardBranch, resolveSyncBranch } from './_branchGuard';

const router = Router({ mergeParams: true });

function emitAreasUpdated(branchId: string) {
  if (socketIO) {
    socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
    console.log(`📡 Emitted areas:updated for branch ${branchId}`);
  }
}

// ── Bulk-sync: POS pushes its local areas catalog to the server ──────────────
router.post('/bulk-sync', deviceAdminAuth, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    const { items } = req.body as { items: Record<string, unknown>[] };
    if (!Array.isArray(items)) return res.status(400).json({ error: 'items array required' });
    // Offline-first POS may push under a local branch id that doesn't exist on
    // the server; route to the user's real branch instead of rejecting (403).
    const targetBranchId = await resolveSyncBranch(req, res, branchId);
    if (!targetBranchId) return;

    const incomingIds: string[] = [];
    let upserted = 0;
    for (const a of items) {
      const id = (a['id'] as string | undefined)?.trim();
      const nameAr = ((a['name_ar'] ?? a['nameAr'] ?? a['name']) as string | undefined)?.trim();
      const name = ((a['name'] ?? a['nameAr']) as string | undefined)?.trim();
      if (!id || !nameAr) continue;
      incomingIds.push(id);
      await prisma.area.upsert({
        where: { id },
        create: {
          id, branchId: targetBranchId,
          name: name ?? nameAr,
          nameAr,
          deliveryFee: Number(a['delivery_fee'] ?? a['deliveryFee'] ?? 0),
          minOrder: Number(a['min_order'] ?? a['minOrder'] ?? 0),
          estimatedTime: Number(a['estimated_time'] ?? a['estimatedTime'] ?? 30),
          isActive: (a['is_active'] ?? a['isActive'] ?? true) !== 0,
        },
        update: {
          branchId: targetBranchId,
          name: name ?? nameAr,
          nameAr,
          deliveryFee: Number(a['delivery_fee'] ?? a['deliveryFee'] ?? 0),
          minOrder: Number(a['min_order'] ?? a['minOrder'] ?? 0),
          estimatedTime: Number(a['estimated_time'] ?? a['estimatedTime'] ?? 30),
          isActive: (a['is_active'] ?? a['isActive'] ?? true) !== 0,
        },
      });
      upserted++;
    }

    // Replace semantics: remove any branch areas the POS didn't send.
    // Null out FK references first (same pattern as the DELETE route) so that
    // historical orders and addresses keep their data but the stale area row is
    // removed — prevents stale seed/legacy areas from appearing on the customer web.
    if (incomingIds.length > 0) {
      const stale = await prisma.area.findMany({
        where: { branchId: targetBranchId, id: { notIn: incomingIds } },
        select: { id: true },
      });
      if (stale.length > 0) {
        const staleIds = stale.map((s) => s.id);
        await prisma.order.updateMany({ where: { areaId: { in: staleIds } }, data: { areaId: null } });
        await prisma.customerAddress.updateMany({ where: { areaId: { in: staleIds } }, data: { areaId: null } });
        await prisma.area.deleteMany({ where: { id: { in: staleIds } } });
        console.log(`🧹 bulk-sync areas: removed ${stale.length} stale area(s) from branch ${targetBranchId}: ${staleIds.join(', ')}`);
      }
    }

    emitAreasUpdated(targetBranchId);
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync areas error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const areas = await prisma.area.findMany({
      where: { branchId },
      orderBy: { deliveryFee: 'asc' },
    });
    res.json(areas);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.get('/:areaId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, areaId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const area = await prisma.area.findFirst({ where: { id: areaId, branchId } });
    if (!area) return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
    res.json(area);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
    if (!nameAr || deliveryFee === undefined) return res.status(400).json({ error: 'الاسم ورسوم التوصيل مطلوبان' });
    const existing = await prisma.area.findFirst({ where: { branchId, nameAr } });
    if (existing) return res.status(400).json({ error: 'هذه المنطقة موجودة بالفعل في هذا الفرع' });
    const area = await prisma.area.create({
      data: {
        branchId, name: name || nameAr, nameAr,
        deliveryFee: Number(deliveryFee),
        minOrder: Number(minOrder ?? 0),
        estimatedTime: Number(estimatedTime ?? 30),
        isActive: isActive ?? true,
      },
    });
    console.log(`✅ Area created in branch ${branchId}: ${area.nameAr}`);
    emitAreasUpdated(branchId);
    res.status(201).json(area);
  } catch (e: any) {
    console.error('Create area error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:areaId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, areaId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.area.findFirst({ where: { id: areaId, branchId } });
    if (!existing) return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
    const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
    const area = await prisma.area.update({
      where: { id: areaId },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(deliveryFee !== undefined && { deliveryFee: Number(deliveryFee) }),
        ...(minOrder !== undefined && { minOrder: Number(minOrder) }),
        ...(estimatedTime !== undefined && { estimatedTime: Number(estimatedTime) }),
        ...(isActive !== undefined && { isActive }),
      },
    });
    console.log(`✅ Area updated in branch ${branchId}: ${area.nameAr}`);
    emitAreasUpdated(branchId);
    res.json(area);
  } catch (e: any) {
    console.error('Update area error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:areaId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, areaId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const area = await prisma.area.findFirst({ where: { id: areaId, branchId } });
    if (!area) return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
    await prisma.order.updateMany({ where: { areaId }, data: { areaId: null } });
    await prisma.customerAddress.updateMany({ where: { areaId }, data: { areaId: null } });
    await prisma.area.delete({ where: { id: areaId } });
    console.log(`🗑️ Area deleted from branch ${branchId}: ${area.nameAr}`);
    emitAreasUpdated(branchId);
    res.json({ success: true, message: 'تم حذف المنطقة نهائياً' });
  } catch (e: any) {
    console.error('Delete area error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:areaId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, areaId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const area = await prisma.area.findFirst({ where: { id: areaId, branchId } });
    if (!area) return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
    const updated = await prisma.area.update({
      where: { id: areaId },
      data: { isActive: true },
    });
    console.log(`✅ Area reactivated in branch ${branchId}: ${updated.nameAr}`);
    emitAreasUpdated(branchId);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate area error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:areaId/force', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, areaId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const area = await prisma.area.findFirst({ where: { id: areaId, branchId } });
    if (!area) return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
    const orderCount = await prisma.order.count({ where: { areaId } });
    const addressCount = await prisma.customerAddress.count({ where: { areaId } });
    // areaId is nullable on both Order and CustomerAddress — null them out first
    await prisma.order.updateMany({ where: { areaId }, data: { areaId: null } });
    await prisma.customerAddress.updateMany({ where: { areaId }, data: { areaId: null } });
    await prisma.area.delete({ where: { id: areaId } });
    console.log(`💥 Area FORCE DELETED from branch ${branchId}: ${area.nameAr} (${orderCount} orders, ${addressCount} addresses preserved)`);
    emitAreasUpdated(branchId);
    res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للمنطقة', orderCount, addressCount });
  } catch (e: any) {
    console.error('Force delete area error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
