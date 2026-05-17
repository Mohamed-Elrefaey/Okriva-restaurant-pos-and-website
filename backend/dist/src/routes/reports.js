"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const client_1 = require("@prisma/client");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
const prisma = new client_1.PrismaClient();
/**
 * GET /api/reports/dashboard - Main dashboard with product analytics
 * Params: startDate, endDate (optional - defaults to last 30 days)
 */
router.get('/dashboard', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate } = req.query;
        const end = endDate ? new Date(endDate) : new Date();
        const start = startDate ? new Date(startDate) : new Date();
        if (!startDate)
            start.setDate(start.getDate() - 30);
        // 1. TOP SELLING PRODUCTS (by quantity)
        const topProductsByQuantity = await prisma.orderItem.groupBy({
            by: ['productId', 'productName'],
            where: {
                order: {
                    branchId,
                    createdAt: { gte: start, lte: end },
                    status: 'COMPLETED',
                },
            },
            _sum: { quantity: true, totalPrice: true },
            orderBy: { _sum: { quantity: 'desc' } },
            take: 10,
        });
        // 2. TOP PRODUCTS BY REVENUE
        const topProductsByRevenue = await prisma.orderItem.groupBy({
            by: ['productId', 'productName'],
            where: {
                order: {
                    branchId,
                    createdAt: { gte: start, lte: end },
                    status: 'COMPLETED',
                },
            },
            _sum: { quantity: true, totalPrice: true },
            orderBy: { _sum: { totalPrice: 'desc' } },
            take: 10,
        });
        // 3. Get product details (images, categories) for top products
        const productIds = [...new Set([
                ...topProductsByQuantity.map(p => p.productId),
                ...topProductsByRevenue.map(p => p.productId),
            ])];
        const productDetails = await prisma.product.findMany({
            where: { id: { in: productIds } },
            include: { category: true, sizes: true },
        });
        const enrichedByQuantity = topProductsByQuantity.map(item => ({
            ...item,
            _sum: {
                quantity: item._sum.quantity || 0,
                totalPrice: item._sum.totalPrice || 0,
            },
            details: productDetails.find(p => p.id === item.productId),
            averagePrice: item._sum.totalPrice && item._sum.quantity
                ? item._sum.totalPrice / item._sum.quantity
                : 0,
        }));
        const enrichedByRevenue = topProductsByRevenue.map(item => ({
            ...item,
            _sum: {
                quantity: item._sum.quantity || 0,
                totalPrice: item._sum.totalPrice || 0,
            },
            details: productDetails.find(p => p.id === item.productId),
            averagePrice: item._sum.totalPrice && item._sum.quantity
                ? item._sum.totalPrice / item._sum.quantity
                : 0,
        }));
        // 4. Category Performance
        const categoryPerformance = await prisma.orderItem.groupBy({
            by: ['productId'],
            where: {
                order: {
                    branchId,
                    createdAt: { gte: start, lte: end },
                    status: 'COMPLETED',
                },
            },
            _sum: { quantity: true, totalPrice: true },
        });
        const productsWithCategories = await prisma.product.findMany({
            where: { id: { in: categoryPerformance.map(c => c.productId) } },
            include: { category: true },
        });
        const categoryMap = new Map();
        for (const perf of categoryPerformance) {
            const product = productsWithCategories.find(p => p.id === perf.productId);
            if (product?.category) {
                const catId = product.category.id;
                if (!categoryMap.has(catId)) {
                    categoryMap.set(catId, {
                        categoryId: catId,
                        categoryName: product.category.nameAr,
                        totalQuantity: 0,
                        totalRevenue: 0,
                    });
                }
                const cat = categoryMap.get(catId);
                cat.totalQuantity += perf._sum.quantity || 0;
                cat.totalRevenue += perf._sum.totalPrice || 0;
            }
        }
        const categoryBreakdown = Array.from(categoryMap.values());
        // 5. Overall Stats
        const stats = await prisma.order.aggregate({
            where: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: 'COMPLETED',
            },
            _count: true,
            _sum: { total: true },
        });
        // 6. Daily sales trend for period
        const dailyTrend = await prisma.$queryRaw `
      SELECT
        date("createdAt") as date,
        COUNT(*) as order_count,
        SUM(total) as revenue
      FROM "Order"
      WHERE "branchId" = ${branchId}
        AND "createdAt" BETWEEN ${start} AND ${end}
        AND "status" = 'COMPLETED'
      GROUP BY date("createdAt")
      ORDER BY date ASC
    `;
        // 7. Low performing products (less than 5 sales)
        const allProductSales = await prisma.orderItem.groupBy({
            by: ['productId', 'productName'],
            where: {
                order: {
                    branchId,
                    createdAt: { gte: start, lte: end },
                    status: 'COMPLETED',
                },
            },
            _sum: { quantity: true },
        });
        const lowPerformers = allProductSales
            .filter(p => (p._sum.quantity || 0) < 5)
            .slice(0, 20);
        res.json({
            period: { start, end },
            stats: {
                totalOrders: stats._count || 0,
                totalRevenue: stats._sum?.total || 0,
                averageOrderValue: stats._count ? (stats._sum?.total || 0) / stats._count : 0,
            },
            topProducts: {
                byQuantity: enrichedByQuantity,
                byRevenue: enrichedByRevenue,
            },
            categoryBreakdown,
            dailyTrend,
            lowPerformers,
        });
    }
    catch (error) {
        console.error('Dashboard report error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/products-analytics - Detailed product analytics
 * Params: startDate, endDate, categoryId, sortBy
 */
router.get('/products-analytics', auth_1.requireAdmin, async (req, res) => {
    try {
        const branchId = req.user?.branchId;
        const { startDate, endDate, categoryId, sortBy = 'quantity' } = req.query;
        const end = endDate ? new Date(endDate) : new Date();
        const start = startDate ? new Date(startDate) : new Date();
        if (!startDate)
            start.setDate(start.getDate() - 30);
        const whereCondition = {
            order: {
                branchId,
                createdAt: { gte: start, lte: end },
                status: 'COMPLETED',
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
            where: { id: { in: productSales.map(p => p.productId) } },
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
        res.json({
            products: enriched,
            total: enriched.length,
            period: { start, end },
        });
    }
    catch (error) {
        console.error('Products analytics error:', error);
        res.status(500).json({ error: error.message });
    }
});
/**
 * GET /api/reports/export/:type - Export product analytics to CSV/Excel
 * Params: startDate, endDate, format (csv|xlsx)
 */
router.get('/export/:type', auth_1.requireAdmin, async (req, res) => {
    try {
        const { type } = req.params;
        const branchId = req.user?.branchId;
        const { startDate, endDate, format = 'csv' } = req.query;
        const end = endDate ? new Date(endDate) : new Date();
        const start = startDate ? new Date(startDate) : new Date();
        if (!startDate)
            start.setDate(start.getDate() - 30);
        let data = [];
        let filename = '';
        if (type === 'top-products') {
            const topProducts = await prisma.orderItem.groupBy({
                by: ['productId', 'productName'],
                where: {
                    order: {
                        branchId,
                        createdAt: { gte: start, lte: end },
                        status: 'COMPLETED',
                    },
                },
                _sum: { quantity: true, totalPrice: true },
                orderBy: { _sum: { quantity: 'desc' } },
            });
            const productDetails = await prisma.product.findMany({
                where: { id: { in: topProducts.map(p => p.productId) } },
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
            filename = `top_products_${start.toISOString().split('T')[0]}_to_${end.toISOString().split('T')[0]}`;
        }
        if (type === 'category-breakdown') {
            const categorySales = await prisma.orderItem.groupBy({
                by: ['productId'],
                where: {
                    order: {
                        branchId,
                        createdAt: { gte: start, lte: end },
                        status: 'COMPLETED',
                    },
                },
                _sum: { quantity: true, totalPrice: true },
            });
            const products = await prisma.product.findMany({
                where: { id: { in: categorySales.map(c => c.productId) } },
                include: { category: true },
            });
            const categoryMap = new Map();
            for (const sale of categorySales) {
                const product = products.find(p => p.id === sale.productId);
                if (product?.category) {
                    const catName = product.category.nameAr;
                    if (!categoryMap.has(catName)) {
                        categoryMap.set(catName, { category: catName, quantity: 0, revenue: 0 });
                    }
                    const cat = categoryMap.get(catName);
                    cat.quantity += sale._sum.quantity || 0;
                    cat.revenue += sale._sum.totalPrice || 0;
                }
            }
            data = Array.from(categoryMap.values());
            filename = `category_breakdown_${start.toISOString().split('T')[0]}`;
        }
        if (!data.length) {
            return res.status(400).json({ error: 'Invalid export type or no data' });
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
            res.send('\uFEFF' + csvRows.join('\n'));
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