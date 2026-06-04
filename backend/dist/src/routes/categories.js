"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
router.get('/', async (req, res) => {
    try {
        console.log('📦 GET /api/categories called');
        const restaurantSlug = req.query.restaurantSlug || req.restaurantSlug;
        let branchId = req.branchId || req.query.restaurantId;
        if (!branchId && restaurantSlug) {
            const restaurant = await index_1.prisma.branch.findUnique({ where: { slug: restaurantSlug } });
            if (restaurant) {
                branchId = restaurant.id;
            }
        }
        if (!branchId) {
            return res.status(400).json({ error: 'معرف المطعم غير موجود' });
        }
        const categories = await index_1.prisma.category.findMany({
            where: { isActive: true, branchId },
            orderBy: { sortOrder: 'asc' },
            include: {
                _count: {
                    select: {
                        products: {
                            where: { isActive: true, isAvailable: true }
                        }
                    }
                }
            },
        });
        console.log(`📋 Found ${categories.length} active categories`);
        res.json(categories);
    }
    catch (error) {
        console.error('Get categories error:', error);
        res.status(500).json({ error: 'خطأ في جلب التصنيفات' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const restaurantSlug = req.query.restaurantSlug || req.restaurantSlug;
        let branchId = req.branchId || req.query.restaurantId;
        if (!branchId && restaurantSlug) {
            const restaurant = await index_1.prisma.branch.findUnique({ where: { slug: restaurantSlug } });
            if (restaurant)
                branchId = restaurant.id;
        }
        if (!branchId) {
            return res.status(400).json({ error: 'معرف المطعم غير موجود' });
        }
        const category = await index_1.prisma.category.findFirst({
            where: { id: req.params.id, branchId, isActive: true },
            include: {
                _count: {
                    select: {
                        products: {
                            where: { isActive: true, isAvailable: true }
                        }
                    }
                }
            },
        });
        if (!category) {
            return res.status(404).json({ error: 'التصنيف غير موجود' });
        }
        res.json(category);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب التصنيف' });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, sortOrder, imageUrl } = req.body;
        const category = await index_1.prisma.category.create({
            data: { name, nameAr, sortOrder: sortOrder || 0, imageUrl, branchId: req.branchId },
        });
        res.json(category);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في إنشاء التصنيف' });
    }
});
router.put('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, sortOrder, imageUrl, isActive } = req.body;
        const category = await index_1.prisma.category.update({
            where: { id: req.params.id, branchId: req.branchId },
            data: { name, nameAr, sortOrder, imageUrl, isActive },
        });
        res.json(category);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث التصنيف' });
    }
});
router.delete('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const category = await index_1.prisma.category.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: { _count: { select: { products: true } } },
        });
        if (!category) {
            return res.status(404).json({ error: 'التصنيف غير موجود' });
        }
        // Cascade: delete all products in this category first
        const deletedProducts = await index_1.prisma.$transaction(async (tx) => {
            const products = await tx.product.findMany({
                where: { categoryId: category.id },
                select: { id: true },
            });
            if (products.length > 0) {
                const ids = products.map((p) => p.id);
                await tx.productSize.deleteMany({ where: { productId: { in: ids } } });
                // Implicit many-to-many (GlobalExtra ↔ Product) is auto-cascaded
                await tx.product.deleteMany({ where: { id: { in: ids } } });
            }
            await tx.category.delete({ where: { id: category.id } });
            return products.length;
        });
        res.json({ success: true, deletedProducts });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في حذف التصنيف' });
    }
});
exports.default = router;
//# sourceMappingURL=categories.js.map