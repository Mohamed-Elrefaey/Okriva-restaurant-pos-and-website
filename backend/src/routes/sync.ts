import { Router } from 'express';
import { AuthRequest, requireAuth, requireAdmin } from '../middleware/auth';
import { requireApiKey, ApiKeyRequest } from '../middleware/apiKeyAuth';

/**
 * Flexible device auth — accepts a branch API key OR a logged-in device JWT.
 * Branch devices push buffer data using whichever credential they hold.
 */
function deviceAuth(req: any, res: any, next: any): void {
  const authHeader = (req.headers.authorization as string | undefined) ?? '';
  const apiKeyHeader = req.headers['x-api-key'] as string | undefined;
  if (apiKeyHeader || authHeader.toLowerCase().startsWith('apikey ')) {
    return (requireApiKey as any)(req, res, next);
  }
  return (requireAuth as any)(req, res, next);
}
import { prisma } from '../index';
import {
  receiveBranchData,
  clearDeliveredItems,
  getBufferStatus,
  getPendingCount,
} from '../services/syncBufferService';

const router = Router();

// ─────────────────────────────────────────────────────────────
// GET /api/sync/initial — full data dump for first-time POS setup
// ─────────────────────────────────────────────────────────────
router.get('/initial', requireAuth as any, async (req: AuthRequest, res) => {
  try {
    const branchId = req.branchId!;

    const [restaurant, categories, products, extras, areas, customers, drivers, users] =
      await Promise.all([
        prisma.branch.findUnique({ where: { id: branchId } }),
        prisma.category.findMany({ where: { branchId } }),
        prisma.product.findMany({
          where: { branchId },
          include: { sizes: true, extras: true },
        }),
        prisma.globalExtra.findMany({ where: { branchId } }),
        prisma.area.findMany({ where: { branchId } }),
        prisma.customer.findMany({
          where: { branchId },
          include: { addresses: true },
          orderBy: { lastOrderAt: 'desc' },
          take: 500,
        }),
        prisma.driver.findMany({ where: { branchId } }),
        prisma.user.findMany({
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
  } catch (err) {
    console.error('Initial sync error:', err);
    res.status(500).json({ error: 'خطأ في المزامنة الأولى' });
  }
});

// ─────────────────────────────────────────────────────────────
// GET /api/sync/pull?table=X&after=ISO — changed records since timestamp
// ─────────────────────────────────────────────────────────────
router.get('/pull', requireAuth as any, async (req: AuthRequest, res) => {
  try {
    const branchId = req.branchId!;
    const table = req.query.table as string;
    const after = req.query.after as string | undefined;

    if (!table) {
      return res.status(400).json({ error: 'table مطلوب' });
    }

    const since = after ? new Date(after) : new Date(0);
    const records = await pullTable(branchId, table, since);

    // Update server-side sync metadata
    await prisma.syncMetadata.upsert({
      where: { branchId_entity: { branchId, entity: table } },
      update: { lastSyncAt: new Date() },
      create: { branchId, entity: table },
    });

    res.json({ records, syncedAt: new Date().toISOString() });
  } catch (err) {
    console.error('Pull sync error:', err);
    res.status(500).json({ error: 'خطأ في جلب التحديثات' });
  }
});

// ─────────────────────────────────────────────────────────────
// POST /api/sync/push — accept local POS changes (JWT auth, existing pattern)
// Body: { table: string, records: SyncRecord[] }
// ─────────────────────────────────────────────────────────────
router.post('/push', requireAuth as any, async (req: AuthRequest, res) => {
  try {
    const branchId = req.branchId!;
    const { table, records } = req.body as {
      table: string;
      records: SyncRecord[];
    };

    if (!table || !Array.isArray(records)) {
      return res.status(400).json({ error: 'table و records مطلوبان' });
    }

    const results = await Promise.all(
      records.map(record =>
        pushRecord(branchId, table, record).catch(err => ({
          local_id: record.local_id,
          server_id: record.server_id,
          status: 'error' as const,
          error: (err as Error).message,
        }))
      )
    );

    res.json({ success: true, results });
  } catch (err) {
    console.error('Push sync error:', err);
    res.status(500).json({ error: 'خطأ في رفع التحديثات' });
  }
});

// ─────────────────────────────────────────────────────────────
// Types
// ─────────────────────────────────────────────────────────────

interface SyncRecord {
  local_id: string;
  server_id?: string;
  data: any;
  version?: number;
  last_modified?: string;
  sync_action: 'INSERT' | 'UPDATE' | 'DELETE';
}

// ─────────────────────────────────────────────────────────────
// Pull helpers
// ─────────────────────────────────────────────────────────────

async function pullTable(branchId: string, table: string, since: Date) {
  switch (table) {
    case 'products':
      return prisma.product.findMany({
        where: { branchId, updatedAt: { gt: since } },
        include: { sizes: true, extras: true },
      });

    case 'categories':
      return prisma.category.findMany({
        where: { branchId, updatedAt: { gt: since } },
      });

    case 'orders':
      return prisma.order.findMany({
        where: { branchId, updatedAt: { gt: since } },
        include: { items: { include: { extras: true } } },
        orderBy: { updatedAt: 'desc' },
        take: 200,
      });

    case 'customers':
      return prisma.customer.findMany({
        where: { branchId, updatedAt: { gt: since } },
        include: { addresses: true },
        take: 500,
      });

    case 'areas':
      return prisma.area.findMany({
        where: { branchId, updatedAt: { gt: since } },
      });

    case 'drivers':
      return prisma.driver.findMany({
        where: { branchId, updatedAt: { gt: since } },
      });

    case 'global_extras':
      return prisma.globalExtra.findMany({
        where: { branchId, updatedAt: { gt: since } },
      });

    case 'users':
      return prisma.user.findMany({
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

async function pushRecord(branchId: string, table: string, record: SyncRecord) {
  if (table === 'orders') {
    return pushOrder(branchId, record);
  }
  // Other tables are admin-managed; POS only reads them
  return { local_id: record.local_id, server_id: record.server_id, status: 'skipped' };
}

async function pushOrder(branchId: string, record: SyncRecord) {
  const { local_id, server_id, data, sync_action } = record;

  // ── INSERT ──────────────────────────────────────
  if (sync_action === 'INSERT') {
    // Idempotency: check if already synced by offlineId
    const existing = await prisma.order.findFirst({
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
    let customer = await prisma.customer.findFirst({
      where: { branchId, phone: data.customerPhone },
    });
    if (!customer) {
      customer = await prisma.customer.create({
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

    const order = await prisma.order.create({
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
              create: data.items.map((item: any) => ({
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
                      create: item.extras.map((e: any) => ({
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
    const printJobs: any[] = [];
    if (data.type === 'DELIVERY') {
      printJobs.push(
        { orderId: order.id, type: 'KITCHEN', copies: 1 },
        { orderId: order.id, type: 'DELIVERY', copies: 1 }
      );
    } else {
      printJobs.push({ orderId: order.id, type: 'KITCHEN', copies: 1 });
    }
    if (printJobs.length > 0) {
      await prisma.orderPrint.createMany({ data: printJobs });
    }

    return { local_id, server_id: order.id, status: 'created', orderNumber: order.orderNumber };
  }

  // ── DELETE ──────────────────────────────────────
  if (sync_action === 'DELETE') {
    // Find by offlineId (local_id) — works for both synced and unsynced orders.
    const order = await prisma.order.findFirst({
      where: { offlineId: local_id, branchId },
      select: { id: true },
    });
    if (!order) {
      // Already deleted or never created on server — idempotent success.
      return { local_id, status: 'not_found' };
    }

    // Hard-delete using Prisma cascade (items, extras handled by onDelete).
    await prisma.order.delete({ where: { id: order.id } });
    return { local_id, server_id: order.id, status: 'deleted' };
  }

  // ── UPDATE ──────────────────────────────────────
  if (sync_action === 'UPDATE' && server_id) {
    const serverOrder = await prisma.order.findUnique({ where: { id: server_id } });
    if (!serverOrder) {
      return { local_id, server_id, status: 'not_found' };
    }

    const localModified = record.last_modified ? new Date(record.last_modified) : null;
    const serverModified = serverOrder.updatedAt;

    // Local wins only if its timestamp is strictly newer
    if (localModified && localModified > serverModified) {
      const updated = await prisma.order.update({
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
router.post('/buffer', deviceAuth as any, async (req: ApiKeyRequest, res) => {
  try {
    const branchId     = req.branchId!;
    const restaurantId = req.restaurantId!;
    const { dataType = 'mixed', payload } = req.body as {
      dataType?: string;
      payload: Record<string, any>;
    };

    if (!payload || typeof payload !== 'object') {
      return res.status(400).json({ error: 'payload مطلوب' });
    }

    const result = await receiveBranchData(branchId, restaurantId, dataType, payload);

    res.json({
      success: true,
      branchId,
      buffered: result.buffered,
      message: result.buffered
        ? 'البيانات محفوظة في الـ buffer — ستُسلَّم للأدمن عند اتصاله'
        : 'البيانات أُرسلت مباشرةً للأدمن عبر WebSocket',
    });
  } catch (err) {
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
router.get('/buffer', requireAdmin as any, async (req: AuthRequest, res) => {
  try {
    const restaurantId = req.restaurantId!;

    // Find all branches in this restaurant
    const branches = await prisma.branch.findMany({
      where: { restaurantId },
      select: { id: true },
    });
    const branchIds = branches.map((b) => b.id);

    const buffered = await prisma.syncBuffer.findMany({
      where: { branchId: { in: branchIds }, deliveredAt: null },
      orderBy: { createdAt: 'asc' },
    });

    if (buffered.length === 0) {
      return res.json({ items: [], count: 0 });
    }

    const items = buffered.map((row) => ({
      id:        row.id,
      branchId:  row.branchId,
      dataType:  row.dataType,
      payload:   (() => { try { return JSON.parse(row.payload); } catch { return {}; } })(),
      createdAt: row.createdAt,
    }));

    // Mark as delivered
    await prisma.syncBuffer.updateMany({
      where: { id: { in: buffered.map((b) => b.id) } },
      data:  { deliveredAt: new Date() },
    });

    res.json({ items, count: items.length });
  } catch (err) {
    console.error('Buffer pull error:', err);
    res.status(500).json({ error: 'خطأ في جلب البيانات من الـ buffer' });
  }
});

/**
 * DELETE /api/sync/buffer
 * Admin confirms receipt of specific items → delete them permanently.
 * Body: { ids: string[] }
 */
router.delete('/buffer', requireAdmin as any, async (req: AuthRequest, res) => {
  try {
    const { ids } = req.body as { ids: string[] };
    if (!Array.isArray(ids) || ids.length === 0) {
      return res.status(400).json({ error: 'ids مطلوبة' });
    }

    const deleted = await clearDeliveredItems(ids);
    res.json({ success: true, deleted });
  } catch (err) {
    console.error('Buffer clear error:', err);
    res.status(500).json({ error: 'خطأ في حذف البيانات من الـ buffer' });
  }
});

/**
 * GET /api/sync/buffer/status
 * Returns online/offline status and pending item count per branch.
 * Admin only.
 */
router.get('/buffer/status', requireAdmin as any, async (req: AuthRequest, res) => {
  try {
    const restaurantId = req.restaurantId!;
    const status = await getBufferStatus(restaurantId);
    res.json({ status });
  } catch (err) {
    console.error('Buffer status error:', err);
    res.status(500).json({ error: 'خطأ في جلب حالة الـ buffer' });
  }
});

/**
 * GET /api/sync/buffer/pending
 * Returns total pending (undelivered) item count for the restaurant.
 * Admin only.
 */
router.get('/buffer/pending', requireAdmin as any, async (req: AuthRequest, res) => {
  try {
    const restaurantId = req.restaurantId!;
    const count = await getPendingCount(restaurantId);
    res.json({ pendingCount: count });
  } catch (err) {
    console.error('Buffer pending error:', err);
    res.status(500).json({ error: 'خطأ في جلب عدد العناصر المعلقة' });
  }
});

export default router;
