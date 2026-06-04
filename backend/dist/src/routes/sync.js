"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const auth_1 = require("../middleware/auth");
const apiKeyAuth_1 = require("../middleware/apiKeyAuth");
/**
 * Flexible device auth — accepts a branch API key OR a logged-in device JWT.
 * Branch devices push buffer data using whichever credential they hold.
 */
function deviceAuth(req, res, next) {
    const authHeader = req.headers.authorization ?? '';
    const apiKeyHeader = req.headers['x-api-key'];
    if (apiKeyHeader || authHeader.toLowerCase().startsWith('apikey ')) {
        return apiKeyAuth_1.requireApiKey(req, res, next);
    }
    return auth_1.requireAuth(req, res, next);
}
const index_1 = require("../index");
const syncBufferService_1 = require("../services/syncBufferService");
const router = (0, express_1.Router)();
// ─────────────────────────────────────────────────────────────
// GET /api/sync/initial — full data dump for first-time POS setup
// ─────────────────────────────────────────────────────────────
router.get('/initial', auth_1.requireAuth, async (req, res) => {
    try {
        const branchId = req.branchId;
        const [restaurant, categories, products, extras, areas, customers, drivers, users] = await Promise.all([
            index_1.prisma.branch.findUnique({ where: { id: branchId } }),
            index_1.prisma.category.findMany({ where: { branchId } }),
            index_1.prisma.product.findMany({
                where: { branchId },
                include: { sizes: true, extras: true },
            }),
            index_1.prisma.globalExtra.findMany({ where: { branchId } }),
            index_1.prisma.area.findMany({ where: { branchId } }),
            index_1.prisma.customer.findMany({
                where: { branchId },
                include: { addresses: true },
                orderBy: { lastOrderAt: 'desc' },
                take: 500,
            }),
            index_1.prisma.driver.findMany({ where: { branchId } }),
            index_1.prisma.user.findMany({
                where: { branchId },
                select: {
                    id: true,
                    name: true,
                    username: true,
                    pin: true,
                    role: true,
                    isActive: true,
                    branchId: true,
                    createdAt: true,
                    updatedAt: true,
                },
            }),
        ]);
        res.json({
            restaurant,
            categories,
            products,
            extras,
            areas,
            customers,
            drivers,
            users,
            syncedAt: new Date().toISOString(),
        });
    }
    catch (err) {
        console.error('Initial sync error:', err);
        res.status(500).json({ error: 'خطأ في المزامنة الأولى' });
    }
});
// ─────────────────────────────────────────────────────────────
// GET /api/sync/pull?table=X&after=ISO — changed records since timestamp
// ─────────────────────────────────────────────────────────────
router.get('/pull', auth_1.requireAuth, async (req, res) => {
    try {
        const branchId = req.branchId;
        const table = req.query.table;
        const after = req.query.after;
        if (!table) {
            return res.status(400).json({ error: 'table مطلوب' });
        }
        const since = after ? new Date(after) : new Date(0);
        const records = await pullTable(branchId, table, since);
        // Update server-side sync metadata
        await index_1.prisma.syncMetadata.upsert({
            where: { branchId_entity: { branchId, entity: table } },
            update: { lastSyncAt: new Date() },
            create: { branchId, entity: table },
        });
        res.json({ records, syncedAt: new Date().toISOString() });
    }
    catch (err) {
        console.error('Pull sync error:', err);
        res.status(500).json({ error: 'خطأ في جلب التحديثات' });
    }
});
// ─────────────────────────────────────────────────────────────
// POST /api/sync/push — accept local POS changes (JWT auth, existing pattern)
// Body: { table: string, records: SyncRecord[] }
// ─────────────────────────────────────────────────────────────
router.post('/push', auth_1.requireAuth, async (req, res) => {
    try {
        const branchId = req.branchId;
        const { table, records } = req.body;
        if (!table || !Array.isArray(records)) {
            return res.status(400).json({ error: 'table و records مطلوبان' });
        }
        const results = await Promise.all(records.map(record => pushRecord(branchId, table, record).catch(err => ({
            local_id: record.local_id,
            server_id: record.server_id,
            status: 'error',
            error: err.message,
        }))));
        res.json({ success: true, results });
    }
    catch (err) {
        console.error('Push sync error:', err);
        res.status(500).json({ error: 'خطأ في رفع التحديثات' });
    }
});
// ─────────────────────────────────────────────────────────────
// Pull helpers
// ─────────────────────────────────────────────────────────────
async function pullTable(branchId, table, since) {
    switch (table) {
        case 'products':
            return index_1.prisma.product.findMany({
                where: { branchId, updatedAt: { gt: since } },
                include: { sizes: true, extras: true },
            });
        case 'categories':
            return index_1.prisma.category.findMany({
                where: { branchId, updatedAt: { gt: since } },
            });
        case 'orders':
            return index_1.prisma.order.findMany({
                where: { branchId, updatedAt: { gt: since } },
                include: { items: { include: { extras: true } } },
                orderBy: { updatedAt: 'desc' },
                take: 200,
            });
        case 'customers':
            return index_1.prisma.customer.findMany({
                where: { branchId, updatedAt: { gt: since } },
                include: { addresses: true },
                take: 500,
            });
        case 'areas':
            return index_1.prisma.area.findMany({
                where: { branchId, updatedAt: { gt: since } },
            });
        case 'drivers':
            return index_1.prisma.driver.findMany({
                where: { branchId, updatedAt: { gt: since } },
            });
        case 'global_extras':
            return index_1.prisma.globalExtra.findMany({
                where: { branchId, updatedAt: { gt: since } },
            });
        case 'users':
            return index_1.prisma.user.findMany({
                where: { branchId, updatedAt: { gt: since } },
                select: {
                    id: true,
                    name: true,
                    username: true,
                    pin: true,
                    role: true,
                    isActive: true,
                    branchId: true,
                    updatedAt: true,
                    version: true,
                },
            });
        default:
            return [];
    }
}
// ─────────────────────────────────────────────────────────────
// Push helpers
// ─────────────────────────────────────────────────────────────
async function pushRecord(branchId, table, record) {
    if (table === 'orders') {
        return pushOrder(branchId, record);
    }
    // Other tables are admin-managed; POS only reads them
    return { local_id: record.local_id, server_id: record.server_id, status: 'skipped' };
}
async function pushOrder(branchId, record) {
    const { local_id, server_id, data, sync_action } = record;
    // ── INSERT ──────────────────────────────────────
    if (sync_action === 'INSERT') {
        // Idempotency: check if already synced by offlineId
        const existing = await index_1.prisma.order.findFirst({
            where: { offlineId: local_id, branchId },
        });
        if (existing) {
            return {
                local_id,
                server_id: existing.id,
                status: 'duplicate',
                orderNumber: existing.orderNumber,
            };
        }
        // Find or create customer
        let customer = await index_1.prisma.customer.findFirst({
            where: { branchId, phone: data.customerPhone },
        });
        if (!customer) {
            customer = await index_1.prisma.customer.create({
                data: {
                    phone: data.customerPhone,
                    name: data.customerName || null,
                    branchId,
                },
            });
        }
        const ts = Date.now().toString().slice(-6);
        const datePart = new Date().toISOString().slice(0, 10).replace(/-/g, '');
        const orderNumber = `ORD-${datePart}-${ts}`;
        const order = await index_1.prisma.order.create({
            data: {
                orderNumber,
                branchId,
                offlineId: local_id,
                customerId: customer.id,
                customerPhone: data.customerPhone,
                customerName: data.customerName || customer.name,
                type: data.type,
                status: data.status || 'NEW',
                areaId: data.areaId || null,
                deliveryAddress: data.deliveryAddress || null,
                deliveryFee: Number(data.deliveryFee) || 0,
                subtotal: Number(data.subtotal) || 0,
                total: Number(data.total) || 0,
                notes: data.notes || null,
                source: data.source || 'POS',
                isPaid: Boolean(data.isPaid),
                paymentMethod: data.paymentMethod || null,
                tableNumber: data.tableNumber || null,
                cashierName: data.cashierName || null,
                createdById: data.createdById || null,
                items: data.items?.length
                    ? {
                        create: data.items.map((item) => ({
                            productId: item.productId,
                            productName: item.productName,
                            sizeId: item.sizeId || null,
                            sizeName: item.sizeName || null,
                            sizePrice: Number(item.sizePrice) || 0,
                            quantity: Number(item.quantity) || 1,
                            unitPrice: Number(item.unitPrice) || 0,
                            totalPrice: Number(item.totalPrice) || 0,
                            notes: item.notes || null,
                            extras: item.extras?.length
                                ? {
                                    create: item.extras.map((e) => ({
                                        extraId: e.extraId,
                                        extraName: e.extraName,
                                        quantity: Number(e.quantity) || 1,
                                        unitPrice: Number(e.unitPrice) || 0,
                                        totalPrice: Number(e.totalPrice) || 0,
                                    })),
                                }
                                : undefined,
                        })),
                    }
                    : undefined,
            },
        });
        // Create print jobs
        const printJobs = [];
        if (data.type === 'DELIVERY') {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 }, { orderId: order.id, type: 'DELIVERY', copies: 1 });
        }
        else {
            printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
        }
        if (printJobs.length > 0) {
            await index_1.prisma.orderPrint.createMany({ data: printJobs });
        }
        return { local_id, server_id: order.id, status: 'created', orderNumber: order.orderNumber };
    }
    // ── DELETE ──────────────────────────────────────
    if (sync_action === 'DELETE') {
        // Find by offlineId (local_id) — works for both synced and unsynced orders.
        const order = await index_1.prisma.order.findFirst({
            where: { offlineId: local_id, branchId },
            select: { id: true },
        });
        if (!order) {
            // Already deleted or never created on server — idempotent success.
            return { local_id, status: 'not_found' };
        }
        // Hard-delete using Prisma cascade (items, extras handled by onDelete).
        await index_1.prisma.order.delete({ where: { id: order.id } });
        return { local_id, server_id: order.id, status: 'deleted' };
    }
    // ── UPDATE ──────────────────────────────────────
    if (sync_action === 'UPDATE' && server_id) {
        const serverOrder = await index_1.prisma.order.findUnique({ where: { id: server_id } });
        if (!serverOrder) {
            return { local_id, server_id, status: 'not_found' };
        }
        const localModified = record.last_modified ? new Date(record.last_modified) : null;
        const serverModified = serverOrder.updatedAt;
        // Local wins only if its timestamp is strictly newer
        if (localModified && localModified > serverModified) {
            const updated = await index_1.prisma.order.update({
                where: { id: server_id },
                data: {
                    status: data.status ?? serverOrder.status,
                    isPaid: data.isPaid ?? serverOrder.isPaid,
                    paymentMethod: data.paymentMethod ?? serverOrder.paymentMethod,
                    notes: data.notes ?? serverOrder.notes,
                    version: { increment: 1 },
                },
            });
            return { local_id, server_id, status: 'updated', version: updated.version };
        }
        // Server is newer — return server state so POS can update locally
        return {
            local_id,
            server_id,
            status: 'server_wins',
            serverData: {
                status: serverOrder.status,
                isPaid: serverOrder.isPaid,
                version: serverOrder.version,
                updatedAt: serverOrder.updatedAt.toISOString(),
            },
        };
    }
    return { local_id, server_id, status: 'unknown_action' };
}
// ─────────────────────────────────────────────────────────────────────────────
// BUFFER SYNC — new branch→admin relay system
// ─────────────────────────────────────────────────────────────────────────────
/**
 * POST /api/sync/buffer
 * Branch device pushes operational data (orders, shifts, expenses, customers).
 * Accepts a branch API key (X-Api-Key) OR a logged-in device JWT.
 *
 * Body:
 *   {
 *     dataType: 'orders' | 'shifts' | 'expenses' | 'customers' | 'mixed',
 *     payload: { orders?: [], shifts?: [], expenses?: [], customers?: [] }
 *   }
 */
router.post('/buffer', deviceAuth, async (req, res) => {
    try {
        const branchId = req.branchId;
        const restaurantId = req.restaurantId;
        const { dataType = 'mixed', payload } = req.body;
        if (!payload || typeof payload !== 'object') {
            return res.status(400).json({ error: 'payload مطلوب' });
        }
        const result = await (0, syncBufferService_1.receiveBranchData)(branchId, restaurantId, dataType, payload);
        res.json({
            success: true,
            branchId,
            buffered: result.buffered,
            message: result.buffered
                ? 'البيانات محفوظة في الـ buffer — ستُسلَّم للأدمن عند اتصاله'
                : 'البيانات أُرسلت مباشرةً للأدمن عبر WebSocket',
        });
    }
    catch (err) {
        console.error('Buffer push error:', err);
        res.status(500).json({ error: 'خطأ في رفع البيانات للـ buffer' });
    }
});
/**
 * GET /api/sync/buffer
 * Admin pulls all pending (undelivered) buffered items.
 * Requires JWT admin authentication.
 * Also marks items as delivered so they can be cleared after confirmation.
 */
router.get('/buffer', auth_1.requireAdmin, async (req, res) => {
    try {
        const restaurantId = req.restaurantId;
        // Find all branches in this restaurant
        const branches = await index_1.prisma.branch.findMany({
            where: { restaurantId },
            select: { id: true },
        });
        const branchIds = branches.map((b) => b.id);
        const buffered = await index_1.prisma.syncBuffer.findMany({
            where: { branchId: { in: branchIds }, deliveredAt: null },
            orderBy: { createdAt: 'asc' },
        });
        if (buffered.length === 0) {
            return res.json({ items: [], count: 0 });
        }
        const items = buffered.map((row) => ({
            id: row.id,
            branchId: row.branchId,
            dataType: row.dataType,
            payload: (() => { try {
                return JSON.parse(row.payload);
            }
            catch {
                return {};
            } })(),
            createdAt: row.createdAt,
        }));
        // Mark as delivered
        await index_1.prisma.syncBuffer.updateMany({
            where: { id: { in: buffered.map((b) => b.id) } },
            data: { deliveredAt: new Date() },
        });
        res.json({ items, count: items.length });
    }
    catch (err) {
        console.error('Buffer pull error:', err);
        res.status(500).json({ error: 'خطأ في جلب البيانات من الـ buffer' });
    }
});
/**
 * DELETE /api/sync/buffer
 * Admin confirms receipt of specific items → delete them permanently.
 * Body: { ids: string[] }
 */
router.delete('/buffer', auth_1.requireAdmin, async (req, res) => {
    try {
        const { ids } = req.body;
        if (!Array.isArray(ids) || ids.length === 0) {
            return res.status(400).json({ error: 'ids مطلوبة' });
        }
        const deleted = await (0, syncBufferService_1.clearDeliveredItems)(ids);
        res.json({ success: true, deleted });
    }
    catch (err) {
        console.error('Buffer clear error:', err);
        res.status(500).json({ error: 'خطأ في حذف البيانات من الـ buffer' });
    }
});
/**
 * GET /api/sync/buffer/status
 * Returns online/offline status and pending item count per branch.
 * Admin only.
 */
router.get('/buffer/status', auth_1.requireAdmin, async (req, res) => {
    try {
        const restaurantId = req.restaurantId;
        const status = await (0, syncBufferService_1.getBufferStatus)(restaurantId);
        res.json({ status });
    }
    catch (err) {
        console.error('Buffer status error:', err);
        res.status(500).json({ error: 'خطأ في جلب حالة الـ buffer' });
    }
});
/**
 * GET /api/sync/buffer/pending
 * Returns total pending (undelivered) item count for the restaurant.
 * Admin only.
 */
router.get('/buffer/pending', auth_1.requireAdmin, async (req, res) => {
    try {
        const restaurantId = req.restaurantId;
        const count = await (0, syncBufferService_1.getPendingCount)(restaurantId);
        res.json({ pendingCount: count });
    }
    catch (err) {
        console.error('Buffer pending error:', err);
        res.status(500).json({ error: 'خطأ في جلب عدد العناصر المعلقة' });
    }
});
exports.default = router;
//# sourceMappingURL=sync.js.map