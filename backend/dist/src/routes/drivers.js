"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
router.get('/', async (req, res) => {
    try {
        const { isActive } = req.query;
        const where = { branchId: req.branchId };
        if (isActive !== undefined)
            where.isActive = isActive === 'true';
        const drivers = await index_1.prisma.driver.findMany({
            where,
            include: {
                _count: { select: { deliveries: true } },
            },
            orderBy: { name: 'asc' },
        });
        res.json(drivers);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب السواقين' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const driver = await index_1.prisma.driver.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: {
                _count: { select: { deliveries: true } },
            },
        });
        if (!driver) {
            return res.status(404).json({ error: 'السواق غير موجود' });
        }
        res.json(driver);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب بيانات السواق' });
    }
});
router.post('/', async (req, res) => {
    try {
        const { name, phone } = req.body;
        if (!name || !phone) {
            return res.status(400).json({ error: 'الاسم ورقم التليفون مطلوبان' });
        }
        const driver = await index_1.prisma.driver.create({
            data: {
                name,
                phone,
                branchId: req.branchId,
            },
        });
        res.status(201).json(driver);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في إنشاء السواق' });
    }
});
router.put('/:id', async (req, res) => {
    try {
        const { name, phone, isActive } = req.body;
        const existing = await index_1.prisma.driver.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!existing) {
            return res.status(404).json({ error: 'السواق غير موجود' });
        }
        const driver = await index_1.prisma.driver.update({
            where: { id: req.params.id },
            data: {
                ...(name !== undefined && { name }),
                ...(phone !== undefined && { phone }),
                ...(isActive !== undefined && { isActive }),
            },
        });
        res.json(driver);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث بيانات السواق' });
    }
});
router.delete('/:id', async (req, res) => {
    try {
        const existing = await index_1.prisma.driver.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: { _count: { select: { deliveries: true } } },
        });
        if (!existing) {
            return res.status(404).json({ error: 'السواق غير موجود' });
        }
        // Hard-delete: nullify driver references on orders, then delete driver row.
        // Same logic as branches/drivers.ts force-delete for consistency.
        await index_1.prisma.$transaction(async (tx) => {
            await tx.order.updateMany({
                where: { driverId: existing.id },
                data: { driverId: null, driverName: null },
            });
            await tx.driverDelivery.deleteMany({ where: { driverId: existing.id } });
            await tx.driver.delete({ where: { id: existing.id } });
        });
        res.json({
            success: true,
            message: 'تم حذف السواق نهائياً',
            hadDeliveries: existing._count.deliveries > 0,
        });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في حذف السواق' });
    }
});
router.get('/:id/deliveries', async (req, res) => {
    try {
        const { from, to } = req.query;
        const where = {
            driverId: req.params.id,
            driver: { branchId: req.branchId },
        };
        if (from || to) {
            where.createdAt = {};
            if (from)
                where.createdAt.gte = new Date(from);
            if (to)
                where.createdAt.lte = new Date(to);
        }
        const deliveries = await index_1.prisma.driverDelivery.findMany({
            where,
            include: {
                order: {
                    include: {
                        items: { include: { extras: true, size: true } },
                        area: true,
                    },
                },
            },
            orderBy: { createdAt: 'desc' },
        });
        res.json(deliveries);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب التوصيلات' });
    }
});
exports.default = router;
//# sourceMappingURL=drivers.js.map