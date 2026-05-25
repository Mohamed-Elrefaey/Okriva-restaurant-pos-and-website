"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const socket_1 = require("../socket");
const router = (0, express_1.Router)();
router.post('/sync', async (req, res) => {
    try {
        const { orders } = req.body;
        if (!orders || !Array.isArray(orders)) {
            return res.status(400).json({ error: 'يرجى إرسال مصفوفة الطلبات' });
        }
        const results = [];
        for (const offlineOrder of orders) {
            try {
                // Check for duplicate by offlineId
                let existingOrder = await index_1.prisma.order.findFirst({
                    where: { offlineId: offlineOrder.localId, branchId: req.branchId },
                });
                if (existingOrder) {
                    results.push({
                        localId: offlineOrder.localId,
                        serverId: existingOrder.id,
                        orderNumber: existingOrder.orderNumber,
                        success: true,
                    });
                    continue;
                }
                // Find or create customer
                let customer = await index_1.prisma.customer.findFirst({
                    where: { branchId: req.branchId, phone: offlineOrder.customerPhone },
                });
                if (!customer) {
                    customer = await index_1.prisma.customer.create({
                        data: {
                            phone: offlineOrder.customerPhone,
                            name: offlineOrder.customerName || null,
                            branchId: req.branchId,
                        },
                    });
                }
                // Auto-save address if new
                if (offlineOrder.deliveryAddress && offlineOrder.type === 'DELIVERY') {
                    // Validate area exists before using as FK (prevents P2003 on stale areaId)
                    if (offlineOrder.areaId) {
                        const area = await index_1.prisma.area.findUnique({ where: { id: offlineOrder.areaId } });
                        if (!area) {
                            console.warn(`⚠️ Area ${offlineOrder.areaId} not found for branch ${req.branchId} — saving address without area`);
                        }
                    }
                    const existingAddress = await index_1.prisma.customerAddress.findFirst({
                        where: {
                            customerId: customer.id,
                            address: { contains: offlineOrder.deliveryAddress },
                        },
                    });
                    if (!existingAddress) {
                        await index_1.prisma.customerAddress.create({
                            data: {
                                customerId: customer.id,
                                label: 'مندوب التوصيل',
                                address: offlineOrder.deliveryAddress,
                                areaId: offlineOrder.areaId || undefined,
                                isDefault: true,
                            },
                        });
                    }
                }
                // Generate order number
                const date = new Date();
                const dateStr = date.toISOString().slice(0, 10).replace(/-/g, '');
                const random = Math.floor(Math.random() * 1000).toString().padStart(3, '0');
                const orderNumber = `ORD-${dateStr}-${random}`;
                // Create order
                const order = await index_1.prisma.order.create({
                    data: {
                        orderNumber,
                        branchId: req.branchId,
                        offlineId: offlineOrder.localId,
                        type: offlineOrder.type,
                        status: offlineOrder.status || 'NEW',
                        customerId: customer.id,
                        customerPhone: offlineOrder.customerPhone,
                        customerName: offlineOrder.customerName || customer.name,
                        areaId: offlineOrder.areaId,
                        deliveryAddress: offlineOrder.deliveryAddress,
                        deliveryFee: offlineOrder.deliveryFee || 0,
                        paymentMethod: offlineOrder.paymentMethod,
                        isPaid: offlineOrder.isPaid || offlineOrder.type === 'PICKUP_PAID',
                        subtotal: offlineOrder.subtotal,
                        total: offlineOrder.total,
                        discount: offlineOrder.discount || 0,
                        notes: offlineOrder.notes,
                        source: offlineOrder.source,
                        createdById: offlineOrder.createdById,
                        items: {
                            create: offlineOrder.items.map((item) => ({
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
                });
                // Create print jobs based on order type
                const printJobs = [];
                if (offlineOrder.type === 'DELIVERY') {
                    printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'DELIVERY', copies: 2 });
                }
                else if (offlineOrder.type === 'PICKUP_UNPAID') {
                    printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'WAITING', copies: 1 });
                }
                else if (offlineOrder.type === 'PICKUP_PAID') {
                    printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'INVOICE', copies: 1 });
                }
                if (printJobs.length > 0) {
                    await index_1.prisma.orderPrint.createMany({ data: printJobs });
                }
                results.push({
                    localId: offlineOrder.localId,
                    serverId: order.id,
                    orderNumber: order.orderNumber,
                    success: true,
                });
            }
            catch (err) {
                results.push({
                    localId: offlineOrder.localId,
                    serverId: '',
                    orderNumber: '',
                    success: false,
                    error: err.message,
                });
            }
        }
        // Emit to POS if there are new orders
        const successfulOrders = results.filter(r => r.success);
        if (successfulOrders.length > 0) {
            (0, socket_1.emitToPOS)('sync:complete', {
                syncedCount: successfulOrders.length,
                timestamp: new Date().toISOString(),
            });
        }
        res.json({
            total: results.length,
            success: results.filter(r => r.success).length,
            failed: results.filter(r => !r.success).length,
            results,
        });
    }
    catch (error) {
        console.error('Offline sync error:', error);
        res.status(500).json({ error: 'خطأ في مزامنة الطلبات' });
    }
});
exports.default = router;
//# sourceMappingURL=offline.js.map