"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
/**
 * GET /api/branches
 * Returns all branches for the authenticated admin's restaurant
 */
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const branches = await index_1.prisma.branch.findMany({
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
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/branches/:branchId
 * Returns a single branch (must belong to admin's restaurant)
 */
router.get('/:branchId', auth_1.requireAdmin, async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
            include: {
                _count: { select: { users: true, orders: true, customers: true } },
            },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        res.json(branch);
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * PUT /api/branches/:branchId
 * Update branch info
 */
router.put('/:branchId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, address, phone, isActive, acceptingWebOrders } = req.body;
        const existing = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
        });
        if (!existing)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        const branch = await index_1.prisma.branch.update({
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
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * PATCH /api/branches/:branchId/toggle-web-orders
 * Toggle web orders for a specific branch
 */
router.patch('/:branchId/toggle-web-orders', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        const { acceptingWebOrders } = req.body;
        const restaurantId = req.restaurantId;
        if (acceptingWebOrders === undefined) {
            return res.status(400).json({ error: 'acceptingWebOrders مطلوب' });
        }
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: branchId, restaurantId, isActive: true }
        });
        if (!branch) {
            return res.status(404).json({ error: 'الفرع غير موجود' });
        }
        const updatedBranch = await index_1.prisma.branch.update({
            where: { id: branchId },
            data: { acceptingWebOrders },
        });
        console.log(`🔄 Branch ${branch.nameAr}: Web orders ${acceptingWebOrders ? 'ENABLED' : 'DISABLED'}`);
        const io = req.app.get('io');
        // Notify POS of this branch
        io.to(`pos_${branchId}`).emit('web_orders_status_changed', {
            branchId,
            acceptingWebOrders,
            restaurantSlug: branch.slug
        });
        // Notify customer web clients
        io.to(`restaurant_${branch.slug}`).emit('branch_web_orders_changed', {
            branchId,
            branchName: branch.nameAr,
            acceptingWebOrders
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
    }
    catch (error) {
        console.error('Toggle web orders error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * PUT /api/branches/:branchId/users/:userId/pin
 * Reset PIN for a user in the branch
 */
router.put('/:branchId/users/:userId/pin', auth_1.requireAdmin, async (req, res) => {
    try {
        const { pin } = req.body;
        if (!pin || pin.length < 4) {
            return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4 أرقام على الأقل' });
        }
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        const user = await index_1.prisma.user.findFirst({
            where: { id: req.params.userId, branchId: req.params.branchId },
        });
        if (!user)
            return res.status(404).json({ error: 'المستخدم غير موجود' });
        await index_1.prisma.user.update({
            where: { id: req.params.userId },
            data: { pin },
        });
        res.json({ success: true });
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/branches/:branchId/users
 * List users for a branch
 */
router.get('/:branchId/users', auth_1.requireAdmin, async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        const users = await index_1.prisma.user.findMany({
            where: { branchId: req.params.branchId },
            select: { id: true, name: true, username: true, role: true, isActive: true, createdAt: true },
        });
        res.json(users);
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * DELETE /api/branches/:branchId
 * Delete a branch (and all its data via cascade). Cannot delete the main branch.
 */
router.delete('/:branchId', auth_1.requireAdmin, async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        if (branch.isMain)
            return res.status(400).json({ error: 'لا يمكن حذف الفرع الرئيسي' });
        await index_1.prisma.branch.delete({ where: { id: req.params.branchId } });
        res.json({ success: true });
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=branches.js.map