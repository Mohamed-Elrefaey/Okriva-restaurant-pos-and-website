"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const jsonwebtoken_1 = __importDefault(require("jsonwebtoken"));
const index_1 = require("../index");
const router = (0, express_1.Router)();
const JWT_SECRET = process.env.JWT_SECRET || 'quickserve_secret_key_2024';
/**
 * POST /api/auth/login
 * Body: { pin, appType, branchSlug }
 * Backward compat: also accepts restaurantSlug (treated as branchSlug)
 */
router.post('/login', async (req, res) => {
    try {
        let { pin, appType, branchSlug, restaurantSlug } = req.body;
        // Backward compat: restaurantSlug is treated as branchSlug
        const slug = branchSlug || restaurantSlug || req.headers['x-restaurant-slug'] || '';
        console.log('\n========== LOGIN REQUEST ==========');
        console.log('PIN:', pin);
        console.log('App Type:', appType);
        console.log('Branch Slug:', slug);
        console.log('===================================\n');
        if (!pin) {
            return res.status(400).json({ success: false, code: 'PIN_REQUIRED', message: 'الرقم السري مطلوب' });
        }
        let branch = null;
        if (slug) {
            branch = await index_1.prisma.branch.findUnique({
                where: { slug },
                include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
            });
            if (!branch) {
                console.log(`❌ Branch not found for slug: "${slug}"`);
                // Fallback: first active main branch
                branch = await index_1.prisma.branch.findFirst({
                    where: { isActive: true, isMain: true },
                    include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
                });
                if (branch)
                    console.log(`   Fallback to main branch: ${branch.name} (${branch.slug})`);
            }
        }
        else {
            branch = await index_1.prisma.branch.findFirst({
                where: { isActive: true, isMain: true },
                include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
            });
            if (branch)
                console.log(`   No slug provided, using first active main branch: ${branch.name}`);
        }
        if (!branch || !branch.isActive) {
            return res.status(404).json({ success: false, code: 'BRANCH_NOT_FOUND', message: 'الفرع غير موجود أو غير نشط' });
        }
        if (!branch.restaurant?.isActive) {
            return res.status(403).json({ success: false, code: 'RESTAURANT_INACTIVE', message: 'المطعم متوقف حالياً' });
        }
        console.log(`✅ Found branch: ${branch.name} (${branch.slug}) ID: ${branch.id}`);
        const user = await index_1.prisma.user.findFirst({
            where: { pin, branchId: branch.id, isActive: true },
        });
        if (!user) {
            console.log(`❌ No user found with PIN: ${pin} in branch: ${branch.id}`);
            return res.status(401).json({ success: false, code: 'INVALID_PIN', message: 'الرقم السري غير صحيح' });
        }
        console.log(`✅ Found user: ${user.name} (${user.role})`);
        if (appType === 'pos' && user.role !== 'cashier') {
            return res.status(403).json({
                success: false, code: 'WRONG_APP',
                message: user.role === 'admin'
                    ? 'هذا الحساب مخصص للأدمن. الرجاء استخدام لوحة التحكم'
                    : 'هذا الحساب غير مصرح له باستخدام نظام الكاشير',
            });
        }
        if (appType === 'admin' && user.role !== 'admin') {
            return res.status(403).json({
                success: false, code: 'WRONG_APP',
                message: user.role === 'cashier'
                    ? 'هذا الحساب مخصص للكاشير. الرجاء استخدام برنامج الكاشير'
                    : 'هذا الحساب غير مصرح له باستخدام لوحة التحكم',
            });
        }
        console.log(`✅ Login successful for ${user.name} (${user.role})`);
        const jwtPayload = {
            id: user.id,
            userId: user.id,
            role: user.role,
            branchId: branch.id,
            restaurantId: branch.restaurantId,
            branchSlug: branch.slug,
            restaurantSlug: branch.restaurant.slug,
            name: user.name,
        };
        const token = jsonwebtoken_1.default.sign(jwtPayload, JWT_SECRET, { expiresIn: '24h' });
        res.json({
            success: true,
            token,
            user: {
                id: user.id,
                name: user.name,
                username: user.username,
                role: user.role,
                phone: user.phone,
                isActive: user.isActive,
                createdAt: user.createdAt,
                restaurantId: branch.id, // branchId in the "restaurantId" field for backward compat
            },
            restaurant: {
                id: branch.id,
                name: branch.name,
                nameAr: branch.nameAr,
                slug: branch.slug,
                restaurantId: branch.restaurantId,
                restaurantSlug: branch.restaurant.slug,
            },
        });
    }
    catch (error) {
        console.error('Login error:', error);
        res.status(500).json({ success: false, code: 'SERVER_ERROR', message: 'خطأ في تسجيل الدخول' });
    }
});
router.get('/info', async (req, res) => {
    try {
        const slug = req.query.restaurantSlug || req.query.branchSlug || req.branchSlug;
        let branch = null;
        if (slug) {
            branch = await index_1.prisma.branch.findUnique({
                where: { slug },
                select: { id: true, name: true, nameAr: true, slug: true },
            });
        }
        if (!branch) {
            branch = await index_1.prisma.branch.findFirst({
                where: { isActive: true },
                select: { id: true, name: true, nameAr: true, slug: true },
            });
        }
        res.json({ restaurant: branch || null });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب معلومات الفرع' });
    }
});
router.post('/verify', async (req, res) => {
    try {
        const { token } = req.body;
        const decoded = jsonwebtoken_1.default.verify(token, JWT_SECRET);
        const user = await index_1.prisma.user.findUnique({
            where: { id: decoded.userId || decoded.id },
            select: { id: true, name: true, role: true, phone: true, branchId: true },
        });
        res.json({ valid: !!user, user });
    }
    catch (error) {
        res.json({ valid: false });
    }
});
router.post('/offline-login', async (req, res) => {
    try {
        res.json({ success: true, offlineMode: true, message: 'Offline login accepted' });
    }
    catch (error) {
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=auth.js.map