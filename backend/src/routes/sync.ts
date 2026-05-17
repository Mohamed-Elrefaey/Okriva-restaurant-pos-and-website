import { Router } from 'express';
import { AuthRequest } from '../middleware/auth';
import { prisma } from '../index';

const router = Router();

// ─────────────────────────────────────────────────────────────
// GET /api/sync/initial — full data dump for first-time POS setup
// ─────────────────────────────────────────────────────────────
router.get('/initial', async (req: AuthRequest, res) => {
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
router.get('/pull', async (req: AuthRequest, res) => {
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
// POST /api/sync/push — accept local POS changes
// Body: { table: string, records: SyncRecord[] }
// ─────────────────────────────────────────────────────────────
router.post('/push', async (req: AuthRequest, res) => {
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

export default router;
