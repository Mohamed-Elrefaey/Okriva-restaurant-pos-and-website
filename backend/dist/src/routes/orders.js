"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const auth_1 = require("../middleware/auth");
const index_1 = require("../index");
const socket_1 = require("../socket");
const serialNumberService_1 = require("../services/serialNumberService");
const router = (0, express_1.Router)();
const HALL_ORDER_CUSTOMER_NAME = 'اوردر صاله';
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
function generateOrderNumber() {
    const date = new Date();
    const dateStr = date.toISOString().slice(0, 10).replace(/-/g, '');
    const random = Math.floor(Math.random() * 1000).toString().padStart(3, '0');
    return `ORD-${dateStr}-${random}`;
}
router.get('/', async (req, res) => {
    try {
        const { status, type, date, paymentStatus, userId, source, limit = 500 } = req.query;
        const branchId = req.branchId || req.user?.branchId;
        console.log('📋 GET /api/orders');
        console.log('   Branch ID:', branchId);
        console.log('   User ID:', req.userId || req.user?.id);
        console.log('   Role:', req.userRole || req.user?.role);
        const where = {};
        if (branchId) {
            where.branchId = branchId;
            console.log('   ✅ Filtering by branchId:', branchId);
        }
        else {
            console.log('   ❌ No branchId — blocking request');
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        }
        if (status)
            where.status = status;
        if (type)
            where.type = type;
        if (source)
            where.source = source;
        if (userId)
            where.createdById = userId;
        if (paymentStatus === 'PAID')
            where.isPaid = true;
        if (paymentStatus === 'UNPAID')
            where.isPaid = false;
        if (date) {
            const startDate = new Date(date);
            const endDate = new Date(startDate);
            endDate.setDate(endDate.getDate() + 1);
            where.createdAt = { gte: startDate, lt: endDate };
        }
        const orders = await index_1.prisma.order.findMany({
            where,
            include: {
                customer: { select: { id: true, phone: true, name: true } },
                items: { include: { extras: true, size: true } },
                area: true,
                createdBy: { select: { id: true, name: true } },
                driver: { select: { id: true, name: true, phone: true } },
                driverDelivery: {
                    select: { id: true, status: true, amount: true, driverId: true },
                },
            },
            orderBy: { createdAt: 'desc' },
            take: Number(limit),
        });
        console.log(`   Found ${orders.length} orders`);
        res.json(orders);
    }
    catch (error) {
        console.error('❌ Get orders error:', error);
        res.status(500).json({ error: 'خطأ في جلب الطلبات' });
    }
});
router.get('/pending-pickup', async (req, res) => {
    try {
        const { search } = req.query;
        const branchId = req.branchId || req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const where = {
            type: 'PICKUP_UNPAID',
            isPaid: false,
            status: { not: 'CANCELLED' },
            branchId,
        };
        const orders = await index_1.prisma.order.findMany({
            where,
            include: {
                customer: { select: { id: true, phone: true, name: true } },
                items: { include: { extras: true, size: true } },
            },
            orderBy: { createdAt: 'desc' },
        });
        // Filter by search if provided
        let filtered = orders;
        if (search) {
            const searchLower = search.toLowerCase();
            filtered = orders.filter(o => o.customerPhone.includes(search) ||
                o.orderNumber.toLowerCase().includes(searchLower) ||
                (o.customerName && o.customerName.toLowerCase().includes(searchLower)));
        }
        res.json(filtered);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الطلبات المعلقة' });
    }
});
// Get web orders pending print (both PENDING and ACCEPTED, not yet printed)
router.get('/web/pending', async (req, res) => {
    try {
        const branchId = req.branchId || req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const orders = await index_1.prisma.order.findMany({
            where: {
                branchId,
                source: 'WEB',
                isPrinted: false,
                status: { in: ['PENDING', 'ACCEPTED'] },
            },
            include: {
                customer: { select: { id: true, phone: true, name: true } },
                items: { include: { extras: true, size: true } },
                area: true,
            },
            orderBy: { createdAt: 'desc' },
        });
        res.json(orders);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب طلبات الويب' });
    }
});
// GET /api/orders/unpaid - Get all unpaid orders grouped by type
router.get('/unpaid', async (req, res) => {
    try {
        const { type } = req.query;
        const branchId = req.branchId || req.user?.branchId;
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const whereBase = {
            branchId,
            isPaid: false,
            status: { notIn: ['CANCELLED', 'REJECTED', 'COMPLETED'] },
        };
        if (type)
            whereBase.type = type;
        const orders = await index_1.prisma.order.findMany({
            where: whereBase,
            include: {
                customer: { select: { id: true, phone: true, name: true } },
                items: { include: { extras: true, size: true } },
                area: true,
                driverDelivery: {
                    include: { driver: { select: { id: true, name: true, phone: true } } },
                },
            },
            orderBy: { createdAt: 'asc' },
        });
        const dineIn = orders.filter(o => o.type === 'DINE_IN' || o.type === 'DINE_IN_PENDING');
        const delivery = orders.filter(o => o.type === 'DELIVERY');
        const pickup = orders.filter(o => o.type === 'PICKUP_UNPAID' || o.type === 'WEB_PICKUP' ||
            (o.source === 'WEB' && o.type !== 'DELIVERY'));
        res.json({ dineIn, delivery, pickup });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الطلبات غير المدفوعة' });
    }
});
router.get('/:id/action-logs', async (req, res) => {
    try {
        const logs = await index_1.prisma.orderActionLog.findMany({
            where: { orderId: req.params.id },
            orderBy: { timestamp: 'asc' },
        });
        res.json(logs);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب سجل الإجراءات' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const order = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: {
                customer: { include: { addresses: { include: { area: true } } } },
                items: { include: { extras: true, size: true, product: true } },
                area: true,
                createdBy: { select: { id: true, name: true } },
                prints: true,
                driver: { select: { id: true, name: true, phone: true } },
                driverDelivery: { include: { driver: { select: { id: true, name: true, phone: true } } } },
            },
        });
        if (!order) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الطلب' });
    }
});
router.post('/', async (req, res) => {
    try {
        const { type = 'POS', customerPhone, customerName, areaId, deliveryAddress, deliveryFee, tax, paymentMethod, isPaid, subtotal, total, discount, notes, source = 'POS', sourceWebOrderId, createdById, sessionId, items, offlineId, tableNumber, } = req.body;
        // Hall orders always get a fixed customer name — ignore whatever the client sent.
        const effectiveCustomerName = type === 'DINE_IN' ? HALL_ORDER_CUSTOMER_NAME : customerName;
        // Find or create customer by phone - KEY business logic
        let customer = null;
        if (customerPhone) {
            customer = await index_1.prisma.customer.findFirst({
                where: { branchId: req.branchId, phone: customerPhone },
            });
            if (!customer) {
                customer = await index_1.prisma.customer.create({
                    data: {
                        phone: customerPhone,
                        name: customerName || null,
                        branchId: req.branchId,
                    },
                });
                console.log(`👤 Customer auto-created via order: ${customerPhone}`);
            }
        }
        if (!customer) {
            // Use generic walk-in customer for orders without phone
            customer = await index_1.prisma.customer.findFirst({
                where: { branchId: req.branchId, phone: '0000000000' },
            });
            if (!customer) {
                customer = await index_1.prisma.customer.create({
                    data: {
                        phone: '0000000000',
                        name: 'عميل نقدي',
                        branchId: req.branchId,
                    },
                });
            }
        }
        // Auto-save address for delivery orders
        if (type === 'DELIVERY' && deliveryAddress && areaId) {
            // Validate area exists before using as FK (prevents P2003 on stale areaId)
            const area = await index_1.prisma.area.findUnique({ where: { id: areaId } });
            if (!area) {
                console.warn(`⚠️ Area ${areaId} not found for branch ${req.branchId} — saving address without area`);
            }
            const existingAddress = await index_1.prisma.customerAddress.findFirst({
                where: {
                    customerId: customer.id,
                    address: { contains: deliveryAddress.slice(0, 20) },
                },
            });
            if (!existingAddress) {
                await index_1.prisma.customerAddress.create({
                    data: {
                        customerId: customer.id,
                        label: 'عنوان التوصيل',
                        address: deliveryAddress,
                        areaId: area ? areaId : undefined,
                        isDefault: true,
                    },
                });
                console.log(`📍 Address auto-saved for customer: ${customerPhone}`);
            }
        }
        // Get cashier name from the creating user
        let cashierName = null;
        if (createdById) {
            const user = await index_1.prisma.user.findUnique({
                where: { id: createdById },
                select: { name: true },
            });
            cashierName = user?.name || null;
        }
        // Determine order source and payment behavior based on type + origin
        const orderSource = sourceWebOrderId ? 'WEB' : (source || 'POS');
        let orderStatus;
        let orderIsPaid;
        let orderPaidAt;
        if (type === 'PICKUP' && !sourceWebOrderId && isPaid === true) {
            // POS Takeaway: paid immediately, completed status
            orderStatus = 'COMPLETED';
            orderIsPaid = true;
            orderPaidAt = new Date();
            console.log('📍 POS Takeaway: Paid immediately, completed');
        }
        else if (type === 'PICKUP' && sourceWebOrderId) {
            // Web Pickup: not paid yet, pending payment
            orderStatus = 'PENDING_UNPAID';
            orderIsPaid = false;
            orderPaidAt = null;
            console.log('🌐 Web Pickup: Not paid yet, waiting for customer arrival');
        }
        else if (type === 'PICKUP_UNPAID') {
            // POS Pickup — customer not present, will pay when they arrive
            orderStatus = 'PICKUP_PENDING_UNPAID';
            orderIsPaid = false;
            orderPaidAt = null;
            console.log('📍 POS Pickup (customer not present): waiting for customer arrival');
        }
        else if (type === 'DINE_IN') {
            orderStatus = 'DINE_IN_PENDING';
            orderIsPaid = false;
            orderPaidAt = null;
        }
        else if (type === 'DELIVERY') {
            orderStatus = 'DELIVERY_PENDING';
            orderIsPaid = false;
            orderPaidAt = null;
        }
        else {
            orderStatus = 'NEW';
            orderIsPaid = isPaid || false;
            orderPaidAt = orderIsPaid ? new Date() : null;
        }
        if (sourceWebOrderId) {
            console.log(`📝 Order created from web order transfer: ${sourceWebOrderId} → source = WEB, status = ${orderStatus}`);
        }
        // ── Atomic: serial number increment + order insert in one transaction ──
        // Prevents duplicate serial numbers when multiple POS devices submit simultaneously.
        const { order, serial } = await index_1.prisma.$transaction(async (tx) => {
            const serial = await (0, serialNumberService_1.getNextSerialNumberInTx)(tx, req.branchId);
            const orderNumber = `ORD-${serial.formattedSerial}`;
            const order = await tx.order.create({
                data: {
                    orderNumber,
                    serialNumber: serial.serialNumber,
                    simpleOrderNumber: serial.simpleOrderNumber,
                    cashierName,
                    offlineId,
                    type,
                    status: orderStatus,
                    branchId: req.branchId,
                    customerId: customer.id,
                    customerPhone: customerPhone || customer.phone,
                    customerName: effectiveCustomerName || customer.name,
                    areaId: areaId || null,
                    deliveryAddress,
                    deliveryFee: deliveryFee || 0,
                    tax: tax || 0,
                    paymentMethod,
                    tableNumber: tableNumber || null,
                    isPaid: orderIsPaid,
                    paidAt: orderPaidAt,
                    subtotal,
                    total,
                    discount: discount || 0,
                    sessionId: sessionId || undefined,
                    notes,
                    source: orderSource,
                    createdById,
                    items: {
                        create: items.map((item) => ({
                            productId: item.productId,
                            productName: item.productName,
                            sizeId: item.sizeId,
                            sizeName: item.sizeName,
                            sizePrice: item.sizePrice,
                            quantity: item.quantity,
                            unitPrice: item.unitPrice,
                            totalPrice: item.totalPrice,
                            notes: item.notes,
                            extras: item.extras ? {
                                create: item.extras.map((extra) => ({
                                    extraId: extra.extraId,
                                    extraName: extra.extraName,
                                    quantity: extra.quantity || 1,
                                    unitPrice: extra.unitPrice,
                                    totalPrice: extra.totalPrice,
                                })),
                            } : undefined,
                        })),
                    },
                },
                include: {
                    customer: true,
                    items: { include: { extras: true, size: true } },
                    area: true,
                },
            });
            return { order, serial };
        });
        await logOrderAction(order.id, 'created', createdById, cashierName, { type, source: orderSource });
        // Forward every new order to the main branch room for cross-branch visibility
        (0, socket_1.emitToMainBranch)('branch:order_received', {
            ...order,
            sourceBranchId: req.branchId,
            isFromPOS: orderSource !== 'WEB',
        });
        // Update customer stats (only for real customers, not generic walk-in)
        if (customerPhone) {
            await index_1.prisma.customer.update({
                where: { id: customer.id },
                data: {
                    totalOrders: { increment: 1 },
                    totalSpent: { increment: total },
                    lastOrderAt: new Date(),
                    name: effectiveCustomerName || customer.name,
                },
            });
        }
        // Create print jobs based on order type AND source
        const printJobs = [];
        const isWebPickup = type === 'PICKUP' && sourceWebOrderId;
        const isPosPickup = type === 'PICKUP' && !sourceWebOrderId;
        if (type === 'DELIVERY') {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
        }
        else if (type === 'DINE_IN') {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
        }
        else if (isWebPickup) {
            // Web Pickup: KITCHEN only (customer pays on arrival)
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
        }
        else if (isPosPickup) {
            // POS Takeaway: KITCHEN + INVOICE (paid immediately)
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'INVOICE', copies: 1 });
        }
        else if (type === 'PICKUP_UNPAID' || type === 'WEB_PICKUP') {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
        }
        else if (type === 'PICKUP_PAID') {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'INVOICE', copies: 1 });
        }
        if (printJobs.length > 0) {
            await index_1.prisma.orderPrint.createMany({ data: printJobs });
        }
        // Emit drawer open only for POS takeaway (paid immediately), NOT for web pickup
        if (isPosPickup || type === 'PICKUP_PAID') {
            (0, socket_1.emitToPOS)('drawer:open', { orderId: order.id });
        }
        // Emit real-time event to POS if from web
        if (source === 'WEB' || orderSource === 'WEB') {
            (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:push', {
                type: 'NEW_ORDER',
                order,
                timestamp: new Date().toISOString(),
            });
        }
        // If this order was created from a transferred web order, notify the customer and mark original as transferred
        if (sourceWebOrderId) {
            // Update the original WebOrder status to prevent re-display
            try {
                await index_1.prisma.webOrder.update({
                    where: { id: sourceWebOrderId },
                    data: { status: 'TRANSFERRED' },
                });
                console.log(`📋 Original web order ${sourceWebOrderId} marked as TRANSFERRED`);
            }
            catch (err) {
                console.warn(`⚠️ Could not update web order ${sourceWebOrderId}:`, err);
            }
            // Notify the customer that their order was confirmed
            (0, socket_1.emitToCustomer)(sourceWebOrderId, 'order:confirmed', {
                orderId: order.id,
                orderNumber: order.orderNumber,
                status: 'CONFIRMED',
                message: 'تم تأكيد طلبك وجاري تجهيزه',
            });
        }
        res.status(201).json(order);
    }
    catch (error) {
        console.error('Create order error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء الطلب' });
    }
});
// Accept order (admin or pos)
router.post('/:id/accept', async (req, res) => {
    try {
        const order = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!order) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (order.status !== 'NEW' && order.status !== 'PENDING') {
            return res.status(400).json({ error: 'يمكن قبول الطلبات الجديدة فقط' });
        }
        const updated = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                status: 'ACCEPTED',
                isAccepted: true,
                acceptedAt: new Date(),
                acceptedById: req.userId ?? undefined,
                acceptedByName: req.user?.name ?? undefined,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        await logOrderAction(updated.id, 'accepted', req.userId, req.user?.name);
        console.log(`📋 Order #${order.orderNumber} accepted by ${req.user?.name ?? req.userId}`);
        // Emit to customer web
        (0, socket_1.emitToCustomer)(updated.id, 'order:accepted', {
            orderId: updated.id,
            status: updated.status,
        });
        // Emit to POS
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: updated.id,
            status: updated.status,
            timestamp: new Date().toISOString(),
        });
        // Emit to Admin
        (0, socket_1.emitToAllRestaurant)(req.branchId, 'order:accepted', {
            orderId: updated.id,
            orderNumber: updated.orderNumber,
            status: 'ACCEPTED',
            source: updated.source,
            timestamp: new Date().toISOString(),
        });
        res.json(updated);
    }
    catch (error) {
        console.error('Accept order error:', error);
        res.status(500).json({ error: 'خطأ في قبول الطلب' });
    }
});
// Reject (cancel) web order
router.post('/:id/reject', async (req, res) => {
    try {
        const order = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!order) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (order.status !== 'NEW' && order.status !== 'PENDING') {
            return res.status(400).json({ error: 'يمكن رفض الطلبات الجديدة فقط' });
        }
        const { reason } = req.body;
        const now = new Date();
        const updated = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                status: 'CANCELLED',
                rejectionReason: reason || null,
                rejectedAt: now,
                rejectedById: req.userId ?? undefined,
                rejectedByName: req.user?.name ?? undefined,
            },
        });
        await logOrderAction(updated.id, 'rejected', req.userId, req.user?.name, { reason: reason || null });
        // Emit to customer web with reason
        (0, socket_1.emitToCustomer)(updated.id, 'order:rejected', {
            orderId: updated.id,
            status: updated.status,
            reason: reason || null,
        });
        // Emit to POS
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: updated.id,
            status: updated.status,
            timestamp: new Date().toISOString(),
        });
        res.json(updated);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في رفض الطلب' });
    }
});
const VALID_TRANSITIONS = {
    'NEW': ['ACCEPTED', 'CANCELLED'],
    'ACCEPTED': ['PREPARING', 'COMPLETED', 'CANCELLED'],
    'PREPARING': ['READY', 'CANCELLED'],
    'READY': ['COMPLETED', 'CANCELLED'],
    'DINE_IN_PENDING': ['PREPARING', 'COMPLETED', 'CANCELLED'],
    'DELIVERY_PENDING': ['ACCEPTED', 'CANCELLED'],
    'PICKUP_PENDING_UNPAID': ['COMPLETED', 'CANCELLED'],
    'DELIVERY_WITH_DRIVER': ['DELIVERY_AWAITING_CASH', 'COMPLETED', 'CANCELLED'],
    'DELIVERY_AWAITING_CASH': ['COMPLETED', 'CANCELLED'],
    'COMPLETED': [],
    'CANCELLED': [],
};
router.patch('/:id/status', async (req, res) => {
    try {
        const { status, userId } = req.body;
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            select: { status: true },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        const allowed = VALID_TRANSITIONS[existing.status] || [];
        if (!allowed.includes(status)) {
            return res.status(400).json({
                error: `لا يمكن تغيير الحالة من ${existing.status} إلى ${status}`,
            });
        }
        const updateData = { status };
        if (status === 'ACCEPTED') {
            updateData.isAccepted = true;
            updateData.acceptedAt = new Date();
            updateData.acceptedById = userId;
        }
        if (status === 'COMPLETED') {
            updateData.isPrinted = true;
            updateData.printedAt = new Date();
            updateData.completedAt = new Date();
            updateData.completedById = userId;
        }
        const order = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: updateData,
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
            },
        });
        // Emit status change
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: order.id,
            status: order.status,
            timestamp: new Date().toISOString(),
        });
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث حالة الطلب' });
    }
});
router.patch('/:id/pay', async (req, res) => {
    try {
        const { paymentMethod, userId } = req.body;
        // Check if already paid - prevent double payment
        const existingOrder = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            select: { isPaid: true, type: true, status: true },
        });
        if (!existingOrder) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (existingOrder.isPaid) {
            return res.status(400).json({ error: 'تم الدفع مسبقاً لهذا الطلب' });
        }
        if (existingOrder.type !== 'PICKUP_UNPAID') {
            return res.status(400).json({ error: 'فقط الطلبات غير المدفوعة يمكن تأكيد دفعها' });
        }
        const order = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                isPaid: true,
                paidAt: new Date(),
                paymentMethod,
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: userId,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
            },
        });
        // Create print job for invoice
        await index_1.prisma.orderPrint.create({
            data: {
                orderId: order.id,
                type: 'INVOICE',
                copies: 1,
            },
        });
        // Emit to POS for drawer opening
        (0, socket_1.emitToPOS)('drawer:open', { orderId: order.id });
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تأكيد الدفع' });
    }
});
// POST /api/orders/:id/mark-paid - Mark order as paid (Dine-In & Pickup)
router.post('/:id/mark-paid', async (req, res) => {
    try {
        const { paymentMethod } = req.body;
        const cashierId = req.userId;
        const cashierName = req.user?.name ?? null;
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            select: { isPaid: true, status: true, type: true },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (existing.isPaid) {
            return res.status(400).json({ error: 'تم الدفع مسبقاً' });
        }
        const order = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                isPaid: true,
                paidAt: new Date(),
                paymentMethod: paymentMethod || 'cash',
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: cashierId ?? undefined,
                paidById: cashierId ?? undefined,
                paidByName: cashierName ?? undefined,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        // Create print job for invoice
        await index_1.prisma.orderPrint.create({
            data: { orderId: order.id, type: 'INVOICE', copies: 1 },
        });
        // Emit drawer open
        (0, socket_1.emitToPOS)('drawer:open', { orderId: order.id });
        // Emit to both POS and Admin
        const paidPayload = {
            orderId: order.id,
            orderNumber: order.orderNumber,
            status: 'COMPLETED',
            isPaid: true,
            timestamp: new Date().toISOString(),
        };
        (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:paid', paidPayload);
        (0, socket_1.emitToAllRestaurant)(req.branchId, 'order:paid', paidPayload);
        await logOrderAction(order.id, 'paid', cashierId, cashierName, { paymentMethod: paymentMethod || 'cash' });
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تأكيد الدفع' });
    }
});
// POST /api/orders/:id/assign-driver - Assign driver to delivery order
router.post('/:id/assign-driver', async (req, res) => {
    try {
        const { driverId } = req.body;
        if (!driverId) {
            return res.status(400).json({ error: 'معرف السواق مطلوب' });
        }
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: { driverDelivery: true },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (existing.driverDelivery) {
            return res.status(400).json({ error: 'تم تعيين سواق لهذا الطلب مسبقاً' });
        }
        const driver = await index_1.prisma.driver.findFirst({
            where: { id: driverId, branchId: req.branchId, isActive: true },
        });
        if (!driver) {
            return res.status(404).json({ error: 'السواق غير موجود أو غير نشط' });
        }
        // Create DriverDelivery record
        await index_1.prisma.driverDelivery.create({
            data: {
                driverId,
                orderId: req.params.id,
                amount: existing.total,
                status: 'ASSIGNED',
            },
        });
        // Update order status
        const handedAt = new Date();
        const order = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                status: 'DELIVERY_WITH_DRIVER',
                driverId,
                driverName: driver.name,
                handedToDriverById: req.userId ?? undefined,
                handedToDriverByName: req.user?.name ?? undefined,
                handedToDriverAt: handedAt,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
                driverDelivery: {
                    include: { driver: { select: { id: true, name: true, phone: true } } },
                },
            },
        });
        // Update driver stats
        await index_1.prisma.driver.update({
            where: { id: driverId },
            data: { totalDeliveries: { increment: 1 } },
        });
        // Create print job for delivery receipt
        await index_1.prisma.orderPrint.create({
            data: { orderId: order.id, type: 'DELIVERY', copies: 2 },
        });
        await logOrderAction(order.id, 'handed_to_driver', req.userId, req.user?.name, { driverId, driverName: driver.name });
        console.log(`🚗 Order #${order.orderNumber} handed to driver ${driver.name} by ${req.user?.name ?? req.userId}`);
        (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:driver-assigned', {
            orderId: order.id,
            driverId,
            driverName: driver.name,
            timestamp: new Date().toISOString(),
        });
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: order.id,
            status: 'DELIVERY_WITH_DRIVER',
            driverId,
            driverName: driver.name,
            timestamp: new Date().toISOString(),
        });
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تعيين السواق' });
    }
});
/**
 * Mark delivery order as paid after driver returns with cash
 * POST /api/orders/:id/cash-collected
 * This is the simplified final step: directly sets status = COMPLETED, isPaid = true
 * and emits to both POS and Admin rooms for real-time updates.
 */
router.post('/:id/cash-collected', async (req, res) => {
    try {
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (existing.isPaid) {
            return res.status(400).json({ error: 'تم الدفع مسبقاً' });
        }
        const updatedOrder = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                isPaid: true,
                paidAt: new Date(),
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: req.userId ?? undefined,
                paidById: req.userId ?? undefined,
                paidByName: req.user?.name ?? undefined,
                paymentMethod: 'CASH_ON_DELIVERY',
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        console.log(`✅ Cash collected for order ${existing.orderNumber}, emitting socket events`);
        // Emit to POS - triggers removal from Unpaid Orders panel
        (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:cash_collected', {
            orderId: updatedOrder.id,
            orderNumber: updatedOrder.orderNumber,
            status: 'COMPLETED',
            isPaid: true,
            timestamp: new Date().toISOString(),
        });
        // Emit to Admin - triggers status update in orders screen
        (0, socket_1.emitToAllRestaurant)(req.branchId, 'order:status_updated', {
            orderId: updatedOrder.id,
            orderNumber: updatedOrder.orderNumber,
            status: 'COMPLETED',
            isPaid: true,
            source: updatedOrder.source,
            timestamp: new Date().toISOString(),
        });
        // Emit global paid event for any other listeners
        (0, socket_1.emitToPOS)('order:paid', {
            orderId: updatedOrder.id,
            branchId: req.branchId,
            orderNumber: updatedOrder.orderNumber,
            timestamp: new Date().toISOString(),
        });
        res.json({ success: true, order: updatedOrder });
    }
    catch (error) {
        console.error('Cash collected error:', error);
        res.status(500).json({ error: error.message });
    }
});
// POST /api/orders/:id/collect-cash - Record cash collection from driver
router.post('/:id/collect-cash', async (req, res) => {
    try {
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: {
                driverDelivery: {
                    include: { driver: true },
                },
            },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (!existing.driverDelivery) {
            return res.status(400).json({ error: 'لا يوجد سواق معين لهذا الطلب' });
        }
        if (existing.driverDelivery.status === 'RETURNED') {
            return res.status(400).json({ error: 'تم تحصيل الفلوس مسبقاً' });
        }
        const now = new Date();
        // Update DriverDelivery
        await index_1.prisma.driverDelivery.update({
            where: { id: existing.driverDelivery.id },
            data: {
                status: 'RETURNED',
                collectedAt: now,
            },
        });
        // Update order
        const order = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                status: 'DELIVERY_AWAITING_CASH',
                isPaid: true,
                paidAt: now,
                completedById: req.userId,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
                driverDelivery: {
                    include: { driver: true },
                },
            },
        });
        // Update driver totals
        await index_1.prisma.driver.update({
            where: { id: existing.driverDelivery.driverId },
            data: {
                totalCollected: { increment: existing.driverDelivery.amount },
            },
        });
        // Emit drawer open
        (0, socket_1.emitToPOS)('drawer:open', { orderId: order.id });
        (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:cash-collected', {
            orderId: order.id,
            timestamp: now.toISOString(),
        });
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: order.id,
            status: 'DELIVERY_AWAITING_CASH',
            timestamp: now.toISOString(),
        });
        res.json(order);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تسجيل تحصيل الفلوس' });
    }
});
// POST /api/orders/:id/complete-collection - Finalize order after cash collection
router.post('/:id/complete-collection', async (req, res) => {
    try {
        const existing = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: { driverDelivery: true },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (existing.status !== 'DELIVERY_AWAITING_CASH') {
            return res.status(400).json({ error: 'الطلب ليس بانتظار تحصيل' });
        }
        const updated = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: req.userId,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
                driver: { select: { id: true, name: true, phone: true } },
                driverDelivery: { include: { driver: { select: { id: true, name: true, phone: true } } } },
            },
        });
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: updated.id,
            status: updated.status,
            timestamp: new Date().toISOString(),
        });
        (0, socket_1.emitToPOSRestaurant)(req.branchId, 'order:completed', {
            orderId: updated.id,
            timestamp: new Date().toISOString(),
        });
        res.json(updated);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في إنهاء الطلب' });
    }
});
// PUT - Update order (admin or cashier, but cannot edit completed)
router.put('/:id', auth_1.requireAuth, async (req, res) => {
    try {
        const { id } = req.params;
        const { type, status, isPaid, paymentMethod, deliveryAddress, areaId, deliveryFee, discount, tax, notes, items, customerName, customerPhone, } = req.body;
        const existing = await index_1.prisma.order.findFirst({
            where: { id, branchId: req.branchId },
            include: { items: { include: { extras: true } } },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        // Cannot edit completed, cancelled, or rejected orders
        // Also cannot edit delivery orders once dispatched with driver or awaiting cash
        if (existing.status === 'COMPLETED' || existing.status === 'CANCELLED' || existing.status === 'REJECTED') {
            return res.status(400).json({
                error: 'لا يمكن تعديل طلب مكتمل أو ملغي أو مرفوض',
                message: 'Cannot edit completed, cancelled, or rejected order',
            });
        }
        if (existing.type === 'DELIVERY' &&
            (existing.status === 'DELIVERY_WITH_DRIVER' || existing.status === 'DELIVERY_AWAITING_CASH')) {
            return res.status(400).json({
                error: 'لا يمكن تعديل طلب توصيل بعد تسليمه للدليفري',
                message: 'Cannot edit delivery order after handing to driver',
            });
        }
        // Recalculate subtotal from items
        let subtotal = existing.subtotal;
        if (items && items.length > 0) {
            // Delete old items and their extras
            await index_1.prisma.orderItem.deleteMany({ where: { orderId: id } });
            subtotal = items.reduce((sum, item) => sum + (item.unitPrice * item.quantity), 0);
        }
        const delivery = deliveryFee ?? existing.deliveryFee;
        const disc = discount ?? existing.discount;
        const tx = tax ?? existing.tax;
        const total = subtotal + delivery + tx - disc;
        const updateData = {
            type: type ?? existing.type,
            status: status ?? existing.status,
            isPaid: isPaid ?? existing.isPaid,
            paymentMethod: paymentMethod ?? existing.paymentMethod,
            deliveryAddress: deliveryAddress ?? existing.deliveryAddress,
            areaId: areaId ?? existing.areaId,
            deliveryFee: delivery,
            discount: disc,
            tax: tx,
            subtotal,
            total,
            notes: notes ?? existing.notes,
            updatedAt: new Date(),
        };
        // Allow updating customer info
        if (customerName !== undefined)
            updateData.customerName = customerName;
        if (customerPhone !== undefined)
            updateData.customerPhone = customerPhone;
        // Build items create payload if provided
        if (items && items.length > 0) {
            updateData.items = {
                create: items.map((item) => ({
                    productId: item.productId,
                    productName: item.productName,
                    sizeId: item.sizeId,
                    sizeName: item.sizeName,
                    sizePrice: item.sizePrice ?? item.unitPrice,
                    quantity: item.quantity,
                    unitPrice: item.unitPrice,
                    totalPrice: item.unitPrice * item.quantity,
                    notes: item.notes,
                    extras: item.extras ? {
                        create: item.extras.map((extra) => ({
                            extraId: extra.extraId,
                            extraName: extra.extraName,
                            quantity: extra.quantity || 1,
                            unitPrice: extra.unitPrice,
                            totalPrice: extra.unitPrice * (extra.quantity || 1),
                        })),
                    } : undefined,
                })),
            };
        }
        const updatedOrder = await index_1.prisma.order.update({
            where: { id },
            data: updateData,
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        // Emit socket event for real-time update
        const io = req.app.get('io');
        if (io) {
            io.to(`admin_${req.branchId}`).emit('order:updated', {
                orderId: id,
                order: updatedOrder,
                timestamp: new Date().toISOString(),
            });
            io.to(`pos_${req.branchId}`).emit('order:updated', {
                orderId: id,
                order: updatedOrder,
                timestamp: new Date().toISOString(),
            });
        }
        console.log(`✏️ Order #${existing.orderNumber} updated by user ${req.userId}`);
        res.json(updatedOrder);
    }
    catch (error) {
        console.error('Update order error:', error);
        res.status(500).json({ error: 'خطأ في تحديث الطلب' });
    }
});
// Mark order as printed (less strict - accepts any non-cancelled order)
router.patch('/:id/print', async (req, res) => {
    try {
        const { id } = req.params;
        const order = await index_1.prisma.order.findFirst({
            where: { id, branchId: req.branchId },
        });
        if (!order) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (order.status === 'CANCELLED' || order.status === 'COMPLETED') {
            return res.status(400).json({ error: 'الطلب تم الانتهاء منه مسبقاً' });
        }
        const updated = await index_1.prisma.order.update({
            where: { id },
            data: {
                isPrinted: true,
                printedAt: new Date(),
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: req.userId,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        console.log(`🖨️ Order #${order.orderNumber} printed and completed via /print`);
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: updated.id,
            status: updated.status,
            isPrinted: true,
            timestamp: new Date().toISOString(),
        });
        res.json({ success: true, order: updated });
    }
    catch (error) {
        console.error('Print order error:', error);
        res.status(500).json({ error: error.message });
    }
});
// Mark order as printed and complete (POS web orders flow)
router.patch('/:id/printed', async (req, res) => {
    try {
        const order = await index_1.prisma.order.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!order) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        if (order.status !== 'ACCEPTED') {
            return res.status(400).json({ error: 'يمكن طباعة الطلبات المقبولة فقط' });
        }
        const updated = await index_1.prisma.order.update({
            where: { id: req.params.id },
            data: {
                isPrinted: true,
                printedAt: new Date(),
                status: 'COMPLETED',
                completedAt: new Date(),
                completedById: req.userId,
            },
            include: {
                customer: true,
                items: { include: { extras: true, size: true } },
                area: true,
            },
        });
        console.log(`🖨️ Order #${order.orderNumber} printed and completed`);
        // Emit to POS
        (0, socket_1.emitToPOS)('order:status:broadcast', {
            orderId: updated.id,
            status: updated.status,
            isPrinted: true,
            timestamp: new Date().toISOString(),
        });
        res.json(updated);
    }
    catch (error) {
        console.error('Print order error:', error);
        res.status(500).json({ error: 'خطأ في طباعة الطلب' });
    }
});
// DELETE - Hard delete order (admin only)
router.delete('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { id } = req.params;
        // Accept both the server UUID (id) and the client-side offline UUID (offlineId)
        // so POS-created orders are always deletable regardless of which ID Flutter holds.
        const existing = await index_1.prisma.order.findFirst({
            where: {
                branchId: req.branchId,
                OR: [{ id }, { offlineId: id }],
            },
            select: { id: true },
        });
        if (!existing) {
            return res.status(404).json({ error: 'الطلب غير موجود' });
        }
        // Cascade delete: order_item_extras → order_items → order
        await index_1.prisma.order.delete({ where: { id: existing.id } });
        res.json({ success: true, message: 'تم حذف الطلب بنجاح' });
    }
    catch (error) {
        console.error('Delete order error:', error);
        res.status(500).json({ error: 'خطأ في حذف الطلب' });
    }
});
exports.default = router;
//# sourceMappingURL=orders.js.map