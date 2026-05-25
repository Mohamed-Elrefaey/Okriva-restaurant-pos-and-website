"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const bcryptjs_1 = __importDefault(require("bcryptjs"));
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const BCRYPT_ROUNDS = 10;
async function isPinAlreadyUsed(pin, restaurantId, excludeUserId) {
    const users = await index_1.prisma.user.findMany({
        where: { branch: { restaurantId }, ...(excludeUserId ? { id: { not: excludeUserId } } : {}) },
        select: { id: true, pin: true },
    });
    for (const u of users) {
        const isMatch = u.pin.startsWith('$2')
            ? await bcryptjs_1.default.compare(pin, u.pin)
            : u.pin === pin;
        if (isMatch)
            return true;
    }
    return false;
}
const router = (0, express_1.Router)();
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const restaurantId = req.restaurantId;
        const users = await index_1.prisma.user.findMany({
            where: {
                branch: { restaurantId }
            },
            include: {
                branch: {
                    select: { id: true, nameAr: true, name: true }
                }
            },
            orderBy: { createdAt: 'desc' },
        });
        res.json(users);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب المستخدمين' });
    }
});
router.get('/offline-sync', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.branchId;
        const cashiers = await index_1.prisma.user.findMany({
            where: { branchId, role: 'CASHIER', isActive: true },
            select: { id: true, name: true, username: true, pin: true, role: true, isActive: true, branchId: true }
        });
        for (const cashier of cashiers) {
            await index_1.prisma.offlineUserCache.upsert({
                where: { branchId_userId: { branchId, userId: cashier.id } },
                update: { name: cashier.name, username: cashier.username, pin: cashier.pin, role: cashier.role, isActive: cashier.isActive, lastSyncAt: new Date() },
                create: { branchId, userId: cashier.id, name: cashier.name, username: cashier.username, pin: cashier.pin, role: cashier.role, isActive: cashier.isActive }
            });
        }
        await index_1.prisma.offlineUserCache.deleteMany({
            where: { branchId, userId: { notIn: cashiers.map(c => c.id) } }
        });
        res.json({ success: true, cashiers, count: cashiers.length, message: 'Cashiers synced for offline use' });
    }
    catch (error) {
        console.error('Offline sync error:', error);
        res.status(500).json({ error: error.message });
    }
});
router.get('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const user = await index_1.prisma.user.findFirst({
            where: { id: req.params.id, branch: { restaurantId: req.restaurantId } },
            include: {
                branch: {
                    select: { id: true, nameAr: true, name: true }
                }
            },
        });
        if (!user) {
            return res.status(404).json({ error: 'المستخدم غير موجود' });
        }
        res.json(user);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب المستخدم' });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, username, pin, phone, role, branchId, isActive } = req.body;
        const restaurantId = req.restaurantId;
        if (!name || !pin) {
            return res.status(400).json({ error: 'الاسم والرقم السري مطلوبان' });
        }
        if (!/^\d{4,6}$/.test(pin)) {
            return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4-6 أرقام' });
        }
        if (role === 'CASHIER' && !branchId) {
            return res.status(400).json({ error: 'الفرع مطلوب للمستخدمين الكاشير' });
        }
        if (branchId) {
            const branch = await index_1.prisma.branch.findFirst({
                where: { id: branchId, restaurantId, isActive: true }
            });
            if (!branch) {
                return res.status(400).json({ error: 'الفرع المحدد غير صالح' });
            }
        }
        if (await isPinAlreadyUsed(pin, restaurantId)) {
            return res.status(400).json({ error: 'الرقم السري مستخدم بالفعل' });
        }
        const hashedPin = await bcryptjs_1.default.hash(pin, BCRYPT_ROUNDS);
        const user = await index_1.prisma.user.create({
            data: {
                name,
                username: username || name.toLowerCase().replace(/\s+/g, '_') + '_' + Date.now(),
                pin: hashedPin,
                phone,
                role: role || 'CASHIER',
                isActive: isActive ?? true,
                branchId: role === 'CASHIER' ? branchId : req.branchId,
            },
            include: {
                branch: {
                    select: { id: true, nameAr: true, name: true }
                }
            },
        });
        res.status(201).json(user);
    }
    catch (error) {
        console.error('Create user error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء المستخدم' });
    }
});
router.put('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        const { name, pin, phone, role, branchId, isActive } = req.body;
        const restaurantId = req.restaurantId;
        const existingUser = await index_1.prisma.user.findFirst({
            where: { id, branch: { restaurantId } }
        });
        if (!existingUser) {
            return res.status(404).json({ error: 'المستخدم غير موجود' });
        }
        const effectiveRole = role ?? existingUser.role;
        if (effectiveRole === 'CASHIER' && !branchId && existingUser.role === 'CASHIER') {
            return res.status(400).json({ error: 'الفرع مطلوب للمستخدمين الكاشير' });
        }
        if (branchId) {
            const branch = await index_1.prisma.branch.findFirst({
                where: { id: branchId, restaurantId, isActive: true }
            });
            if (!branch) {
                return res.status(400).json({ error: 'الفرع المحدد غير صالح' });
            }
        }
        if (pin !== undefined) {
            if (await isPinAlreadyUsed(pin, restaurantId, id)) {
                return res.status(400).json({ error: 'الرقم السري مستخدم بالفعل' });
            }
        }
        const updateData = {};
        if (name !== undefined)
            updateData.name = name;
        if (pin !== undefined)
            updateData.pin = await bcryptjs_1.default.hash(pin, BCRYPT_ROUNDS);
        if (phone !== undefined)
            updateData.phone = phone;
        if (role !== undefined)
            updateData.role = role;
        if (isActive !== undefined)
            updateData.isActive = isActive;
        updateData.branchId = effectiveRole === 'CASHIER' ? branchId ?? existingUser.branchId : null;
        const updated = await index_1.prisma.user.update({
            where: { id },
            data: updateData,
            include: {
                branch: {
                    select: { id: true, nameAr: true, name: true }
                }
            },
        });
        res.json(updated);
    }
    catch (error) {
        console.error('Update user error:', error);
        res.status(500).json({ error: 'خطأ في تحديث المستخدم' });
    }
});
router.post('/:id/reset-pin', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        const { newPin } = req.body;
        const restaurantId = req.restaurantId;
        if (!newPin || !/^\d{4,6}$/.test(newPin)) {
            return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4-6 أرقام' });
        }
        const user = await index_1.prisma.user.findFirst({
            where: { id, branch: { restaurantId } }
        });
        if (!user) {
            return res.status(404).json({ error: 'المستخدم غير موجود' });
        }
        const hashedNewPin = await bcryptjs_1.default.hash(newPin, BCRYPT_ROUNDS);
        const updatedUser = await index_1.prisma.user.update({
            where: { id },
            data: { pin: hashedNewPin },
        });
        // Keep OfflineUserCache in sync
        await index_1.prisma.offlineUserCache.updateMany({
            where: { userId: id },
            data: { pin: hashedNewPin },
        });
        res.json({ success: true, message: 'تم إعادة تعيين الرقم السري', user: updatedUser });
    }
    catch (error) {
        console.error('Reset PIN error:', error);
        res.status(500).json({ error: 'خطأ في إعادة تعيين الرقم السري' });
    }
});
router.delete('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        const restaurantId = req.restaurantId;
        const user = await index_1.prisma.user.findFirst({
            where: { id, branch: { restaurantId } }
        });
        if (!user) {
            return res.status(404).json({ error: 'المستخدم غير موجود' });
        }
        if (user.id === req.userId) {
            return res.status(400).json({ error: 'لا يمكنك حذف حسابك الخاص' });
        }
        await index_1.prisma.user.delete({ where: { id } });
        res.json({ success: true, message: 'تم حذف المستخدم بنجاح' });
    }
    catch (error) {
        console.error('Delete user error:', error);
        res.status(500).json({ error: 'خطأ في حذف المستخدم' });
    }
});
exports.default = router;
//# sourceMappingURL=users.js.map