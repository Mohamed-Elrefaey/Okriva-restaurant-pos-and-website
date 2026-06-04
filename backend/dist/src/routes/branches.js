"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const crypto_1 = __importDefault(require("crypto"));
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
// ── generateApiKey helper ────────────────────────────────────────────────────
function generateApiKey() {
    return 'qs_' + crypto_1.default.randomBytes(32).toString('hex');
}
/**
 * POST /api/branches
 * Create a new branch with an auto-generated API key.
 * Returns the branch data including the apiKey (shown once).
 */
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, address, phone, isMain } = req.body;
        if (!name)
            return res.status(400).json({ error: 'اسم الفرع مطلوب' });
        const restaurantId = req.restaurantId;
        if (!restaurantId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        // Build unique slug from name
        const baseSlug = (nameAr ?? name)
            .toLowerCase()
            .replace(/\s+/g, '-')
            .replace(/[^\w-]/g, '');
        let slug = baseSlug || `branch-${Date.now()}`;
        // Ensure uniqueness
        const existing = await index_1.prisma.branch.findUnique({ where: { slug } });
        if (existing)
            slug = `${slug}-${Date.now()}`;
        const apiKey = generateApiKey();
        // If this branch is flagged as main, clear isMain on others
        if (isMain) {
            await index_1.prisma.branch.updateMany({
                where: { restaurantId },
                data: { isMain: false },
            });
        }
        const branch = await index_1.prisma.branch.create({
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
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * POST /api/branches/:branchId/regenerate-key
 * Generate a new API key for a branch (invalidates the old one).
 */
router.post('/:branchId/regenerate-key', auth_1.requireAdmin, async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        const newKey = generateApiKey();
        await index_1.prisma.branch.update({
            where: { id: branch.id },
            data: { apiKey: newKey },
        });
        res.json({
            success: true,
            branchId: branch.id,
            apiKey: newKey,
            _note: 'يجب تحديث الجهاز المرتبط بهذا الفرع بالـ API key الجديد',
        });
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/branches/:branchId/qr-config
 * Returns the QR code data for setting up a branch device.
 * Admin only. Does NOT expose the full apiKey in logs.
 */
router.get('/:branchId/qr-config', auth_1.requireAdmin, async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findFirst({
            where: { id: req.params.branchId, restaurantId: req.restaurantId },
            select: { id: true, name: true, nameAr: true, apiKey: true, isMain: true },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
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
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=branches.js.map