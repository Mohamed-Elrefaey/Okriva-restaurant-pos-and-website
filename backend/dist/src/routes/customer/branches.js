"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const router = (0, express_1.Router)();
/**
 * GET /api/customer/branches/accepting?restaurantSlug=X
 * Returns all active branches that accept web orders, each with their active areas.
 * Used by customer web to populate the area selector.
 */
router.get('/accepting', async (req, res) => {
    try {
        const { restaurantSlug } = req.query;
        if (!restaurantSlug) {
            return res.status(400).json({ error: 'restaurantSlug مطلوب' });
        }
        const restaurant = await index_1.prisma.restaurant.findUnique({
            where: { slug: restaurantSlug, isActive: true },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'المطعم غير موجود' });
        }
        const branches = await index_1.prisma.branch.findMany({
            where: {
                restaurantId: restaurant.id,
                isActive: true,
                acceptingWebOrders: true,
            },
            select: {
                id: true,
                name: true,
                nameAr: true,
                slug: true,
                acceptingWebOrders: true,
                areas: {
                    where: { isActive: true },
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        deliveryFee: true,
                        minOrder: true,
                        estimatedTime: true,
                        isActive: true,
                    },
                    orderBy: { deliveryFee: 'asc' },
                },
            },
            orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
        });
        console.log(`🌐 Customer branches for ${restaurant.name}: ${branches.length} accepting branch(es)`);
        res.json(branches);
    }
    catch (error) {
        console.error('Get accepting branches error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/customer/branches/by-area?areaId=X
 * Returns the branch that owns the given area, used for pre-submission validation.
 */
router.get('/by-area', async (req, res) => {
    try {
        const { areaId } = req.query;
        if (!areaId) {
            return res.status(400).json({ error: 'areaId مطلوب' });
        }
        const area = await index_1.prisma.area.findUnique({
            where: { id: areaId },
            include: {
                branch: {
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        slug: true,
                        isActive: true,
                        acceptingWebOrders: true,
                    },
                },
            },
        });
        if (!area) {
            return res.status(404).json({ error: 'المنطقة غير موجودة' });
        }
        res.json({
            area: {
                id: area.id,
                nameAr: area.nameAr,
                deliveryFee: area.deliveryFee,
                isActive: area.isActive,
            },
            branch: area.branch,
        });
    }
    catch (error) {
        console.error('Get branch by area error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=branches.js.map