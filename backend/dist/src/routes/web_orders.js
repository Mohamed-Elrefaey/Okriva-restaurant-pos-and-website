"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const socket_1 = require("../socket");
const serialNumberService_1 = require("../services/serialNumberService");
const orderRouter_1 = require("../services/orderRouter");
const auth_1 = require("../middleware/auth");
async function logOrderAction(orderId, action, cashierId, cashierName, details) {
    try {
        await index_1.prisma.orderActionLog.create({
            data: {
                orderId,
                action,
                cashierId: cashierId ?? null,
                cashierName: cashierName ?? null,
                details: details ? JSON.stringify(details) : null,
            },
        });
    }
    catch (_) { }
}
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
            // Validate area exists before using as FK (prevents P2003 on stale areaId)
            const area = await index_1.prisma.area.findUnique({ where: { id: areaId } });
            if (!area) {
                console.warn(`⚠️ Area ${areaId} not found for branch ${branchId} — saving address without area`);
            }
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
                        areaId: area ? areaId : undefined,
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
// Returns true if a size/extra ID is a synthetic client-side ID (not a real DB CUID).
// Patterns: "{productId}_size_{name}", "{productId}_extra_{name}", "{productId}_default"
function isSyntheticId(id) {
    if (!id)
        return false;
    return id.includes('_size_') || id.includes('_extra_') || id.includes('_default');
}
// Validates FK references in web order items against the live DB.
// Returns sets of IDs that actually exist so we can null out stale ones
// without crashing on FK violations during Order creation.
async function resolveItemFKs(items) {
    const rawProductIds = [...new Set(items.map((i) => i.productId).filter((id) => id && !isSyntheticId(id)))];
    const rawSizeIds = [...new Set(items.map((i) => i.sizeId).filter((id) => id && !isSyntheticId(id)))];
    const rawExtraIds = [...new Set(items.flatMap((i) => (i.extras ?? []).map((e) => e.extraId)).filter((id) => id && !isSyntheticId(id)))];
    const [products, sizes, extras] = await Promise.all([
        rawProductIds.length ? index_1.prisma.product.findMany({ where: { id: { in: rawProductIds } }, select: { id: true } }) : [],
        rawSizeIds.length ? index_1.prisma.productSize.findMany({ where: { id: { in: rawSizeIds } }, select: { id: true } }) : [],
        rawExtraIds.length ? index_1.prisma.globalExtra.findMany({ where: { id: { in: rawExtraIds } }, select: { id: true } }) : [],
    ]);
    return {
        productIds: new Set(products.map((p) => p.id)),
        sizeIds: new Set(sizes.map((s) => s.id)),
        extraIds: new Set(extras.map((e) => e.id)),
    };
}
// Ensures the order number is non-empty and not already taken in the Order table.
// Falls back to a timestamp-based number to guarantee uniqueness.
async function safeOrderNumber(candidate) {
    const num = candidate?.trim() || '';
    if (!num) {
        return `WEB-${Date.now()}`;
    }
    const existing = await index_1.prisma.order.findUnique({ where: { orderNumber: num } });
    if (existing) {
        const suffix = Math.random().toString(36).slice(2, 5).toUpperCase();
        return `${num}-${suffix}`;
    }
    return num;
}
// Checks whether an areaId actually exists in the Area table.
async function resolveAreaId(areaId) {
    if (!areaId)
        return null;
    const area = await index_1.prisma.area.findUnique({ where: { id: areaId }, select: { id: true } });
    return area ? area.id : null;
}
router.patch('/:id/accept', auth_1.optionalAuth, async (req, res) => {
    try {
        const { id } = req.params;
        const cashierId = req.userId ?? null;
        const cashierName = req.user?.name ?? null;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (webOrder.status !== 'PENDING') {
            return res.status(400).json({ error: 'الطلب تم معالجته مسبقاً' });
        }
        const date = new Date();
        const items = JSON.parse(webOrder.items);
        // Pre-validate all FK references so stale IDs from old orders don't crash
        // the transaction. Any ID not found in the current DB is silently nulled out;
        // productName/sizeName/extraName carry enough display/pricing info regardless.
        const [fk, orderNum, safeAreaId] = await Promise.all([
            resolveItemFKs(items),
            safeOrderNumber(webOrder.orderNumber),
            resolveAreaId(webOrder.areaId),
        ]);
        // Find or create customer (outside transaction — idempotent)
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
        // Atomically: mark WebOrder ACCEPTED and create the main Order together.
        // If Order creation fails the WebOrder rolls back to PENDING so it stays
        // visible in the Web Orders Panel.
        const orderStatus = 'ACCEPTED';
        const [updated, order] = await index_1.prisma.$transaction([
            index_1.prisma.webOrder.update({
                where: { id },
                data: { status: 'ACCEPTED' },
            }),
            index_1.prisma.order.create({
                data: {
                    orderNumber: orderNum,
                    serialNumber: webOrder.serialNumber ?? 0,
                    simpleOrderNumber: webOrder.simpleOrderNumber ?? '',
                    type: webOrder.orderType || 'DELIVERY',
                    status: orderStatus,
                    branchId: webOrder.branchId,
                    customerId: customer.id,
                    customerPhone: webOrder.customerPhone,
                    customerName: webOrder.customerName,
                    areaId: safeAreaId,
                    deliveryAddress: webOrder.deliveryAddress,
                    deliveryFee: webOrder.deliveryFee,
                    subtotal: webOrder.subtotal,
                    total: webOrder.total,
                    notes: webOrder.notes,
                    paymentMethod: webOrder.paymentMethod || 'cash',
                    isPaid: false,
                    source: 'WEB',
                    isAccepted: true,
                    acceptedAt: new Date(),
                    acceptedById: cashierId ?? undefined,
                    acceptedByName: cashierName ?? undefined,
                    cashierName: cashierName ?? undefined,
                    items: {
                        create: items.map((item) => {
                            const pid = item.productId && !isSyntheticId(item.productId) && fk.productIds.has(item.productId) ? item.productId : null;
                            const sid = item.sizeId && !isSyntheticId(item.sizeId) && fk.sizeIds.has(item.sizeId) ? item.sizeId : null;
                            return {
                                productId: pid,
                                productName: item.productName || '(منتج محذوف)',
                                sizeId: sid,
                                sizeName: item.sizeName || null,
                                sizePrice: item.sizePrice || item.unitPrice || 0,
                                quantity: item.quantity || 1,
                                unitPrice: item.unitPrice || 0,
                                totalPrice: item.totalPrice || (item.unitPrice || 0) * (item.quantity || 1),
                                notes: item.notes || null,
                                extras: item.extras && item.extras.length > 0 ? {
                                    create: item.extras.map((extra) => {
                                        const eid = extra.extraId && !isSyntheticId(extra.extraId) && fk.extraIds.has(extra.extraId) ? extra.extraId : null;
                                        return {
                                            extraId: eid,
                                            extraName: extra.extraName || '(إضافة محذوفة)',
                                            quantity: extra.quantity || 1,
                                            unitPrice: extra.unitPrice || 0,
                                            totalPrice: extra.totalPrice || (extra.unitPrice || 0) * (extra.quantity || 1),
                                        };
                                    }),
                                } : undefined,
                            };
                        }),
                    },
                    prints: {
                        create: [{ type: 'KITCHEN', copies: 1 }],
                    },
                },
                include: {
                    items: { include: { extras: true, size: true } },
                },
            }),
        ]);
        const parsedOrder = { ...updated, items: JSON.parse(updated.items) };
        // Emit to customer room
        (0, socket_1.emitToCustomer)(webOrder.id, 'web_order:accepted', {
            webOrder: parsedOrder,
            order,
            timestamp: new Date().toISOString(),
        });
        // Emit to POS — triggers Web Orders Panel to remove the card
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'web_order:accepted', {
            webOrder: parsedOrder,
            order,
            timestamp: new Date().toISOString(),
        });
        // Emit order:accepted — triggers Unpaid Orders screen to refresh
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'order:accepted', {
            orderId: order.id,
            orderNumber: order.orderNumber,
            status: orderStatus,
            source: 'WEB',
            timestamp: new Date().toISOString(),
        });
        await logOrderAction(order.id, 'accepted', cashierId, cashierName, { source: 'WEB', orderType: webOrder.orderType });
        console.log(`✅ Web order #${webOrder.orderNumber} accepted by ${cashierName ?? 'unknown'} → Order #${order.orderNumber} (${orderStatus})`);
        res.json({ webOrder: parsedOrder, order });
    }
    catch (error) {
        console.error('Accept web order error:', error);
        res.status(500).json({ error: 'خطأ في قبول الطلب', details: error instanceof Error ? error.message : String(error) });
    }
});
router.patch('/:id/reject', auth_1.optionalAuth, async (req, res) => {
    try {
        const { id } = req.params;
        const { reason } = req.body;
        const cashierId = req.userId ?? null;
        const cashierName = req.user?.name ?? null;
        const rejectionReason = reason?.trim() || 'بدون سبب';
        const rejectedAt = new Date();
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (webOrder.status !== 'PENDING') {
            return res.status(400).json({ error: 'الطلب تم معالجته مسبقاً' });
        }
        const items = JSON.parse(webOrder.items);
        // Pre-validate FK references for the same reasons as in the accept path —
        // old orders may have stale productId/sizeId/extraId/areaId values.
        const [fk, orderNum, safeAreaId] = await Promise.all([
            resolveItemFKs(items),
            safeOrderNumber(webOrder.orderNumber),
            resolveAreaId(webOrder.areaId),
        ]);
        // Atomically: mark WebOrder REJECTED and create a permanent Order audit record.
        const [updated, order] = await index_1.prisma.$transaction([
            index_1.prisma.webOrder.update({
                where: { id },
                data: { status: 'REJECTED', rejectionReason },
            }),
            index_1.prisma.order.create({
                data: {
                    orderNumber: orderNum,
                    serialNumber: webOrder.serialNumber ?? 0,
                    simpleOrderNumber: webOrder.simpleOrderNumber ?? '',
                    type: webOrder.orderType || 'DELIVERY',
                    status: 'REJECTED',
                    branchId: webOrder.branchId,
                    customerPhone: webOrder.customerPhone,
                    customerName: webOrder.customerName,
                    areaId: safeAreaId,
                    deliveryAddress: webOrder.deliveryAddress,
                    deliveryFee: webOrder.deliveryFee,
                    subtotal: webOrder.subtotal,
                    total: webOrder.total,
                    notes: webOrder.notes,
                    paymentMethod: webOrder.paymentMethod || 'cash',
                    isPaid: false,
                    source: 'WEB',
                    rejectionReason,
                    rejectedAt,
                    rejectedById: cashierId ?? undefined,
                    rejectedByName: cashierName ?? undefined,
                    cashierName: cashierName ?? undefined,
                    items: {
                        create: items.map((item) => {
                            const pid = item.productId && !isSyntheticId(item.productId) && fk.productIds.has(item.productId) ? item.productId : null;
                            const sid = item.sizeId && !isSyntheticId(item.sizeId) && fk.sizeIds.has(item.sizeId) ? item.sizeId : null;
                            return {
                                productId: pid,
                                productName: item.productName || '(منتج محذوف)',
                                sizeId: sid,
                                sizeName: item.sizeName || null,
                                sizePrice: item.sizePrice || item.unitPrice || 0,
                                quantity: item.quantity || 1,
                                unitPrice: item.unitPrice || 0,
                                totalPrice: item.totalPrice || (item.unitPrice || 0) * (item.quantity || 1),
                                extras: item.extras && item.extras.length > 0 ? {
                                    create: item.extras.map((extra) => {
                                        const eid = extra.extraId && !isSyntheticId(extra.extraId) && fk.extraIds.has(extra.extraId) ? extra.extraId : null;
                                        return {
                                            extraId: eid,
                                            extraName: extra.extraName || '(إضافة محذوفة)',
                                            quantity: extra.quantity || 1,
                                            unitPrice: extra.unitPrice || 0,
                                            totalPrice: extra.totalPrice || (extra.unitPrice || 0) * (extra.quantity || 1),
                                        };
                                    }),
                                } : undefined,
                            };
                        }),
                    },
                },
                include: {
                    items: { include: { extras: true } },
                },
            }),
        ]);
        const parsedWebOrder = { ...updated, items: JSON.parse(updated.items) };
        // Emit to customer room — lets customer web show rejection message
        (0, socket_1.emitToCustomer)(webOrder.id, 'web_order:rejected', {
            webOrder: parsedWebOrder,
            reason: rejectionReason,
            timestamp: rejectedAt.toISOString(),
        });
        // Emit to POS
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'web_order:rejected', {
            webOrder: parsedWebOrder,
            timestamp: rejectedAt.toISOString(),
        });
        (0, socket_1.emitToPOSRestaurant)(webOrder.branchId, 'order:rejected', {
            orderId: order.id,
            orderNumber: order.orderNumber,
            status: 'REJECTED',
            reason: rejectionReason,
            cashierName,
            timestamp: rejectedAt.toISOString(),
        });
        await logOrderAction(order.id, 'rejected', cashierId, cashierName, { reason: rejectionReason, source: 'WEB' });
        console.log(`❌ Web order #${webOrder.orderNumber} rejected by ${cashierName ?? 'unknown'}: ${rejectionReason}`);
        res.json({ webOrder: parsedWebOrder, order });
    }
    catch (error) {
        console.error('Reject web order error:', error);
        res.status(500).json({ error: 'خطأ في رفض الطلب', details: error instanceof Error ? error.message : String(error) });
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
router.delete('/:id', async (req, res) => {
    try {
        const { id } = req.params;
        const webOrder = await index_1.prisma.webOrder.findUnique({ where: { id } });
        if (!webOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        await index_1.prisma.webOrder.delete({ where: { id } });
        res.json({ success: true, message: 'تم حذف الطلب من الويب' });
    }
    catch (error) {
        console.error('Delete web order error:', error);
        res.status(500).json({ error: 'خطأ في حذف طلب الويب' });
    }
});
exports.default = router;
//# sourceMappingURL=web_orders.js.map