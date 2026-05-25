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
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: {
                id: true,
                name: true,
                nameAr: true,
                slug: true,
                isActive: true,
                acceptingWebOrders: true,
                logoUrl: true,
                restaurant: {
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        nameEn: true,
                        phoneNumbers: true,
                    },
                },
            },
        });
        if (!branch) {
            return res.status(404).json({ error: 'Restaurant not found' });
        }
        res.json({
            ...branch,
            nameEn: branch.restaurant?.nameEn ?? null,
            phoneNumbers: branch.restaurant?.phoneNumbers ?? null,
            restaurantId: branch.restaurant?.id,
        });
    }
    catch (error) {
        console.error('Get settings error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * PUT /api/restaurants/settings — update Restaurant-level name/phone fields
 * Body: { nameAr?, nameEn?, phoneNumbers? }
 */
router.put('/settings', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: { restaurantId: true },
        });
        if (!branch)
            return res.status(404).json({ error: 'Branch not found' });
        const { nameAr, nameEn, phoneNumbers } = req.body;
        const data = {};
        if (nameAr !== undefined)
            data.nameAr = nameAr;
        if (nameEn !== undefined)
            data.nameEn = nameEn;
        if (phoneNumbers !== undefined)
            data.phoneNumbers = phoneNumbers;
        await index_1.prisma.restaurant.update({
            where: { id: branch.restaurantId },
            data,
        });
        console.log(`✅ Restaurant settings updated for restaurantId: ${branch.restaurantId}`);
        res.json({ success: true });
    }
    catch (error) {
        console.error('Update restaurant settings error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/restaurants/time — get time/date settings for the branch's restaurant
 */
router.get('/time', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: { restaurant: { select: { timeMode: true, timeOffsetMinutes: true, manualBaseTime: true, manualBaseSetAt: true, timezone: true, timeFormat: true, dateFormat: true } } },
        });
        if (!branch)
            return res.status(404).json({ error: 'Branch not found' });
        res.json(branch.restaurant ?? {});
    }
    catch (error) {
        console.error('Get time settings error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * PUT /api/restaurants/time — update time/date settings
 * Body: { timeMode, timeOffsetMinutes, manualBaseTime, manualBaseSetAt, timezone, timeFormat, dateFormat }
 */
router.put('/time', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: { restaurantId: true },
        });
        if (!branch)
            return res.status(404).json({ error: 'Branch not found' });
        const { timeMode, timeOffsetMinutes, manualBaseTime, manualBaseSetAt, timezone, timeFormat, dateFormat } = req.body;
        const data = {};
        if (timeMode !== undefined)
            data.timeMode = timeMode;
        if (timeOffsetMinutes !== undefined)
            data.timeOffsetMinutes = timeOffsetMinutes;
        if (manualBaseTime !== undefined)
            data.manualBaseTime = manualBaseTime;
        if (manualBaseSetAt !== undefined)
            data.manualBaseSetAt = manualBaseSetAt;
        if (timezone !== undefined)
            data.timezone = timezone;
        if (timeFormat !== undefined)
            data.timeFormat = timeFormat;
        if (dateFormat !== undefined)
            data.dateFormat = dateFormat;
        await index_1.prisma.restaurant.update({ where: { id: branch.restaurantId }, data });
        console.log(`✅ Time settings updated for restaurant: ${branch.restaurantId}`);
        res.json({ success: true });
    }
    catch (error) {
        console.error('Update time settings error:', error);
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
/**
 * POST /api/restaurants/logo — upload or replace the branch logo
 * Body (base64): { logoData: "data:image/png;base64,..." }
 * Body (URL):    { logoUrl: "https://example.com/logo.png" }
 */
router.post('/logo', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        const { logoData, logoUrl } = req.body;
        let valueToStore;
        if (logoData) {
            // ── Base64 data URI ──────────────────────────────────────────────────────
            if (!logoData.startsWith('data:image/')) {
                return res.status(400).json({ error: 'صيغة الصورة غير صحيحة — يجب أن تكون data URI' });
            }
            const mimeMatch = logoData.match(/^data:(image\/(?:png|jpeg|jpg|webp));base64,/);
            if (!mimeMatch) {
                return res.status(400).json({ error: 'الصيغة المدعومة: PNG، JPG، JPEG، WEBP' });
            }
            // Enforce 2 MB limit (base64 ≈ 4/3 of binary size)
            const base64Part = logoData.split(',')[1] ?? '';
            const approxBytes = Math.ceil(base64Part.length * 0.75);
            if (approxBytes > 2 * 1024 * 1024) {
                return res.status(413).json({ error: 'حجم الصورة يتجاوز 2 ميغابايت' });
            }
            valueToStore = logoData;
        }
        else if (logoUrl) {
            // ── External URL ─────────────────────────────────────────────────────────
            if (!logoUrl.startsWith('http://') && !logoUrl.startsWith('https://')) {
                return res.status(400).json({ error: 'رابط الصورة غير صحيح — يجب أن يبدأ بـ http أو https' });
            }
            try {
                new URL(logoUrl); // structural validation
            }
            catch {
                return res.status(400).json({ error: 'رابط الصورة غير صالح' });
            }
            valueToStore = logoUrl;
        }
        else {
            return res.status(400).json({ error: 'يجب توفير logoData أو logoUrl' });
        }
        await index_1.prisma.branch.update({
            where: { id: branchId },
            data: { logoUrl: valueToStore },
        });
        console.log(`✅ Logo updated for branch: ${branchId} (${logoUrl ? 'url' : 'base64'})`);
        res.json({ success: true, message: 'تم رفع الشعار بنجاح' });
    }
    catch (error) {
        console.error('Logo upload error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * DELETE /api/restaurants/logo — remove the branch logo
 */
router.delete('/logo', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        await index_1.prisma.branch.update({
            where: { id: branchId },
            data: { logoUrl: null },
        });
        console.log(`🗑️ Logo removed for branch: ${branchId}`);
        res.json({ success: true, message: 'تم حذف الشعار' });
    }
    catch (error) {
        console.error('Logo delete error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/restaurants/logo — retrieve the branch logo
 */
router.get('/logo', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'Branch ID not found' });
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: { logoUrl: true },
        });
        res.json({ logoUrl: branch?.logoUrl ?? null });
    }
    catch (error) {
        console.error('Logo get error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=restaurants.js.map