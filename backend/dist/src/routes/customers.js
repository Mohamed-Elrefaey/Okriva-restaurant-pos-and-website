"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
// GET /api/customers - List customers with search and filter
router.get('/', async (req, res) => {
    try {
        const { search, sortBy, sortOrder } = req.query;
        const where = { branchId: req.branchId };
        if (search) {
            where.OR = [
                { phone: { contains: search } },
                { name: { contains: search } },
            ];
        }
        const orderBy = {};
        if (sortBy === 'totalSpent')
            orderBy.totalSpent = sortOrder === 'asc' ? 'asc' : 'desc';
        else if (sortBy === 'totalOrders')
            orderBy.totalOrders = sortOrder === 'asc' ? 'asc' : 'desc';
        else if (sortBy === 'lastOrderAt')
            orderBy.lastOrderAt = sortOrder === 'asc' ? 'asc' : 'desc';
        else
            orderBy.createdAt = 'desc';
        const customers = await index_1.prisma.customer.findMany({
            where,
            include: {
                addresses: { include: { area: true }, orderBy: { lastUsedAt: 'desc' } },
                orders: {
                    take: 5,
                    orderBy: { createdAt: 'desc' },
                    select: { id: true, orderNumber: true, total: true, status: true, createdAt: true, type: true },
                },
                _count: { select: { orders: true } },
            },
            orderBy,
        });
        res.json(customers);
    }
    catch (error) {
        console.error('List customers error:', error);
        res.status(500).json({ error: 'خطأ في جلب العملاء' });
    }
});
// GET /api/customers/phone/:phone - Alias for by-phone (frontend compatibility)
router.get('/phone/:phone', async (req, res) => {
    req.params.phone = req.params.phone;
    const { phone } = req.params;
    const customer = await index_1.prisma.customer.findFirst({
        where: { phone, branchId: req.branchId },
        include: {
            addresses: { include: { area: true }, orderBy: { lastUsedAt: 'desc' } },
            _count: { select: { orders: true } },
        },
    });
    if (!customer) {
        return res.status(404).json({ error: 'العميل غير موجود' });
    }
    res.json(customer);
});
// GET /api/customers/by-phone/:phone - Enhanced: returns customer with lastAddress + allAddresses + areaDeliveryFee
router.get('/by-phone/:phone', async (req, res) => {
    try {
        const { phone } = req.params;
        const branchId = req.branchId;
        console.log(`🔍 by-phone: Searching for phone="${phone}" restaurantId=${branchId}`);
        if (!branchId) {
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        }
        const customer = await index_1.prisma.customer.findFirst({
            where: { phone, branchId },
            include: {
                addresses: { include: { area: true }, orderBy: { lastUsedAt: 'desc' } },
                _count: { select: { orders: true } },
            },
        });
        if (!customer) {
            console.log(`❌ by-phone: Customer not found for phone="${phone}"`);
            return res.status(404).json({ error: 'العميل غير موجود' });
        }
        console.log(`✅ by-phone: Found "${customer.name}", addresses=${customer.addresses.length}`);
        const lastAddress = customer.addresses[0] || null;
        const mappedAddresses = customer.addresses.map(addr => ({
            id: addr.id,
            customerId: addr.customerId,
            label: addr.label,
            address: addr.address,
            areaId: addr.areaId,
            areaName: addr.area?.nameAr || addr.area?.name || null,
            areaDeliveryFee: addr.area?.deliveryFee || 0,
            building: addr.building,
            floor: addr.floor,
            apartment: addr.apartment,
            landmark: addr.landmark,
            isDefault: addr.isDefault,
            lastUsedAt: addr.lastUsedAt,
        }));
        res.json({
            id: customer.id,
            phone: customer.phone,
            name: customer.name,
            totalOrders: customer.totalOrders,
            totalSpent: customer.totalSpent,
            lastOrderAt: customer.lastOrderAt,
            createdAt: customer.createdAt,
            _count: customer._count,
            lastAddress: lastAddress || null,
            allAddresses: mappedAddresses,
            addresses: mappedAddresses,
        });
    }
    catch (error) {
        console.error('❌ by-phone error:', error);
        res.status(500).json({ error: error.message });
    }
});
// GET /api/customers/:id - Customer details with orders
router.get('/:id', async (req, res) => {
    try {
        const customer = await index_1.prisma.customer.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
            include: {
                addresses: { include: { area: true }, orderBy: { lastUsedAt: 'desc' } },
                orders: {
                    orderBy: { createdAt: 'desc' },
                    include: { items: { include: { extras: true } } },
                },
            },
        });
        if (!customer) {
            return res.status(404).json({ error: 'العميل غير موجود' });
        }
        res.json(customer);
    }
    catch (error) {
        console.error('Get customer error:', error);
        res.status(500).json({ error: 'خطأ في جلب العميل' });
    }
});
// GET /api/customers/:id/orders - Customer order history
router.get('/:id/orders', async (req, res) => {
    try {
        const orders = await index_1.prisma.order.findMany({
            where: { customerId: req.params.id, branchId: req.branchId },
            include: {
                items: { include: { extras: true, size: true } },
                area: true,
                createdBy: { select: { id: true, name: true } },
            },
            orderBy: { createdAt: 'desc' },
        });
        res.json(orders);
    }
    catch (error) {
        console.error('Get customer orders error:', error);
        res.status(500).json({ error: 'خطأ في جلب طلبات العميل' });
    }
});
// Find or create customer by phone - CORE business logic
router.post('/find-or-create', async (req, res) => {
    try {
        const { phone, name } = req.body;
        if (!phone) {
            return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
        }
        let customer = await index_1.prisma.customer.findFirst({
            where: { phone, branchId: req.branchId },
            include: {
                addresses: { include: { area: true } },
                _count: { select: { orders: true } },
            },
        });
        if (!customer) {
            customer = await index_1.prisma.customer.create({
                data: { phone, name: name || null, branchId: req.branchId },
                include: {
                    addresses: { include: { area: true } },
                    _count: { select: { orders: true } },
                },
            });
            console.log(`👤 New customer auto-created: ${phone}`);
        }
        else if (name && name !== customer.name) {
            customer = await index_1.prisma.customer.update({
                where: { id: customer.id },
                data: { name },
                include: {
                    addresses: { include: { area: true } },
                    _count: { select: { orders: true } },
                },
            });
        }
        res.json(customer);
    }
    catch (error) {
        console.error('Find or create customer error:', error);
        res.status(500).json({ error: 'خطأ في جلب/إنشاء العميل' });
    }
});
// POST /api/customers - Create new customer
router.post('/', async (req, res) => {
    try {
        const { phone, name } = req.body;
        if (!phone) {
            return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
        }
        const existing = await index_1.prisma.customer.findFirst({
            where: { phone, branchId: req.branchId },
        });
        if (existing) {
            return res.status(409).json({ error: 'العميل موجود بالفعل' });
        }
        const customer = await index_1.prisma.customer.create({
            data: { phone, name: name || null, branchId: req.branchId },
        });
        res.status(201).json(customer);
    }
    catch (error) {
        console.error('Create customer error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء العميل' });
    }
});
// PUT /api/customers/:id - Update customer
router.put('/:id', async (req, res) => {
    try {
        const { name } = req.body;
        const customer = await index_1.prisma.customer.updateMany({
            where: { id: req.params.id, branchId: req.branchId },
            data: { name },
        });
        if (customer.count === 0) {
            return res.status(404).json({ error: 'العميل غير موجود' });
        }
        const updated = await index_1.prisma.customer.findUnique({
            where: { id: req.params.id },
            include: { addresses: { include: { area: true } } },
        });
        res.json(updated);
    }
    catch (error) {
        console.error('Update customer error:', error);
        res.status(500).json({ error: 'خطأ في تحديث العميل' });
    }
});
// DELETE /api/customers/:id - Delete customer
router.delete('/:id', async (req, res) => {
    try {
        const customer = await index_1.prisma.customer.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!customer) {
            return res.status(404).json({ error: 'العميل غير موجود' });
        }
        await index_1.prisma.customer.delete({ where: { id: req.params.id } });
        res.json({ success: true });
    }
    catch (error) {
        console.error('Delete customer error:', error);
        res.status(500).json({ error: 'خطأ في حذف العميل' });
    }
});
// POST /api/customers/:id/addresses - Add customer address
router.post('/:id/addresses', async (req, res) => {
    try {
        const { label, address, areaId, building, floor, apartment, landmark, isDefault } = req.body;
        const customer = await index_1.prisma.customer.findFirst({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (!customer) {
            return res.status(404).json({ error: 'العميل غير موجود' });
        }
        if (isDefault) {
            await index_1.prisma.customerAddress.updateMany({
                where: { customerId: req.params.id },
                data: { isDefault: false },
            });
        }
        const customerAddress = await index_1.prisma.customerAddress.create({
            data: {
                customerId: req.params.id,
                label: label || 'المنزل',
                address,
                areaId,
                building,
                floor,
                apartment,
                landmark,
                isDefault: isDefault || false,
            },
            include: { area: true },
        });
        res.status(201).json(customerAddress);
    }
    catch (error) {
        console.error('Add address error:', error);
        res.status(500).json({ error: 'خطأ في إضافة العنوان' });
    }
});
// PUT /api/customers/addresses/:id - Update customer address
router.put('/addresses/:id', async (req, res) => {
    try {
        const { label, address, areaId, building, floor, apartment, landmark, isDefault } = req.body;
        const addr = await index_1.prisma.customerAddress.findUnique({
            where: { id: req.params.id },
            include: { customer: true },
        });
        if (!addr || addr.customer.branchId !== req.branchId) {
            return res.status(404).json({ error: 'العنوان غير موجود' });
        }
        if (isDefault) {
            await index_1.prisma.customerAddress.updateMany({
                where: { customerId: addr.customerId },
                data: { isDefault: false },
            });
        }
        const updated = await index_1.prisma.customerAddress.update({
            where: { id: req.params.id },
            data: {
                label, address, areaId, building, floor, apartment, landmark,
                isDefault: isDefault || false,
            },
            include: { area: true },
        });
        res.json(updated);
    }
    catch (error) {
        console.error('Update address error:', error);
        res.status(500).json({ error: 'خطأ في تحديث العنوان' });
    }
});
// DELETE /api/customers/addresses/:id - Delete customer address
router.delete('/addresses/:id', async (req, res) => {
    try {
        const addr = await index_1.prisma.customerAddress.findUnique({
            where: { id: req.params.id },
            include: { customer: true },
        });
        if (!addr || addr.customer.branchId !== req.branchId) {
            return res.status(404).json({ error: 'العنوان غير موجود' });
        }
        await index_1.prisma.customerAddress.delete({ where: { id: req.params.id } });
        res.json({ success: true });
    }
    catch (error) {
        console.error('Delete address error:', error);
        res.status(500).json({ error: 'خطأ في حذف العنوان' });
    }
});
exports.default = router;
//# sourceMappingURL=customers.js.map