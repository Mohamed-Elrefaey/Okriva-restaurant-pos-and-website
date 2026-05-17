"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
async function resolveRestaurantId(req) {
    if (req.branchId)
        return req.branchId;
    const queryRid = req.query.restaurantId;
    if (queryRid)
        return queryRid;
    const slug = req.query.restaurantSlug || req.restaurantSlug;
    if (slug) {
        const restaurant = await index_1.prisma.branch.findUnique({ where: { slug } });
        if (restaurant)
            return restaurant.id;
    }
    return null;
}
router.get('/', async (req, res) => {
    try {
        const { search, categoryId, isAvailable } = req.query;
        const branchId = await resolveRestaurantId(req);
        if (!branchId) {
            return res.status(400).json({ error: 'معرف المطعم غير موجود' });
        }
        const where = {
            branchId,
            isActive: true,
            category: { isActive: true }
        };
        if (search) {
            where.OR = [
                { name: { contains: search } },
                { nameAr: { contains: search } },
            ];
        }
        if (categoryId) {
            where.categoryId = categoryId;
        }
        if (isAvailable !== undefined) {
            where.isAvailable = isAvailable === 'true';
        }
        const products = await index_1.prisma.product.findMany({
            where,
            include: {
                category: { select: { id: true, name: true, nameAr: true, isActive: true, sortOrder: true } },
                sizes: true,
                extras: true,
            },
            orderBy: { name: 'asc' },
        });
        console.log(`📦 Found ${products.length} products with active categories`);
        res.json(products);
    }
    catch (error) {
        console.error('Get products error:', error);
        res.status(500).json({ error: 'خطأ في جلب المنتجات' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const branchId = await resolveRestaurantId(req);
        if (!branchId) {
            return res.status(400).json({ error: 'معرف المطعم غير موجود' });
        }
        const product = await index_1.prisma.product.findFirst({
            where: { id: req.params.id, branchId, category: { isActive: true } },
            include: {
                category: true,
                sizes: true,
                extras: true,
            },
        });
        if (!product) {
            return res.status(404).json({ error: 'المنتج غير موجود' });
        }
        res.json(product);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب المنتج' });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, description, descriptionAr, imageUrl, categoryId, basePrice, cost, prepTime, type, sizes, extraIds } = req.body;
        // Validate category exists and belongs to the same restaurant
        const category = await index_1.prisma.category.findFirst({
            where: { id: categoryId, branchId: req.branchId }
        });
        if (!category) {
            return res.status(400).json({ error: 'القسم غير موجود في هذا المطعم' });
        }
        const product = await index_1.prisma.product.create({
            data: {
                name,
                nameAr,
                description,
                descriptionAr,
                imageUrl,
                categoryId,
                basePrice,
                cost,
                prepTime,
                type,
                branchId: req.branchId,
                sizes: sizes ? { create: sizes } : undefined,
                extras: extraIds && extraIds.length > 0
                    ? { connect: extraIds.map((id) => ({ id })) }
                    : undefined,
            },
            include: { sizes: true, extras: true },
        });
        res.status(201).json(product);
    }
    catch (error) {
        console.error('Create product error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء المنتج' });
    }
});
router.put('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        const { name, nameAr, description, descriptionAr, imageUrl, categoryId, basePrice, cost, prepTime, type, isActive, isAvailable, sizes, extraIds } = req.body;
        const branchId = req.branchId;
        const existing = await index_1.prisma.product.findFirst({
            where: { id, branchId },
        });
        if (!existing) {
            return res.status(404).json({ error: 'المنتج غير موجود' });
        }
        // Validate category if changing it
        if (categoryId) {
            const category = await index_1.prisma.category.findFirst({
                where: { id: categoryId, branchId }
            });
            if (!category) {
                return res.status(400).json({ error: 'القسم غير موجود في هذا المطعم' });
            }
        }
        await index_1.prisma.productSize.deleteMany({ where: { productId: id } });
        const product = await index_1.prisma.product.update({
            where: { id },
            data: {
                name,
                nameAr,
                description,
                descriptionAr,
                imageUrl,
                categoryId,
                basePrice,
                cost,
                prepTime,
                type,
                isActive,
                isAvailable,
                sizes: sizes && sizes.length > 0
                    ? {
                        create: sizes.map((s) => ({
                            name: s.name || s.nameAr,
                            nameAr: s.nameAr,
                            price: s.price,
                            sku: s.sku || '',
                            prepTime: s.prepTime ?? 15,
                            cost: s.cost ?? 0,
                            isDefault: s.isDefault ?? false,
                        })),
                    }
                    : undefined,
                extras: {
                    set: extraIds ? extraIds.map((eid) => ({ id: eid })) : [],
                },
            },
            include: { sizes: true, extras: true, category: true },
        });
        res.json(product);
    }
    catch (error) {
        console.error('Update product error:', error);
        res.status(500).json({ error: 'خطأ في تحديث المنتج' });
    }
});
router.delete('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        const branchId = req.branchId;
        const existing = await index_1.prisma.product.findFirst({
            where: { id, branchId },
        });
        if (!existing) {
            return res.status(404).json({ error: 'المنتج غير موجود' });
        }
        await index_1.prisma.productSize.deleteMany({ where: { productId: id } });
        await index_1.prisma.product.delete({ where: { id } });
        res.json({ success: true });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في حذف المنتج' });
    }
});
router.patch('/:id/availability', auth_1.requireAdmin, async (req, res) => {
    try {
        const { isAvailable } = req.body;
        const product = await index_1.prisma.product.update({
            where: { id: req.params.id, branchId: req.branchId },
            data: { isAvailable },
        });
        res.json(product);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث التوفر' });
    }
});
exports.default = router;
//# sourceMappingURL=products.js.map