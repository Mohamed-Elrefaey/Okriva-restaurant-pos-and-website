"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const client_1 = require("@prisma/client");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
const prisma = new client_1.PrismaClient();
const EXCLUDED_STATUSES = ['CANCELLED', 'REJECTED'];
function parseDateRange(startDate, endDate) {
    const end = endDate ? new Date(endDate) : new Date();
    const start = startDate ? new Date(startDate) : new Date();
    if (!startDate)
        start.setDate(start.getDate() - 30);
    start.setHours(0, 0, 0, 0);
    end.setHours(23, 59, 59, 999);
    return { start, end };
}
/**
 * GET /api/reports/dashboard
 * Returns: summary, ordersByStatus, ordersByType, hourlySales, dailySales
 */
router.get('/dashboard', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const where = {
            branchId,
            createdAt: { gte: start, lte: end },
            status: { notIn: EXCLUDED_STATUSES },
        };
        const [totalAgg, paidAgg] = await Promise.all([
            prisma.order.aggregate({ where, _count: { _all: true }, _sum: { total: true } }),
            prisma.order.aggregate({ where: { ...where, isPaid: true }, _sum: { total: true } }),
        ]);
        const totalRevenue = totalAgg._sum.total ?? 0;
        const totalPaid = paidAgg._sum.total ?? 0;
        const totalOrders = totalAgg._count._all ?? 0;
        const summary = {
            totalOrders,
            totalRevenue,
            totalPaid,
            totalUnpaid: totalRevenue - totalPaid,
            avgOrderValue: totalOrders > 0 ? totalRevenue / totalOrders : 0,
        };
        const statusGroups = await prisma.order.groupBy({
            by: ['status'],
            where,
            _count: { _all: true },
            _sum: { total: true },
        });
        const ordersByStatus = statusGroups.map(s => ({
            status: s.status,
            _count: s._count._all,
            _sum: { total: s._sum.total ?? 0 },
        }));
        const typeGroups = await prisma.order.groupBy({
            by: ['type'],
            where,
            _count: { _all: true },
        });
        const ordersByType = typeGroups.map(t => ({
            type: t.type,
            _count: t._count._all,
        }));
        // SQLite: strftime('%H', ...) extracts 2-digit hour string
        const hourlySalesRaw = await prisma.$queryRaw `
      SELECT
        CAST(strftime('%H', "createdAt") AS INTEGER) as hour,
        COUNT(*) as count,
        COALESCE(SUM(total), 0) as revenue
      FROM "Order"
      WHERE "branchId" = ${branchId}
        AND "createdAt" >= ${start}
        AND "createdAt" <= ${end}
        AND status NOT IN ('CANCELLED', 'REJECTED')
      GROUP BY strftime('%H', "createdAt")
      ORDER BY hour ASC
    `;
        const hourlySales = hourlySalesRaw.map((h) => ({
            hour: `${String(Number(h.hour)).padStart(2, '0')}:00`,
            count: Number(h.count),
            revenue: Number(h.revenue),
        }));
        const dailySalesRaw = await prisma.$queryRaw `
      SELECT
        date("createdAt") as date,
        COUNT(*) as count,
        COALESCE(SUM(total), 0) as revenue
      FROM "Order"
      WHERE "branchId" = ${branchId}
        AND "createdAt" >= ${start}
        AND "createdAt" <= ${end}
        AND status NOT IN ('CANCELLED', 'REJECTED')
      GROUP BY date("createdAt")
      ORDER BY date ASC
    `;
        const dailySales = dailySalesRaw.map((d) => ({
            date: String(d.date),
            count: Number(d.count),
            revenue: Number(d.revenue),
        }));
        res.json({ summary, ordersByStatus, ordersByType, hourlySales, dailySales });
    }
    catch (error) {
        console.error('Dashboard report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/products
 * Returns: [{ productName, _sum: { quantity, totalPrice } }]
 */
router.get('/products', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const products = await prisma.orderItem.groupBy({
            by: ['productName'],
            where: {
                order: {
                    branchId,
                    createdAt: { gte: start, lte: end },
                    status: { notIn: EXCLUDED_STATUSES },
                },
            },
            _sum: { quantity: true, totalPrice: true },
            orderBy: { _sum: { quantity: 'desc' } },
        });
        res.json(products.map(p => ({
            productName: p.productName,
            _sum: {
                quantity: p._sum.quantity ?? 0,
                totalPrice: p._sum.totalPrice ?? 0,
            },
        })));
    }
    catch (error) {
        console.error('Products report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/customers
 * Returns: { customers: [{ name, phone, totalOrders, totalSpent }] }
 */
router.get('/customers', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate, limit } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const take = limit ? parseInt(limit) : 50;
        const groups = await prisma.order.groupBy({
            by: ['customerPhone', 'customerName'],
            where: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: { notIn: EXCLUDED_STATUSES },
            },
            _count: { _all: true },
            _sum: { total: true },
            orderBy: { _sum: { total: 'desc' } },
        });
        const customers = groups.slice(0, take).map(c => ({
            name: c.customerName ?? c.customerPhone,
            phone: c.customerPhone,
            totalOrders: c._count._all,
            totalSpent: c._sum.total ?? 0,
        }));
        res.json({ customers });
    }
    catch (error) {
        console.error('Customers report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/employees
 * Returns: { employees: [{ name, totalOrders, totalRevenue, avgOrderValue }] }
 */
router.get('/employees', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const groups = await prisma.order.groupBy({
            by: ['cashierName'],
            where: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: { notIn: EXCLUDED_STATUSES },
                cashierName: { not: null },
            },
            _count: { _all: true },
            _sum: { total: true },
            orderBy: { _sum: { total: 'desc' } },
        });
        const employees = groups
            .filter(e => e.cashierName)
            .map(e => ({
            name: e.cashierName,
            totalOrders: e._count._all,
            totalRevenue: e._sum.total ?? 0,
            avgOrderValue: e._count._all > 0 ? (e._sum.total ?? 0) / e._count._all : 0,
        }));
        res.json({ employees });
    }
    catch (error) {
        console.error('Employees report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/areas
 * Returns: { areas: [{ name, totalOrders, totalRevenue, totalDeliveryFees }] }
 */
router.get('/areas', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const groups = await prisma.order.groupBy({
            by: ['areaId'],
            where: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: { notIn: EXCLUDED_STATUSES },
                type: 'DELIVERY',
                areaId: { not: null },
            },
            _count: { _all: true },
            _sum: { total: true, deliveryFee: true },
            orderBy: { _sum: { total: 'desc' } },
        });
        const areaIds = groups.map(g => g.areaId).filter(Boolean);
        const areaRecords = await prisma.area.findMany({
            where: { id: { in: areaIds } },
            select: { id: true, nameAr: true },
        });
        const areaNameMap = new Map(areaRecords.map(a => [a.id, a.nameAr]));
        const areas = groups
            .filter(g => g.areaId)
            .map(g => ({
            name: areaNameMap.get(g.areaId) ?? g.areaId ?? 'غير محدد',
            totalOrders: g._count._all,
            totalRevenue: g._sum.total ?? 0,
            totalDeliveryFees: g._sum.deliveryFee ?? 0,
        }));
        res.json({ areas });
    }
    catch (error) {
        console.error('Areas report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/products-analytics - Detailed product analytics (legacy)
 */
router.get('/products-analytics', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate, categoryId, sortBy = 'quantity' } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        const whereCondition = {
            order: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: { notIn: EXCLUDED_STATUSES },
            },
        };
        if (categoryId) {
            whereCondition.product = { categoryId: categoryId };
        }
        const sortField = sortBy === 'revenue' ? 'totalPrice' : 'quantity';
        const productSales = await prisma.orderItem.groupBy({
            by: ['productId', 'productName'],
            where: whereCondition,
            _sum: { quantity: true, totalPrice: true },
            orderBy: { _sum: { [sortField]: 'desc' } },
        });
        const productDetails = await prisma.product.findMany({
            where: { id: { in: productSales.map(p => p.productId).filter(Boolean) } },
            include: { category: true, sizes: true },
        });
        const enriched = productSales.map(item => ({
            productId: item.productId,
            productName: item.productName,
            totalQuantity: item._sum.quantity || 0,
            totalRevenue: item._sum.totalPrice || 0,
            averagePrice: item._sum.quantity ? (item._sum.totalPrice || 0) / item._sum.quantity : 0,
            details: productDetails.find(p => p.id === item.productId),
        }));
        res.json({ products: enriched, total: enriched.length, period: { start, end } });
    }
    catch (error) {
        console.error('Products analytics error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/export/:type - Export to CSV/Excel
 */
router.get('/export/:type', auth_1.requireAdmin, async (req, res) => {
    try {
        const { type } = req.params;
        const branchId = req.user?.branchId;
        const { startDate, endDate, format = 'csv' } = req.query;
        const { start, end } = parseDateRange(startDate, endDate);
        let data = [];
        let filename = '';
        if (type === 'products' || type === 'top-products') {
            const topProducts = await prisma.orderItem.groupBy({
                by: ['productId', 'productName'],
                where: {
                    order: {
                        branchId,
                        createdAt: { gte: start, lte: end },
                        status: { notIn: EXCLUDED_STATUSES },
                    },
                },
                _sum: { quantity: true, totalPrice: true },
                orderBy: { _sum: { quantity: 'desc' } },
            });
            const productDetails = await prisma.product.findMany({
                where: { id: { in: topProducts.map(p => p.productId).filter(Boolean) } },
                include: { category: true },
            });
            data = topProducts.map(p => {
                const details = productDetails.find(d => d.id === p.productId);
                return {
                    'اسم المنتج': p.productName,
                    'القسم': details?.category?.nameAr || '-',
                    'الكمية المباعة': p._sum.quantity || 0,
                    'الإيرادات': p._sum.totalPrice || 0,
                    'متوسط السعر': p._sum.quantity ? ((p._sum.totalPrice || 0) / p._sum.quantity).toFixed(2) : '0',
                };
            });
            filename = `products_${start.toISOString().split('T')[0]}_to_${end.toISOString().split('T')[0]}`;
        }
        else if (type === 'customers') {
            const groups = await prisma.order.groupBy({
                by: ['customerPhone', 'customerName'],
                where: { branchId, createdAt: { gte: start, lte: end }, status: { notIn: EXCLUDED_STATUSES } },
                _count: { _all: true },
                _sum: { total: true },
                orderBy: { _sum: { total: 'desc' } },
            });
            data = groups.map(c => ({
                'الاسم': c.customerName ?? c.customerPhone,
                'الهاتف': c.customerPhone,
                'عدد الطلبات': c._count._all,
                'إجمالي المشتريات': c._sum.total ?? 0,
            }));
            filename = `customers_${start.toISOString().split('T')[0]}`;
        }
        else if (type === 'orders') {
            const orders = await prisma.order.findMany({
                where: { branchId, createdAt: { gte: start, lte: end }, status: { notIn: EXCLUDED_STATUSES } },
                select: { orderNumber: true, type: true, status: true, total: true, isPaid: true, createdAt: true, cashierName: true },
                orderBy: { createdAt: 'desc' },
            });
            data = orders.map(o => ({
                'رقم الطلب': o.orderNumber,
                'النوع': o.type,
                'الحالة': o.status,
                'الإجمالي': o.total,
                'مدفوع': o.isPaid ? 'نعم' : 'لا',
                'الكاشير': o.cashierName ?? '-',
                'التاريخ': o.createdAt.toISOString(),
            }));
            filename = `orders_${start.toISOString().split('T')[0]}`;
        }
        if (!data.length) {
            return res.status(400).json({ error: 'No data for the selected period' });
        }
        if (format === 'csv') {
            const headers = Object.keys(data[0] || {});
            const csvRows = [headers.join(',')];
            for (const row of data) {
                csvRows.push(headers.map(h => {
                    const val = row[h];
                    const str = val != null ? String(val) : '';
                    return str.includes(',') || str.includes('"') ? `"${str.replace(/"/g, '""')}"` : str;
                }).join(','));
            }
            res.setHeader('Content-Type', 'text/csv; charset=utf-8');
            res.setHeader('Content-Disposition', `attachment; filename=${filename}.csv`);
            res.send('﻿' + csvRows.join('\n'));
        }
        else {
            const XLSX = require('xlsx');
            const workbook = XLSX.utils.book_new();
            const worksheet = XLSX.utils.json_to_sheet(data);
            XLSX.utils.book_append_sheet(workbook, worksheet, 'Report');
            const buffer = XLSX.write(workbook, { type: 'buffer', bookType: 'xlsx' });
            res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
            res.setHeader('Content-Disposition', `attachment; filename=${filename}.xlsx`);
            res.send(buffer);
        }
    }
    catch (error) {
        console.error('Export error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=reports.js.map