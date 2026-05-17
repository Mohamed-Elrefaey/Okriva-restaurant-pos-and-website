"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const router = (0, express_1.Router)();
// GET /api/customer/restaurants — List all active restaurants with web-orders status
router.get('/restaurants', async (req, res) => {
    try {
        const restaurants = await index_1.prisma.restaurant.findMany({
            where: { isActive: true },
            include: {
                branches: {
                    where: { isActive: true },
                    select: {
                        id: true,
                        acceptingWebOrders: true,
                        branchStatus: { select: { isPosConnected: true } },
                    },
                },
                _count: { select: { branches: { where: { isActive: true } } } },
            },
            orderBy: { name: 'asc' },
        });
        res.json(restaurants.map((r) => ({
            id: r.id,
            name: r.name,
            nameAr: r.nameAr,
            slug: r.slug,
            isActive: r.isActive,
            branchCount: r._count.branches,
            // Accepting only when admin enabled it AND POS is live
            acceptingWebOrders: r.branches.some((b) => b.acceptingWebOrders && b.branchStatus?.isPosConnected === true),
        })));
    }
    catch (error) {
        console.error('Get customer restaurants error:', error);
        res.status(500).json({ error: error.message });
    }
});
// GET /api/customer/restaurant?slug=X — Restaurant details plus branches
router.get('/restaurant', async (req, res) => {
    try {
        const { slug } = req.query;
        if (!slug) {
            return res.status(400).json({ error: 'slug مطلوب' });
        }
        const restaurant = await index_1.prisma.restaurant.findUnique({
            where: { slug: slug, isActive: true },
            include: {
                branches: {
                    where: { isActive: true },
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        slug: true,
                        acceptingWebOrders: true,
                        isMain: true,
                        branchStatus: { select: { isPosConnected: true } },
                    },
                    orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
                },
                _count: { select: { branches: { where: { isActive: true } } } },
            },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'المطعم غير موجود' });
        }
        // A branch is "live" only when admin enabled it AND the POS is connected
        const isBranchLive = (b) => b.acceptingWebOrders && b.branchStatus?.isPosConnected === true;
        const acceptingWebOrders = restaurant.branches.some(isBranchLive);
        res.json({
            id: restaurant.id,
            name: restaurant.name,
            nameAr: restaurant.nameAr,
            slug: restaurant.slug,
            isActive: restaurant.isActive,
            acceptingWebOrders,
            branches: restaurant.branches.map((b) => ({
                id: b.id,
                name: b.name,
                nameAr: b.nameAr,
                slug: b.slug,
                acceptingWebOrders: isBranchLive(b),
                isMain: b.isMain,
            })),
            branchCount: restaurant._count.branches,
        });
    }
    catch (error) {
        console.error('Get customer restaurant error:', error);
        res.status(500).json({ error: error.message });
    }
});
// GET /api/customer/areas/all?restaurantSlug=X
router.get('/areas/all', async (req, res) => {
    try {
        const { restaurantSlug } = req.query;
        if (!restaurantSlug) {
            return res.status(400).json({ error: 'restaurantSlug مطلوب' });
        }
        const restaurant = await index_1.prisma.restaurant.findUnique({
            where: { slug: restaurantSlug },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'المطعم غير موجود' });
        }
        const areas = await index_1.prisma.area.findMany({
            where: {
                branch: { restaurantId: restaurant.id, isActive: true },
                isActive: true,
            },
            include: {
                branch: {
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        isMain: true,
                        acceptingWebOrders: true,
                        branchStatus: { select: { isPosConnected: true } },
                    },
                },
            },
            orderBy: [{ branch: { isMain: 'desc' } }, { nameAr: 'asc' }],
        });
        // Only include areas from branches that accept web orders
        // POS connection is validated later in check-availability before order placement
        const liveAreas = areas.filter((a) => a.branch.acceptingWebOrders);
        res.json(liveAreas.map((a) => ({
            id: a.id,
            name: a.name,
            nameAr: a.nameAr,
            deliveryFee: a.deliveryFee,
            estimatedTime: a.estimatedTime,
            minOrder: a.minOrder,
            branchId: a.branch.id,
            branchName: a.branch.nameAr || a.branch.name,
            isMainBranch: a.branch.isMain,
            branch: {
                id: a.branch.id,
                name: a.branch.name,
                nameAr: a.branch.nameAr,
                isMain: a.branch.isMain,
                acceptingWebOrders: true,
            },
        })));
    }
    catch (error) {
        console.error('Get all areas error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=restaurant.js.map