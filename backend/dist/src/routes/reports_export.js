"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
function getRestaurantId(req) {
    const rid = req.branchId || req.user?.branchId || null;
    if (rid)
        return rid;
    const slug = req.query.restaurantSlug || req.restaurantSlug;
    if (slug)
        return slug;
    return null;
}
function generatePDFReport(data, type) {
    return Buffer.from(`PDF Report - ${type}\nDate: ${new Date().toISOString()}\nData: ${JSON.stringify(data)}`);
}
function generateExcelReport(data, type) {
    const headers = Object.keys(data[0] || {});
    const csv = [
        headers.join(','),
        ...data.map(row => headers.map(h => row[h]).join(','))
    ].join('\n');
    return Buffer.from(csv);
}
router.get('/daily', async (req, res) => {
    try {
        const { date, format = 'pdf' } = req.query;
        const targetDate = date ? new Date(date) : new Date();
        const startOfDay = new Date(targetDate.setHours(0, 0, 0, 0));
        const endOfDay = new Date(targetDate.setHours(23, 59, 59, 999));
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const orders = await index_1.prisma.order.findMany({
            where: {
                createdAt: { gte: startOfDay, lte: endOfDay },
                status: { not: 'CANCELLED' },
                branchId,
            },
            include: { items: true, createdBy: { select: { name: true } } },
        });
        const report = {
            date: startOfDay.toISOString().split('T')[0],
            totalOrders: orders.length,
            totalSales: orders.reduce((sum, o) => sum + o.total, 0),
            byType: orders.reduce((acc, o) => {
                acc[o.type] = (acc[o.type] || 0) + 1;
                return acc;
            }, {}),
            byPayment: orders.reduce((acc, o) => {
                const method = o.paymentMethod || 'CASH';
                acc[method] = (acc[method] || 0) + o.total;
                return acc;
            }, {}),
        };
        if (format === 'excel') {
            const excelData = orders.map(o => ({
                orderNumber: o.orderNumber,
                type: o.type,
                status: o.status,
                customer: o.customerName || o.customerPhone,
                total: o.total,
                paymentMethod: o.paymentMethod,
                createdAt: o.createdAt.toISOString(),
                createdBy: o.createdBy?.name,
            }));
            res.setHeader('Content-Type', 'text/csv');
            res.setHeader('Content-Disposition', `attachment; filename=daily_report_${report.date}.csv`);
            res.send(generateExcelReport(excelData, 'daily'));
        }
        else {
            res.setHeader('Content-Type', 'application/pdf');
            res.setHeader('Content-Disposition', `attachment; filename=daily_report_${report.date}.pdf`);
            res.send(generatePDFReport(report, 'daily'));
        }
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
router.get('/monthly', async (req, res) => {
    try {
        const { year, month, format = 'pdf' } = req.query;
        const y = Number(year) || new Date().getFullYear();
        const m = Number(month) || new Date().getMonth() + 1;
        const startDate = new Date(y, m - 1, 1);
        const endDate = new Date(y, m, 0, 23, 59, 59, 999);
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const orders = await index_1.prisma.order.findMany({
            where: { createdAt: { gte: startDate, lte: endDate }, status: { not: 'CANCELLED' }, branchId },
            include: { items: { include: { product: { select: { categoryId: true } } } } },
        });
        const report = {
            year: y,
            month: m,
            totalOrders: orders.length,
            totalSales: orders.reduce((sum, o) => sum + o.total, 0),
        };
        res.json(report);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
router.get('/products', async (req, res) => {
    try {
        const { startDate, endDate, limit = 20, format = 'pdf' } = req.query;
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const where = { status: { not: 'CANCELLED' }, branchId };
        if (startDate || endDate) {
            where.createdAt = {};
            if (startDate)
                where.createdAt.gte = new Date(startDate);
            if (endDate)
                where.createdAt.lte = new Date(endDate);
        }
        const orders = await index_1.prisma.order.findMany({ where, include: { items: true } });
        const productStats = {};
        orders.forEach(order => {
            order.items.forEach(item => {
                const pid = item.productId;
                if (!pid)
                    return;
                if (!productStats[pid]) {
                    productStats[pid] = { name: item.productName, quantity: 0, total: 0 };
                }
                productStats[pid].quantity += item.quantity;
                productStats[pid].total += item.totalPrice;
            });
        });
        const topProducts = Object.entries(productStats)
            .map(([_, stats]) => stats)
            .sort((a, b) => b.total - a.total)
            .slice(0, Number(limit));
        res.json(topProducts);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
router.get('/employees', async (req, res) => {
    try {
        const { startDate, endDate, format = 'pdf' } = req.query;
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const where = { status: 'COMPLETED', branchId };
        if (startDate || endDate) {
            where.createdAt = {};
            if (startDate)
                where.createdAt.gte = new Date(startDate);
            if (endDate)
                where.createdAt.lte = new Date(endDate);
        }
        const orders = await index_1.prisma.order.groupBy({
            by: ['createdById'],
            where,
            _sum: { total: true },
            _count: true,
        });
        const users = await index_1.prisma.user.findMany({
            where: { id: { in: orders.map(o => o.createdById).filter(Boolean) } },
            select: { id: true, name: true },
        });
        const data = orders.map(o => {
            const user = users.find(u => u.id === o.createdById);
            return { name: user?.name || 'غير معروف', orderCount: o._count, totalSales: o._sum.total || 0 };
        });
        res.json(data);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
router.get('/customers', async (req, res) => {
    try {
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const customers = await index_1.prisma.customer.findMany({
            where: { branchId },
            include: {
                orders: { select: { total: true, createdAt: true } },
                _count: { select: { orders: true } },
            },
        });
        const data = customers.map(c => ({
            name: c.name || 'بدون اسم',
            phone: c.phone,
            orderCount: c._count.orders,
            totalSpent: c.orders.reduce((sum, o) => sum + o.total, 0),
            lastOrder: c.orders.length > 0
                ? new Date(Math.max(...c.orders.map(o => o.createdAt.getTime()))).toISOString()
                : null,
        }));
        res.json(data);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
router.get('/areas', async (req, res) => {
    try {
        const { startDate, endDate } = req.query;
        const branchId = getRestaurantId(req);
        if (!branchId)
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        const where = { status: { not: 'CANCELLED' }, type: 'DELIVERY', branchId };
        if (startDate || endDate) {
            where.createdAt = {};
            if (startDate)
                where.createdAt.gte = new Date(startDate);
            if (endDate)
                where.createdAt.lte = new Date(endDate);
        }
        const orders = await index_1.prisma.order.groupBy({
            by: ['areaId'],
            where,
            _sum: { total: true, deliveryFee: true },
            _count: true,
        });
        const areas = await index_1.prisma.area.findMany({
            where: { id: { in: orders.map(o => o.areaId).filter(Boolean) } },
            select: { id: true, name: true, nameAr: true },
        });
        const data = orders.map(o => {
            const area = areas.find(a => a.id === o.areaId);
            return {
                name: area?.name || 'غير محدد',
                nameAr: area?.nameAr || '',
                orderCount: o._count,
                totalSales: o._sum.total || 0,
                deliveryFees: o._sum.deliveryFee || 0,
            };
        });
        res.json(data);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تصدير التقرير' });
    }
});
exports.default = router;
//# sourceMappingURL=reports_export.js.map