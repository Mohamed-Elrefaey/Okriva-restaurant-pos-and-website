"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const auth_1 = require("../../middleware/auth");
const _branchGuard_1 = require("./_branchGuard");
const router = (0, express_1.Router)({ mergeParams: true });
function emitAreasUpdated(branchId) {
    if (index_1.socketIO) {
        index_1.socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
        console.log(`📡 Emitted areas:updated for branch ${branchId}`);
    }
}
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const areas = await index_1.prisma.area.findMany({
            where: { branchId },
            orderBy: { deliveryFee: 'asc' },
        });
        res.json(areas);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.get('/:areaId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, areaId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const area = await index_1.prisma.area.findFirst({ where: { id: areaId, branchId } });
        if (!area)
            return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
        res.json(area);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
        if (!nameAr || deliveryFee === undefined)
            return res.status(400).json({ error: 'الاسم ورسوم التوصيل مطلوبان' });
        const existing = await index_1.prisma.area.findFirst({ where: { branchId, nameAr } });
        if (existing)
            return res.status(400).json({ error: 'هذه المنطقة موجودة بالفعل في هذا الفرع' });
        const area = await index_1.prisma.area.create({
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
    }
    catch (e) {
        console.error('Create area error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:areaId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, areaId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.area.findFirst({ where: { id: areaId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
        const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
        const area = await index_1.prisma.area.update({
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
    }
    catch (e) {
        console.error('Update area error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:areaId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, areaId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const area = await index_1.prisma.area.findFirst({ where: { id: areaId, branchId } });
        if (!area)
            return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
        const orderCount = await index_1.prisma.order.count({ where: { areaId } });
        const addressCount = await index_1.prisma.customerAddress.count({ where: { areaId } });
        if (orderCount > 0 || addressCount > 0) {
            await index_1.prisma.area.update({ where: { id: areaId }, data: { isActive: false } });
            emitAreasUpdated(branchId);
            return res.json({ success: true, softDelete: true, message: 'تم تعطيل المنطقة لوجود طلبات أو عناوين مرتبطة بها' });
        }
        await index_1.prisma.area.delete({ where: { id: areaId } });
        console.log(`🗑️ Area deleted from branch ${branchId}: ${area.nameAr}`);
        emitAreasUpdated(branchId);
        res.json({ success: true, hardDelete: true, message: 'تم حذف المنطقة بنجاح' });
    }
    catch (e) {
        console.error('Delete area error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:areaId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, areaId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const area = await index_1.prisma.area.findFirst({ where: { id: areaId, branchId } });
        if (!area)
            return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
        const updated = await index_1.prisma.area.update({
            where: { id: areaId },
            data: { isActive: true },
        });
        console.log(`✅ Area reactivated in branch ${branchId}: ${updated.nameAr}`);
        emitAreasUpdated(branchId);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate area error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:areaId/force', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, areaId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const area = await index_1.prisma.area.findFirst({ where: { id: areaId, branchId } });
        if (!area)
            return res.status(404).json({ error: 'المنطقة غير موجودة في هذا الفرع' });
        const orderCount = await index_1.prisma.order.count({ where: { areaId } });
        const addressCount = await index_1.prisma.customerAddress.count({ where: { areaId } });
        // areaId is nullable on both Order and CustomerAddress — null them out first
        await index_1.prisma.order.updateMany({ where: { areaId }, data: { areaId: null } });
        await index_1.prisma.customerAddress.updateMany({ where: { areaId }, data: { areaId: null } });
        await index_1.prisma.area.delete({ where: { id: areaId } });
        console.log(`💥 Area FORCE DELETED from branch ${branchId}: ${area.nameAr} (${orderCount} orders, ${addressCount} addresses preserved)`);
        emitAreasUpdated(branchId);
        res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للمنطقة', orderCount, addressCount });
    }
    catch (e) {
        console.error('Force delete area error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=areas.js.map