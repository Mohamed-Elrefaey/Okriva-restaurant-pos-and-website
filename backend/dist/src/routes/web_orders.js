"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const socket_1 = require("../socket");
const serialNumberService_1 = require("../services/serialNumberService");
const orderRouter_1 = require("../services/orderRouter");
const router = (0, express_1.Router)();
router.post('/', async (req, res) => {
    try {
        const { restaurantSlug, restaurantId: rid, branchId: bodyBranchId, customerName, customerPhone, orderType, areaId, deliveryAddress, deliveryFee, subtotal, total, notes, items, paymentMethod, } = req.body;
        console.log('📦 Web order request received:', {
            restaurantSlug,
            customerName,
            customerPhone,
            orderType,
            areaId,
            itemsCount: items?.length,
            subtotal,
            total,
        });
        // Validation
        if (!customerPhone) {
            return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
        }
        if (!customerName || customerName.trim() === '' || customerName === 'بدون اسم') {
            return res.status(400).json({ error: 'اسم العميل مطلوب' });
        }
        if (!items || !Array.isArray(items) || items.length === 0) {
            return res.status(400).json({ error: 'يجب أن يحتوي الطلب على منتج واحد على الأقل' });
        }
        for (let i = 0; i < items.length; i++) {
            if (!items[i].productId) {
                return res.status(400).json({ error: `المنتج رقم ${i + 1} لا يحتوي على معرف منتج` });
            }
        }
        const slug = restaurantSlug || req.restaurantSlug;
        let branchId = bodyBranchId || rid || req.branchId;
        // For delivery orders with an areaId, derive branchId from the area (server-side routing)
        if (orderType === 'DELIVERY' && areaId) {
            try {
                const routeResult = await (0, orderRouter_1.getBranchForArea)(areaId);
                branchId = routeResult.branchId;
                console.log(`🗺️  Area ${areaId} → Branch ${routeResult.branchName} (${branchId})`);
            }
            catch (routeErr) {
                return res.status(400).json({ error: routeErr.message || 'خطأ في تحديد فرع التوصيل' });
            }
        }
        else if (orderType === 'DELIVERY' && !areaId) {
            return res.status(400).json({ error: 'منطقة التوصيل مطلوبة' });
        }
        else {
            // PICKUP: resolve branch from slug as before
            if (!branchId && slug) {
                const restaurant = await index_1.prisma.branch.findUnique({ where: { slug, isActive: true } });
                if (restaurant)
                    branchId = restaurant.id;
            }
            if (!branchId) {
                return res.status(400).json({ error: 'الفرع غير موجود أو غير نشط' });
            }
        }
        if (!branchId) {
            return res.status(404).json({ error: 'المطعم غير موجود أو غير نشط' });
        }
        // Verify branch exists and accepts orders (for PICKUP; DELIVERY already validated via getBranchForArea)
        const restaurant = await index_1.prisma.branch.findUnique({ where: { id: branchId } });
        if (!restaurant) {
            return res.status(404).json({ error: 'المطعم غير موجود' });
        }
        if (!restaurant.acceptingWebOrders) {
            return res.status(403).json({ error: 'المطعم لا يستقبل طلبات حالياً' });
        }
        // Validate all ordered products are active and available in this branch
        if (items && items.length > 0) {
            const validation = await (0, orderRouter_1.validateProductsForBranch)(branchId, items);
            if (!validation.valid) {
                const names = validation.unavailableProducts.join('، ');
                return res.status(400).json({
                    error: `المنتجات التالية غير متاحة حالياً: ${names}`,
                    unavailableProducts: validation.unavailableProducts,
                });
            }
        }
        const orderTypeFinal = orderType || 'PICKUP';
        // Find or create customer in Customer table
        const now = new Date();
        let customer = await index_1.prisma.customer.findFirst({
            where: { phone: customerPhone, branchId },
        });
        if (!customer) {
            customer = await index_1.prisma.customer.create({
                data: {
                    phone: customerPhone,
                    name: customerName,
                    branchId,
                    totalOrders: 0,
                    totalSpent: 0,
                    firstOrderAt: now,
                    lastOrderAt: now,
                },
            });
            console.log(`👤 Customer auto-created via web order: ${customerPhone}`);
        }
        else {
            customer = await index_1.prisma.customer.update({
                where: { id: customer.id },
                data: {
                    name: customerName || customer.name,
                    lastOrderAt: now,
                },
            });
        }
        // Save delivery address
        if (orderTypeFinal === 'DELIVERY' && deliveryAddress && areaId) {
            const existingAddress = await index_1.prisma.customerAddress.findFirst({
                where: {
                    customerId: customer.id,
                    areaId,
                    address: { contains: deliveryAddress.slice(0, 20) },
                },
            });
            if (!existingAddress) {
                await index_1.prisma.customerAddress.create({
                    data: {
                        customerId: customer.id,
                        address: deliveryAddress,
                        areaId,
                        label: 'عنوان التوصيل',
                        isDefault: false,
                        lastUsedAt: now,
                    },
                });
                console.log(`📍 Address saved for customer: ${customerPhone}`);
            }
        }
        // Generate serial number for consistent order numbering with POS
        const serial = await (0, serialNumberService_1.getNextSerialNumber)(branchId);
        const webOrder = await index_1.prisma.webOrder.create({
            data: {
                branchId,
                orderNumber: serial.formattedSerial,
                serialNumber: serial.serialNumber,
                simpleOrderNumber: serial.simpleOrderNumber,
                status: 'PENDING',
                items: JSON.stringify(items),
                customerName: customerName,
                customerPhone,
                orderType: orderTypeFinal,
                areaId: orderTypeFinal === 'DELIVERY' ? (areaId || null) : null,
                deliveryAddress: orderTypeFinal === 'DELIVERY' ? (deliveryAddress || null) : null,
                deliveryFee: orderTypeFinal === 'DELIVERY' ? (deliveryFee || 0) : 0,
                subtotal: subtotal || 0,
                total: total || 0,
                notes: notes || null,
                paymentMethod: paymentMethod || 'cash',
                isPaid: false,
            },
        });
        console.log(`✅ Web order #${webOrder.orderNumber} created for ${customerName} (${customerPhone})`);
        const parsedOrder = { ...webOrder, items: JSON.parse(webOrder.items) };
        // Emit to POS room
        const roomName = `pos_${branchId}`;
        console.log(`📡 Emitting 'web_order:new' to room: ${roomName} for web order #${webOrder.orderNumber}`);
        (0, socket_1.emitToPOSRestaurant)(branchId, 'web_order:new', {
            webOrder: parsedOrder,
            timestamp: new Date().toISOString(),
        });
        console.log(`✅ Emitted web_order:new to room ${roomName} | Order #${webOrder.orderNumber} | Customer: ${customerName}`);
        // Also emit a global fallback event
        index_1.socketIO?.emit('order:push', {
            type: 'NEW_ORDER',
            order: parsedOrder,
            source: 'WEB',
            timestamp: new Date().toISOString(),
        });
        console.log(`✅ Emitted order:push (global fallback) for web order #${webOrder.orderNumber}`);
        // Emit to customer room
        index_1.socketIO?.to(`customer_${webOrder.id}`).emit('web_order:status', {
            webOrder: parsedOrder,
            timestamp: new Date().toISOString(),
        });
        res.status(201).json({
            ...parsedOrder,
            serialNumber: serial.serialNumber,
            simpleOrderNumber: serial.simpleOrderNumber,
            displayOrderNumber: serial.formattedSerial,
        });
    }
    catch (error) {
        console.error('❌ Create web order error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء الطلب', details: error instanceof Error ? error.message : String(error) });
    }
});
router.get('/pending/:restaurantId', async (req, res) => {
    try {
        const branchId = req.params.restaurantId || req.params.branchId;
        const webOrders = await index_1.prisma.webOrder.findMany({
            where: {
                branchId,
                status: { in: ['PENDING', 'ACCEPTED'] },
            },
            orderBy: { createdAt: 'desc' },
        });
        res.json(webOrders.map((o) => ({
            ...o,
            items: JSON.parse(o.items),
        })));
    }
    catch (error) {
        console.error('Get pending web orders error:', error);
        res.status(500).json({ error: 'خطأ في جلب الطلبات' });
    }
});
router.get('/restaurant/:restaurantId', async (req, res) => {
    try {
        const branchId = req.params.restaurantId || req.params.branchId;
        const { status, limit } = req.query;
        const where = { branchId };
        if (status) {
            where.status = status;
        }
        const webOrders = await index_1.prisma.webOrder.findMany({
            where,
            orderBy: { createdAt: 'desc' },
            take: limit ? parseInt(limit) : 50,
        });
        res.json(webOrders.map((o) => ({
            ...o,
            items: JSON.parse(o.items),
        })));
    }
    catch (error) {
        console.error('Get restaurant web orders error:', error);
        res.status(500).json({ error: 'خطأ في جلب الطلبات' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        res.json({
            ...webOrder,
            items: JSON.parse(webOrder.items),
            serialNumber: webOrder.serialNumber,
            simpleOrderNumber: webOrder.simpleOrderNumber,
            displayOrderNumber: webOrder.orderNumber,
        });
    }
    catch (error) {
        console.error('Get web order error:', error);
        res.status(500).json({ error: 'خطأ في جلب الطلب' });
    }
});
router.patch('/:id/accept', async (req, res) => {
    try {
        const { id } = req.params;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (webOrder.status !== 'PENDING') {
            return res.status(400).json({ error: 'الطلب تم معالجته مسبقاً' });
        }
        // Update WebOrder status
        const updated = await index_1.prisma.webOrder.update({
            where: { id },
            data: { status: 'ACCEPTED' },
        });
        // Create entry in main Order table with serial number from WebOrder
        const date = new Date();
        const items = JSON.parse(webOrder.items);
        // Find or create customer
        let customer = await index_1.prisma.customer.findFirst({
            where: { phone: webOrder.customerPhone, branchId: webOrder.branchId },
        });
        if (!customer) {
            customer = await index_1.prisma.customer.create({
                data: {
                    phone: webOrder.customerPhone,
                    name: webOrder.customerName,
                    branchId: webOrder.branchId,
                    totalOrders: 0,
                    totalSpent: 0,
                    firstOrderAt: date,
                    lastOrderAt: date,
                },
            });
        }
        else {
            await index_1.prisma.customer.update({
                where: { id: customer.id },
                data: {
                    totalOrders: { increment: 1 },
                    totalSpent: { increment: webOrder.total },
                    lastOrderAt: date,
                },
            });
        }
        // Create full Order (reuse serial from WebOrder for consistency)
        const orderStatus = webOrder.orderType === 'DELIVERY' ? 'DELIVERY_PENDING' : 'PICKUP_PENDING_UNPAID';
        const order = await index_1.prisma.order.create({
            data: {
                orderNumber: webOrder.orderNumber,
                serialNumber: webOrder.serialNumber ?? 0,
                simpleOrderNumber: webOrder.simpleOrderNumber ?? '',
                type: webOrder.orderType,
                status: orderStatus,
                branchId: webOrder.branchId,
                customerId: customer.id,
                customerPhone: webOrder.customerPhone,
                customerName: webOrder.customerName,
                areaId: webOrder.areaId,
                deliveryAddress: webOrder.deliveryAddress,
                deliveryFee: webOrder.deliveryFee,
                subtotal: webOrder.subtotal,
                total: webOrder.total,
                notes: webOrder.notes,
                paymentMethod: webOrder.paymentMethod || 'cash',
                isPaid: webOrder.isPaid,
                source: 'WEB',
                items: {
                    create: items.map((item) => ({
                        productId: item.productId,
                        productName: item.productName,
                        sizeId: item.sizeId,
                        sizeName: item.sizeName,
                        sizePrice: item.sizePrice || item.unitPrice || 0,
                        quantity: item.quantity || 1,
                        unitPrice: item.unitPrice || 0,
                        totalPrice: (item.unitPrice || 0) * (item.quantity || 1),
                        extras: item.extras ? {
                            create: item.extras.map((extra) => ({
                                extraId: extra.extraId,
                                extraName: extra.extraName,
                                quantity: extra.quantity || 1,
                                unitPrice: extra.unitPrice || 0,
                                totalPrice: (extra.unitPrice || 0) * (extra.quantity || 1),
                            })),
                        } : undefined,
                    })),
                },
                prints: {
                    create: [
                        { type: 'KITCHEN', copies: 1 },
                    ],
                },
            },
            include: {
                items: { include: { extras: true, size: true } },
            },
        });
        const parsedOrder = { ...updated, items: JSON.parse(updated.items) };
        // Emit to customer room
        (0, socket_1.emitToCustomer)(webOrder.id, 'web_order:accepted', {
            webOrder: parsedOrder,
            order,
            timestamp: new Date().toISOString(),
        });
        // Emit to POS
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'web_order:accepted', {
            webOrder: parsedOrder,
            order,
            timestamp: new Date().toISOString(),
        });
        // Also emit standard order:accepted so POS UI shows the snackbar
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'order:accepted', {
            orderId: parsedOrder.id,
            orderNumber: parsedOrder.orderNumber,
            status: 'ACCEPTED',
            source: 'WEB',
            timestamp: new Date().toISOString(),
        });
        console.log(`✅ Web order #${webOrder.orderNumber} accepted`);
        res.json({ webOrder: parsedOrder, order });
    }
    catch (error) {
        console.error('Accept web order error:', error);
        res.status(500).json({ error: 'خطأ في قبول الطلب' });
    }
});
router.patch('/:id/reject', async (req, res) => {
    try {
        const { id } = req.params;
        const { reason } = req.body;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (webOrder.status !== 'PENDING') {
            return res.status(400).json({ error: 'الطلب تم معالجته مسبقاً' });
        }
        const updated = await index_1.prisma.webOrder.update({
            where: { id },
            data: { status: 'REJECTED', rejectionReason: reason || 'بدون سبب' },
        });
        const parsedOrder = { ...updated, items: JSON.parse(updated.items) };
        // Emit to customer room
        (0, socket_1.emitToCustomer)(webOrder.id, 'web_order:rejected', {
            webOrder: parsedOrder,
            timestamp: new Date().toISOString(),
        });
        // Emit to POS
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'web_order:rejected', {
            webOrder: parsedOrder,
            timestamp: new Date().toISOString(),
        });
        // Also emit standard order:rejected so POS UI shows the snackbar
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'order:rejected', {
            orderId: parsedOrder.id,
            orderNumber: parsedOrder.orderNumber,
            status: 'REJECTED',
            reason: reason || null,
            timestamp: new Date().toISOString(),
        });
        console.log(`❌ Web order #${webOrder.orderNumber} rejected: ${reason || 'بدون سبب'}`);
        res.json(parsedOrder);
    }
    catch (error) {
        console.error('Reject web order error:', error);
        res.status(500).json({ error: 'خطأ في رفض الطلب' });
    }
});
router.patch('/:id/complete', async (req, res) => {
    try {
        const { id } = req.params;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        const updated = await index_1.prisma.webOrder.update({
            where: { id },
            data: { status: 'COMPLETED' },
        });
        const parsedOrder = { ...updated, items: JSON.parse(updated.items) };
        (0, socket_1.emitToCustomer)(webOrder.id, 'web_order:completed', {
            webOrder: parsedOrder,
            timestamp: new Date().toISOString(),
        });
        console.log(`🏁 Web order #${webOrder.orderNumber} completed`);
        res.json(parsedOrder);
    }
    catch (error) {
        console.error('Complete web order error:', error);
        res.status(500).json({ error: 'خطأ في إكمال الطلب' });
    }
});
exports.default = router;
//# sourceMappingURL=web_orders.js.map