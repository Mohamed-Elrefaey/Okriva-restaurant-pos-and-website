"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
/**
 * GET restaurant settings for the current admin's restaurant
 * GET /api/restaurants/settings
 */
router.get('/settings', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId) {
            return res.status(400).json({ error: 'Restaurant ID not found' });
        }
        console.log(`📋 Fetching settings for restaurant: ${branchId}`);
        const restaurant = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: {
                id: true,
                name: true,
                nameAr: true,
                slug: true,
                isActive: true,
                acceptingWebOrders: true,
            },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'Restaurant not found' });
        }
        res.json(restaurant);
    }
    catch (error) {
        console.error('Get settings error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET web orders status for POS
 * GET /api/restaurants/web-orders-status
 */
router.get('/web-orders-status', auth_1.requireAuth, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const restaurant = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: {
                id: true,
                name: true,
                acceptingWebOrders: true,
                isActive: true,
            },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'Restaurant not found' });
        }
        res.json({
            acceptingWebOrders: restaurant.acceptingWebOrders,
            isActive: restaurant.isActive,
        });
    }
    catch (error) {
        console.error('Get web orders status error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * UPDATE acceptingWebOrders for the current admin's restaurant
 * PATCH /api/restaurants/settings/web-orders
 */
router.patch('/settings/web-orders', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { acceptingWebOrders } = req.body;
        if (!branchId) {
            return res.status(400).json({ error: 'Restaurant ID not found' });
        }
        console.log(`🔄 Updating web orders for restaurant: ${branchId} to: ${acceptingWebOrders}`);
        const restaurant = await index_1.prisma.branch.update({
            where: { id: branchId },
            data: { acceptingWebOrders },
        });
        console.log(`✅ ${restaurant.name}: acceptingWebOrders = ${restaurant.acceptingWebOrders}`);
        // Emit to all clients scoped to this restaurant
        const io = req.app.get('io');
        const eventData = {
            restaurantSlug: restaurant.slug,
            acceptingWebOrders: restaurant.acceptingWebOrders,
            timestamp: new Date().toISOString(),
        };
        io.to(`restaurant_${restaurant.slug}`).emit('web_orders_status_changed', eventData);
        io.to(`pos_${branchId}`).emit('web_orders_status_changed', eventData);
        io.to(`admin_${branchId}`).emit('web_orders_status_changed', eventData);
        console.log(`📡 Emitted to restaurant_${restaurant.slug}, pos_${branchId}, admin_${branchId}`);
        res.json({
            success: true,
            acceptingWebOrders: restaurant.acceptingWebOrders,
            branchId: restaurant.id,
            restaurantName: restaurant.name,
        });
    }
    catch (error) {
        console.error('Update web orders error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * TOGGLE web orders acceptance (Cashier can also toggle)
 * PATCH /api/restaurants/toggle-web-orders
 */
router.patch('/toggle-web-orders', auth_1.requireAuth, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { acceptingWebOrders } = req.body;
        if (acceptingWebOrders === undefined) {
            return res.status(400).json({ error: 'acceptingWebOrders is required' });
        }
        console.log(`🔄 Toggling web orders for restaurant ${branchId} to: ${acceptingWebOrders}`);
        const restaurant = await index_1.prisma.branch.update({
            where: { id: branchId },
            data: {
                acceptingWebOrders,
                updatedAt: new Date()
            }
        });
        const io = req.app.get('io');
        const eventData = {
            acceptingWebOrders: restaurant.acceptingWebOrders,
            branchId,
            restaurantSlug: restaurant.slug,
            timestamp: new Date().toISOString(),
        };
        io.to(`pos_${branchId}`).emit('web_orders_status_changed', eventData);
        io.to(`admin_${branchId}`).emit('web_orders_status_changed', eventData);
        io.to(`restaurant_${restaurant.slug}`).emit('web_orders_status_changed', eventData);
        console.log(`✅ Web orders status updated to: ${restaurant.acceptingWebOrders ? 'مفعل' : 'متوقف'}`);
        res.json({
            success: true,
            acceptingWebOrders: restaurant.acceptingWebOrders,
            message: restaurant.acceptingWebOrders
                ? 'تم تفعيل استقبال الطلبات من الموقع الإلكتروني'
                : 'تم إيقاف استقبال الطلبات من الموقع الإلكتروني'
        });
    }
    catch (error) {
        console.error('Toggle web orders error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=restaurants.js.map