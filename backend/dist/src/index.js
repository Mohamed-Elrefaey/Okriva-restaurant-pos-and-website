"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.socketIO = exports.prisma = void 0;
const express_1 = __importDefault(require("express"));
const http_1 = require("http");
const socket_io_1 = require("socket.io");
const cors_1 = __importDefault(require("cors"));
const dotenv_1 = __importDefault(require("dotenv"));
const client_1 = require("@prisma/client");
const path_1 = __importDefault(require("path"));
const customerService_1 = require("./services/customerService");
const serialNumberService_1 = require("./services/serialNumberService");
dotenv_1.default.config();
// ── CORS origin list ────────────────────────────────────────────────────────
// Set CORS_ORIGIN in .env to a comma-separated list of allowed origins.
// Example: CORS_ORIGIN=https://myrestaurant.com,http://localhost:3000
// Leave unset to default to localhost only (NOT wildcard).
const _rawCorsOrigin = process.env.CORS_ORIGIN || 'http://localhost:3000,http://localhost:5000';
const _allowedOrigins = _rawCorsOrigin.split(',').map((o) => o.trim()).filter(Boolean);
const _corsOriginFn = (origin, callback) => {
    // Allow requests with no origin (desktop apps, Postman, same-origin)
    if (!origin)
        return callback(null, true);
    // Wildcard bypass
    if (_allowedOrigins.includes('*'))
        return callback(null, true);
    // Explicit match
    if (_allowedOrigins.includes(origin))
        return callback(null, true);
    // Allow any localhost port — covers Flutter dev server's random port assignment
    if (/^https?:\/\/localhost(:\d+)?$/.test(origin))
        return callback(null, true);
    callback(new Error(`CORS: origin ${origin} not allowed`));
};
if (_allowedOrigins.includes('*')) {
    console.warn('⚠️  CORS_ORIGIN is set to wildcard (*). Restrict to specific origins before production deployment.');
}
else {
    console.log(`✅ CORS_ORIGIN restricted to: ${_rawCorsOrigin}`);
}
const app = (0, express_1.default)();
const httpServer = (0, http_1.createServer)(app);
const io = new socket_io_1.Server(httpServer, {
    cors: {
        origin: _allowedOrigins.includes('*') ? true : _allowedOrigins,
        methods: ['GET', 'POST'],
        credentials: true,
    },
});
exports.prisma = new client_1.PrismaClient();
exports.socketIO = io;
// ── CORS (restricted) ───────────────────────────────────────────────────────
app.use((0, cors_1.default)({
    origin: _corsOriginFn,
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'X-Restaurant-ID', 'X-Restaurant-Slug', 'X-Branch-ID'],
}));
// ── Login rate limiter (in-memory, resets on restart) ──────────────────────
const _loginAttempts = new Map();
const _RATE_LIMIT_MAX = 10;
const _RATE_LIMIT_WINDOW_MS = 15 * 60 * 1000; // 15 minutes
function loginRateLimiter(req, res, next) {
    const ip = req.headers['x-forwarded-for']?.split(',')[0].trim() ||
        req.socket?.remoteAddress ||
        'unknown';
    const now = Date.now();
    const record = _loginAttempts.get(ip);
    if (!record || now > record.resetAt) {
        _loginAttempts.set(ip, { count: 1, resetAt: now + _RATE_LIMIT_WINDOW_MS });
        return next();
    }
    if (record.count >= _RATE_LIMIT_MAX) {
        const retryAfter = Math.ceil((record.resetAt - now) / 1000);
        res.setHeader('Retry-After', String(retryAfter));
        res.status(429).json({
            success: false,
            code: 'RATE_LIMITED',
            message: 'محاولات كثيرة. الرجاء المحاولة مجدداً بعد 15 دقيقة.',
            retryAfterSeconds: retryAfter,
        });
        return;
    }
    record.count++;
    next();
}
// ── Global API rate limiter (200 req/min per IP) ───────────────────────────
const _globalRateLimits = new Map();
const _GLOBAL_RATE_MAX = 200;
const _GLOBAL_RATE_WINDOW_MS = 60 * 1000; // 1 minute
function globalRateLimiter(req, res, next) {
    const ip = req.headers['x-forwarded-for']?.split(',')[0].trim() ||
        req.socket?.remoteAddress ||
        'unknown';
    const now = Date.now();
    const record = _globalRateLimits.get(ip);
    if (!record || now > record.resetAt) {
        _globalRateLimits.set(ip, { count: 1, resetAt: now + _GLOBAL_RATE_WINDOW_MS });
        return next();
    }
    if (record.count >= _GLOBAL_RATE_MAX) {
        const retryAfter = Math.ceil((record.resetAt - now) / 1000);
        res.setHeader('Retry-After', String(retryAfter));
        return res.status(429).json({
            success: false,
            code: 'RATE_LIMITED',
            message: 'طلبات كثيرة جداً. الرجاء المحاولة لاحقاً.',
            retryAfterSeconds: retryAfter,
        });
    }
    record.count++;
    next();
}
app.use('/api', globalRateLimiter);
app.use(express_1.default.json({ limit: '10mb' }));
app.use(express_1.default.urlencoded({ limit: '10mb', extended: true }));
// Middleware to extract restaurantId/slug from headers (for unauthenticated requests)
app.use((req, res, next) => {
    const headerRid = req.headers['x-restaurant-id'];
    if (headerRid && !req.restaurantId) {
        req.restaurantId = headerRid;
    }
    const headerSlug = req.headers['x-restaurant-slug'];
    if (headerSlug && !req.restaurantSlug) {
        req.restaurantSlug = headerSlug;
    }
    next();
});
// Middleware to extract restaurant slug from URL subpath
app.use('/:slug', (req, res, next) => {
    const slug = req.params.slug;
    const skipSlugs = ['api', 'admin', 'pos', 'customer', 'favicon.ico'];
    if (skipSlugs.includes(slug) || slug.startsWith('_')) {
        return next();
    }
    req.restaurantSlug = slug;
    next();
});
// Developer Dashboard
const devDashboardRoutes = require('./routes/dev_dashboard').default;
app.use('/', devDashboardRoutes);
// System health check
const rootRoutes = require('./routes/root').default;
app.use('/', rootRoutes);
// Developer API routes (no auth required - local only)
const devRoutes = require('./routes/dev').default;
app.use('/api/dev', devRoutes);
// Public routes (no auth required)
const authRoutes = require('./routes/auth').default;
const productRoutes = require('./routes/products').default;
const categoryRoutes = require('./routes/categories').default;
const areaRoutes = require('./routes/areas').default;
const globalExtraRoutes = require('./routes/global_extras').default;
const restaurantRoutes = require('./routes/restaurant').default;
app.use('/api/auth/login', loginRateLimiter);
app.use('/api/auth', authRoutes);
app.use('/api/products', productRoutes);
app.use('/api/categories', categoryRoutes);
app.use('/api/areas', areaRoutes);
app.use('/api/global-extras', globalExtraRoutes);
app.use('/api/restaurant', restaurantRoutes);
// Restaurant settings (admin-only, scoped to the admin's restaurant)
const restaurantsRoutes = require('./routes/restaurants').default;
app.use('/api/restaurants', restaurantsRoutes);
// Public endpoint - get active restaurants (for login screen dropdown)
app.get('/api/restaurants/active', async (req, res) => {
    try {
        const restaurants = await exports.prisma.restaurant.findMany({
            where: { isActive: true },
            select: { id: true, name: true, nameAr: true, slug: true, isActive: true, _count: { select: { branches: true } } },
        });
        const result = restaurants.map((r) => ({
            id: r.id,
            name: r.name,
            nameAr: r.nameAr,
            slug: r.slug,
            isActive: r.isActive,
            branchCount: r._count.branches,
        }));
        res.json(result);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب المطاعم' });
    }
});
// Public endpoint - get branches for a restaurant (for login screen branch dropdown)
app.get('/api/dev/restaurants/:slug/branches', async (req, res) => {
    try {
        const restaurant = await exports.prisma.restaurant.findUnique({ where: { slug: req.params.slug } });
        if (!restaurant)
            return res.status(404).json({ error: 'المطعم غير موجود' });
        const branches = await exports.prisma.branch.findMany({
            where: { restaurantId: restaurant.id, isActive: true },
            select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
            orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
        });
        res.json(branches);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الفروع' });
    }
});
// Public endpoint - get branch by slug
app.get('/api/restaurants/by-slug/:slug', async (req, res) => {
    try {
        const { slug } = req.params;
        const branch = await exports.prisma.branch.findUnique({
            where: { slug },
            select: { id: true, name: true, nameAr: true, slug: true, isActive: true, acceptingWebOrders: true, logoUrl: true },
        });
        if (!branch)
            return res.status(404).json({ error: 'الفرع غير موجود' });
        res.json(branch);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب بيانات الفرع' });
    }
});
// Public web orders endpoint (no auth)
const webOrderRoutes = require('./routes/web_orders').default;
app.use('/api/web-orders', webOrderRoutes);
// Public customer endpoints (no auth) — branch/area info for web ordering
const customerBranchRoutes = require('./routes/customer/branches').default;
app.use('/api/customer/branches', customerBranchRoutes);
// Restaurant info + all areas (no auth)
const customerRestaurantRoutes = require('./routes/customer/restaurant').default;
app.use('/api/customer', customerRestaurantRoutes);
// Unified menu, availability check, branch lookup (no auth)
const customerUnifiedMenuRoutes = require('./routes/customer/unified-menu').default;
const customerCheckAvailabilityRoutes = require('./routes/customer/check-availability').default;
const customerBranchByAreaRoutes = require('./routes/customer/branch-by-area').default;
app.use('/api/customer', customerUnifiedMenuRoutes);
app.use('/api/customer', customerCheckAvailabilityRoutes);
app.use('/api/customer', customerBranchByAreaRoutes);
// Public orders endpoint - get orders by customer phone (no auth)
app.get('/api/orders/customer/:phone', async (req, res) => {
    try {
        const { phone } = req.params;
        const branchSlug = req.query.restaurantSlug || req.query.branchSlug || req.branchSlug;
        let branchId = req.branchId;
        if (!branchId && branchSlug) {
            const branch = await exports.prisma.branch.findUnique({ where: { slug: branchSlug } });
            if (branch)
                branchId = branch.id;
        }
        const where = { customerPhone: phone };
        if (branchId)
            where.branchId = branchId;
        const orders = await exports.prisma.order.findMany({
            where,
            include: { items: { include: { extras: true, size: true } } },
            orderBy: { createdAt: 'desc' },
            take: 20,
        });
        res.json({ orders });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الطلبات' });
    }
});
// Public web order endpoint - creates order with customer auto-registration
app.post('/api/orders/web', async (req, res) => {
    try {
        const { restaurantSlug, branchSlug, customerPhone, customerName, type, areaId, deliveryAddress, deliveryFee, subtotal, total, notes, items, } = req.body;
        if (!customerPhone)
            return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
        // Resolve branch
        const slugVal = branchSlug || restaurantSlug || req.branchSlug;
        let branchId = req.branchId;
        if (!branchId && slugVal) {
            const branch = await exports.prisma.branch.findUnique({ where: { slug: slugVal } });
            if (branch)
                branchId = branch.id;
        }
        if (!branchId)
            return res.status(400).json({ error: 'الفرع غير موجود' });
        // Check if POS is connected
        const posStatus = await exports.prisma.branchStatus.findUnique({ where: { branchId } });
        if (!posStatus?.isPosConnected) {
            return res.status(503).json({ error: 'الخدمة غير متاحة حالياً. نظام البيع غير متصل.', code: 'POS_OFFLINE', canOrder: false });
        }
        const { customer, isNew } = await (0, customerService_1.findOrCreateCustomer)({
            phone: customerPhone,
            name: customerName,
            restaurantId: branchId, // customerService uses restaurantId param = branchId in new schema
            orderTotal: total || 0,
            address: type === 'DELIVERY' && deliveryAddress && areaId ? { areaId, street: deliveryAddress } : undefined,
        });
        const serial = await (0, serialNumberService_1.getNextSerialNumber)(branchId);
        const orderNumber = `ORD-${serial.formattedSerial}`;
        const orderType = type || 'DELIVERY';
        const delivery = deliveryFee || 0;
        const order = await exports.prisma.order.create({
            data: {
                orderNumber, serialNumber: serial.serialNumber, simpleOrderNumber: serial.simpleOrderNumber,
                cashierName: null, type: orderType, status: 'NEW', branchId,
                customerId: customer.id, customerPhone, customerName: customerName || customer.name,
                areaId: areaId || null, deliveryAddress, deliveryFee: delivery,
                subtotal: subtotal || 0, total: total || 0, notes, source: 'WEB', paymentMethod: 'cash', isPaid: false,
                items: items ? {
                    create: items.map((item) => ({
                        productId: item.productId, productName: item.productName,
                        sizeId: item.sizeId, sizeName: item.sizeName,
                        sizePrice: item.sizePrice || item.unitPrice || 0,
                        quantity: item.quantity || 1, unitPrice: item.unitPrice || 0,
                        totalPrice: (item.unitPrice || 0) * (item.quantity || 1),
                        extras: item.extras ? {
                            create: item.extras.map((extra) => ({
                                extraId: extra.extraId, extraName: extra.extraName,
                                quantity: extra.quantity || 1, unitPrice: extra.unitPrice || 0,
                                totalPrice: (extra.unitPrice || 0) * (extra.quantity || 1),
                            })),
                        } : undefined,
                    })),
                } : undefined,
            },
            include: { customer: true, items: { include: { extras: true, size: true } }, area: true },
        });
        const printJobs = orderType === 'DELIVERY'
            ? [{ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'DELIVERY', copies: 1 }]
            : [{ orderId: order.id, type: 'KITCHEN', copies: 1 }];
        await exports.prisma.orderPrint.createMany({ data: printJobs });
        emitToPOSRestaurant(branchId, 'order:push', { type: 'NEW_ORDER', order, timestamp: new Date().toISOString() });
        emitToAdminRestaurant(branchId, 'order:new', { order, source: 'WEB', timestamp: new Date().toISOString() });
        const customerEvent = isNew ? 'customer:new' : 'customer:updated';
        emitToPOSRestaurant(branchId, customerEvent, { customer, branchId });
        emitToAdminRestaurant(branchId, customerEvent, { customer, branchId });
        res.status(201).json(order);
    }
    catch (error) {
        console.error('Web order error:', error);
        res.status(500).json({ error: 'خطأ في إنشاء الطلب' });
    }
});
// Any authenticated user
const { requireAuth, requireAdmin } = require('./middleware/auth');
const customerRoutes = require('./routes/customers').default;
const orderRoutes = require('./routes/orders').default;
const printerRoutes = require('./routes/printers').default;
const offlineRoutes = require('./routes/offline').default;
const driverRoutes = require('./routes/drivers').default;
app.use('/api/customers', requireAuth, customerRoutes);
app.use('/api/orders', requireAuth, orderRoutes);
app.use('/api/printers', requireAuth, printerRoutes);
app.use('/api/offline', requireAuth, offlineRoutes);
app.use('/api/drivers', requireAuth, driverRoutes);
// Sync endpoints — auth handled per-route (JWT for pull/status, API key for push).
// Do NOT apply requireAuth globally here to allow branch API key auth on /buffer.
const syncRoutes = require('./routes/sync').default;
app.use('/api/sync', syncRoutes);
// Branch management (admin only)
const branchRoutes = require('./routes/branches').default;
app.use('/api/branches', branchRoutes);
// Branch-scoped CRUD routes (admin only, branchId validated server-side)
const branchProductRoutes = require('./routes/branches/products').default;
const branchCategoryRoutes = require('./routes/branches/categories').default;
const branchExtrasRoutes = require('./routes/branches/extras').default;
const branchCustomerRoutes = require('./routes/branches/customers').default;
const branchDriverRoutes = require('./routes/branches/drivers').default;
const branchAreaRoutes = require('./routes/branches/areas').default;
app.use('/api/branches/:branchId/products', branchProductRoutes);
app.use('/api/branches/:branchId/categories', branchCategoryRoutes);
app.use('/api/branches/:branchId/extras', branchExtrasRoutes);
app.use('/api/branches/:branchId/customers', branchCustomerRoutes);
app.use('/api/branches/:branchId/drivers', branchDriverRoutes);
app.use('/api/branches/:branchId/areas', branchAreaRoutes);
// Admin only
const userRoutes = require('./routes/users').default;
const sessionRoutes = require('./routes/sessions').default;
const reportRoutes = require('./routes/reports').default;
const reportExportRoutes = require('./routes/reports_export').default;
const categoryUploadRoutes = require('./routes/categories-upload').default;
const productUploadRoutes = require('./routes/products-upload').default;
app.use('/api/users', requireAdmin, userRoutes);
app.use('/api/sessions', requireAdmin, sessionRoutes);
app.use('/api/reports', requireAdmin, reportRoutes);
app.use('/api/reports/export', requireAdmin, reportExportRoutes);
app.use('/api/categories', categoryUploadRoutes);
app.use('/api/products', productUploadRoutes);
// Serve customer web build (Flutter app)
const customerWebPath = path_1.default.join(__dirname, '../../customer_web/build/web');
app.use(express_1.default.static(customerWebPath));
// Catch-all: serve customer web index.html for client-side routing (non-API GET paths)
app.get('*', (req, res, next) => {
    if (req.path.startsWith('/api/')) {
        return next();
    }
    res.sendFile(path_1.default.join(customerWebPath, 'index.html'));
});
// Error handler
app.use((err, req, res, next) => {
    console.error(err.stack);
    res.status(500).json({ error: 'Internal server error', message: err.message });
});
// Setup socket after routes
const { setupSocket, emitToPOS, emitToPOSRestaurant, emitToAdminRestaurant, emitToCustomer } = require('./socket');
setupSocket(io);
app.set('io', io);
// Public cancel order endpoint (customer cancels their own order - no auth required)
app.post('/api/orders/:id/cancel', async (req, res) => {
    try {
        const { id } = req.params;
        const { reason } = req.body;
        console.log(`🚫 Cancel order request received for order: ${id}`);
        const order = await exports.prisma.order.findUnique({ where: { id } });
        if (!order) {
            console.log(`❌ Order ${id} not found`);
            return res.status(404).json({ error: 'Order not found' });
        }
        if (order.status !== 'NEW' && order.status !== 'PENDING') {
            console.log(`❌ Order ${order.orderNumber} status is ${order.status}, cannot cancel`);
            return res.status(400).json({
                error: 'Order cannot be cancelled',
                message: 'لا يمكن إلغاء الطلب في هذه المرحلة'
            });
        }
        const cancelledOrder = await exports.prisma.order.update({
            where: { id },
            data: {
                status: 'CANCELLED',
                cancellationReason: reason || 'تم الإلغاء بواسطة العميل',
                cancelledAt: new Date()
            }
        });
        console.log(`✅ Order ${order.orderNumber} cancelled successfully`);
        // Also find and update corresponding WebOrder if it exists
        try {
            const webOrder = await exports.prisma.webOrder.findFirst({ where: { orderNumber: order.orderNumber } });
            if (webOrder) {
                await exports.prisma.webOrder.update({
                    where: { id: webOrder.id },
                    data: { status: 'CANCELLED', rejectionReason: reason || 'تم الإلغاء بواسطة العميل' },
                });
                emitToPOSRestaurant(order.branchId, 'web_order:rejected', {
                    webOrder: { ...webOrder, status: 'CANCELLED' },
                    reason: reason || 'تم الإلغاء بواسطة العميل',
                    timestamp: new Date().toISOString(),
                });
            }
        }
        catch (webErr) {
            console.warn(`⚠️ Could not update WebOrder for order ${order.orderNumber}:`, webErr);
        }
        emitToPOSRestaurant(order.branchId, 'order:cancelled', {
            orderId: id, orderNumber: order.orderNumber,
            reason: reason || 'تم الإلغاء بواسطة العميل', timestamp: new Date().toISOString(),
        });
        emitToPOS('order:cancelled', { orderId: id, orderNumber: order.orderNumber, branchId: order.branchId });
        emitToCustomer(id, 'order:cancelled', { orderId: id, orderNumber: order.orderNumber, message: 'تم إلغاء طلبك بنجاح' });
        console.log(`📡 Emitted order:cancelled to pos_${order.branchId}`);
        res.json({
            success: true,
            message: 'Order cancelled successfully',
            order: cancelledOrder
        });
    }
    catch (error) {
        console.error('Cancel order error:', error);
        res.status(500).json({ error: error.message });
    }
});
const PORT = process.env.PORT || 4000;
httpServer.listen(PORT, async () => {
    console.log(`🚀 QuickServe API running on port ${PORT}`);
    console.log(`🔌 Socket.io ready for real-time events`);
    // Log branch status on startup
    try {
        const branches = await exports.prisma.branch.findMany({ select: { id: true, name: true, slug: true, isMain: true, isActive: true } });
        console.log(`🏬 ${branches.length} branch(es) loaded:`);
        for (const b of branches) {
            console.log(`  ${b.isMain ? '⭐' : '↳'} ${b.name} (${b.slug}) — ${b.isActive ? 'active' : 'inactive'}`);
        }
    }
    catch (e) {
        console.error('Failed to load branches:', e);
    }
});
exports.default = app;
//# sourceMappingURL=index.js.map