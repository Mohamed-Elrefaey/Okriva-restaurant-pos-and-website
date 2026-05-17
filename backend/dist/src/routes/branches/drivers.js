"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const auth_1 = require("../../middleware/auth");
const _branchGuard_1 = require("./_branchGuard");
const router = (0, express_1.Router)({ mergeParams: true });
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const { isActive } = req.query;
        const where = { branchId };
        if (isActive !== undefined)
            where.isActive = isActive === 'true';
        const drivers = await index_1.prisma.driver.findMany({ where, orderBy: { name: 'asc' } });
        res.json(drivers);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.get('/:driverId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, driverId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const driver = await index_1.prisma.driver.findFirst({ where: { id: driverId, branchId } });
        if (!driver)
            return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
        res.json(driver);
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
        const { name, phone } = req.body;
        if (!name || !phone)
            return res.status(400).json({ error: 'الاسم والهاتف مطلوبان' });
        const driver = await index_1.prisma.driver.create({
            data: { branchId, name, phone, isActive: true, totalDeliveries: 0, totalCollected: 0 },
        });
        console.log(`✅ Driver created in branch ${branchId}: ${driver.name}`);
        res.status(201).json(driver);
    }
    catch (e) {
        console.error('Create driver error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:driverId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, driverId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.driver.findFirst({ where: { id: driverId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
        const { name, phone, isActive } = req.body;
        const driver = await index_1.prisma.driver.update({
            where: { id: driverId },
            data: {
                ...(name !== undefined && { name }),
                ...(phone !== undefined && { phone }),
                ...(isActive !== undefined && { isActive }),
            },
        });
        console.log(`✅ Driver updated in branch ${branchId}: ${driver.name}`);
        res.json(driver);
    }
    catch (e) {
        console.error('Update driver error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:driverId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, driverId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const driver = await index_1.prisma.driver.findFirst({ where: { id: driverId, branchId } });
        if (!driver)
            return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
        const deliveryCount = await index_1.prisma.order.count({ where: { driverId } });
        if (deliveryCount > 0) {
            await index_1.prisma.driver.update({ where: { id: driverId }, data: { isActive: false } });
            return res.json({ success: true, softDelete: true, message: 'تم تعطيل السائق لوجود طلبات مرتبطة به' });
        }
        await index_1.prisma.driver.delete({ where: { id: driverId } });
        console.log(`🗑️ Driver deleted from branch ${branchId}: ${driver.name}`);
        res.json({ success: true, hardDelete: true, message: 'تم حذف السائق بنجاح' });
    }
    catch (e) {
        console.error('Delete driver error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:driverId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, driverId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const driver = await index_1.prisma.driver.findFirst({ where: { id: driverId, branchId } });
        if (!driver)
            return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
        const updated = await index_1.prisma.driver.update({
            where: { id: driverId },
            data: { isActive: true },
        });
        console.log(`✅ Driver reactivated in branch ${branchId}: ${updated.name}`);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate driver error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:driverId/force', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, driverId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const driver = await index_1.prisma.driver.findFirst({ where: { id: driverId, branchId } });
        if (!driver)
            return res.status(404).json({ error: 'السائق غير موجود في هذا الفرع' });
        const deliveryCount = await index_1.prisma.order.count({ where: { driverId } });
        // Null out driverId on orders first (driverId is nullable, no SetNull on schema)
        // then DriverDelivery records cascade-delete with the driver
        await index_1.prisma.order.updateMany({ where: { driverId }, data: { driverId: null, driverName: null } });
        await index_1.prisma.driver.delete({ where: { id: driverId } });
        console.log(`💥 Driver FORCE DELETED from branch ${branchId}: ${driver.name} (${deliveryCount} deliveries preserved)`);
        res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للسائق', deliveryCount });
    }
    catch (e) {
        console.error('Force delete driver error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=drivers.js.map