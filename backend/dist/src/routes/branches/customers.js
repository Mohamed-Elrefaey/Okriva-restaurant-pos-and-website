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
        const { search, limit } = req.query;
        const where = { branchId };
        if (search) {
            where.OR = [
                { name: { contains: search } },
                { phone: { contains: search } },
            ];
        }
        const customers = await index_1.prisma.customer.findMany({
            where,
            include: { addresses: { include: { area: true } } },
            orderBy: { lastOrderAt: 'desc' },
            take: limit ? parseInt(limit) : 100,
        });
        res.json(customers);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.get('/:customerId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, customerId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const customer = await index_1.prisma.customer.findFirst({
            where: { id: customerId, branchId },
            include: { addresses: { include: { area: true } }, orders: { orderBy: { createdAt: 'desc' }, take: 10 } },
        });
        if (!customer)
            return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
        res.json(customer);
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
        const { phone, name } = req.body;
        if (!phone)
            return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
        const existing = await index_1.prisma.customer.findFirst({ where: { branchId, phone } });
        if (existing)
            return res.status(400).json({ error: 'العميل موجود بالفعل في هذا الفرع' });
        const now = new Date();
        const customer = await index_1.prisma.customer.create({
            data: { branchId, phone, name: name || null, totalOrders: 0, totalSpent: 0, firstOrderAt: now, lastOrderAt: now },
        });
        console.log(`✅ Customer created in branch ${branchId}: ${phone}`);
        res.status(201).json(customer);
    }
    catch (e) {
        console.error('Create customer error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:customerId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, customerId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.customer.findFirst({ where: { id: customerId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
        const { name, phone } = req.body;
        const customer = await index_1.prisma.customer.update({
            where: { id: customerId },
            data: {
                ...(name !== undefined && { name }),
                ...(phone !== undefined && { phone }),
            },
        });
        console.log(`✅ Customer updated in branch ${branchId}: ${customer.phone}`);
        res.json(customer);
    }
    catch (e) {
        console.error('Update customer error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:customerId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, customerId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const customer = await index_1.prisma.customer.findFirst({ where: { id: customerId, branchId } });
        if (!customer)
            return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
        const orderCount = await index_1.prisma.order.count({ where: { customerId } });
        if (orderCount > 0) {
            await index_1.prisma.customer.update({ where: { id: customerId }, data: { isActive: false } });
            return res.json({ success: true, softDelete: true, message: 'تم تعطيل العميل لوجود طلبات مرتبطة به' });
        }
        await index_1.prisma.customerAddress.deleteMany({ where: { customerId } });
        await index_1.prisma.customer.delete({ where: { id: customerId } });
        console.log(`🗑️ Customer deleted from branch ${branchId}: ${customer.phone}`);
        res.json({ success: true, hardDelete: true, message: 'تم حذف العميل بنجاح' });
    }
    catch (e) {
        console.error('Delete customer error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:customerId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, customerId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const customer = await index_1.prisma.customer.findFirst({ where: { id: customerId, branchId } });
        if (!customer)
            return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
        const updated = await index_1.prisma.customer.update({
            where: { id: customerId },
            data: { isActive: true },
        });
        console.log(`✅ Customer reactivated in branch ${branchId}: ${updated.phone}`);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate customer error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:customerId/force', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, customerId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const customer = await index_1.prisma.customer.findFirst({ where: { id: customerId, branchId } });
        if (!customer)
            return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
        const orderCount = await index_1.prisma.order.count({ where: { customerId } });
        // CustomerAddress cascade-deletes; Order.customerId → NULL via onDelete: SetNull
        // Orders retain customerPhone + customerName (denormalized fields)
        await index_1.prisma.customer.delete({ where: { id: customerId } });
        console.log(`💥 Customer FORCE DELETED from branch ${branchId}: ${customer.name || customer.phone} (${orderCount} orders preserved)`);
        res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للعميل', orderCount });
    }
    catch (e) {
        console.error('Force delete customer error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=customers.js.map