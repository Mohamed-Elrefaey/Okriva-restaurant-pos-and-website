import { Router } from 'express';
import { prisma } from '../../index';
import { AuthRequest } from '../../middleware/posAuth';
import { multiAuth } from '../../middleware/branchSync';

const router = Router();

// POST /api/pos/sync/push
router.post('/push', multiAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.branchId;
    if (!bId) return res.status(400).json({ error: 'Branch ID required' });
    const { orders, customers, syncTimestamp } = req.body;
    const results: any = { orders: [], customers: [], errors: [] };

    if (Array.isArray(orders)) {
      for (const o of orders) {
        try {
          const existing = o.offlineId
            ? await prisma.order.findFirst({ where: { offlineId: o.offlineId } })
            : null;
          if (existing) {
            const updated = await prisma.order.update({
              where: { id: existing.id },
              data: {
                status: o.status ?? existing.status,
                paymentStatus: o.paymentStatus ?? existing.paymentStatus,
                items: o.items ? JSON.stringify(o.items) : undefined,
                total: o.total ?? existing.total,
              },
            });
            results.orders.push({ offlineId: o.offlineId, id: updated.id, status: 'updated' });
          } else {
            const created = await prisma.order.create({
              data: {
                branchId: bId,
                offlineId: o.offlineId,
                orderNumber: o.orderNumber || `SYNC-${Date.now()}`,
                source: 'pos',
                orderType: o.orderType || 'dine_in',
                status: o.status || 'pending',
                paymentStatus: o.paymentStatus || 'unpaid',
                customerId: o.customerId || null,
                customerName: o.customerName || null,
                customerPhone: o.customerPhone || null,
                areaId: o.areaId || null,
                areaName: o.areaName || null,
                address: o.address || null,
                deliveryFee: o.deliveryFee ?? 0,
                items: JSON.stringify(o.items || []),
                subtotal: o.subtotal || 0,
                total: o.total || 0,
                notes: o.notes || null,
                createdAt: o.createdAt ? new Date(o.createdAt) : undefined,
              },
            });
            results.orders.push({ offlineId: o.offlineId, id: created.id, status: 'created' });
          }
        } catch (err: any) {
          results.errors.push({ item: 'order', offlineId: o.offlineId, error: err.message });
        }
      }
    }

    if (Array.isArray(customers)) {
      for (const c of customers) {
        try {
          const existing = await prisma.customer.findFirst({
            where: { branchId: bId, phone: c.phone },
          });
          if (existing) {
            await prisma.customer.update({
              where: { id: existing.id },
              data: { name: c.name ?? existing.name },
            });
            results.customers.push({ phone: c.phone, id: existing.id, status: 'updated' });
          } else {
            const created = await prisma.customer.create({
              data: { branchId: bId, name: c.name || c.phone, phone: c.phone },
            });
            results.customers.push({ phone: c.phone, id: created.id, status: 'created' });
          }
        } catch (err: any) {
          results.errors.push({ item: 'customer', phone: c.phone, error: err.message });
        }
      }
    }

    res.json({ success: true, syncTimestamp: syncTimestamp || new Date().toISOString(), results });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/pos/sync/pull
router.get('/pull', multiAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.branchId;
    if (!bId) return res.status(400).json({ error: 'Branch ID required' });

    const [categories, products, extras, areas, drivers, customers] = await Promise.all([
      prisma.category.findMany({ where: { restaurantId: req.restaurantId } }),
      prisma.product.findMany({ where: { branchId: bId }, include: { sizes: true } }),
      prisma.extra.findMany({ where: { restaurantId: req.restaurantId } }),
      prisma.area.findMany({ where: { branchId: bId } }),
      prisma.driver.findMany({ where: { branchId: bId } }),
      prisma.customer.findMany({ where: { branchId: bId }, orderBy: { name: 'asc' }, take: 500 }),
    ]);

    res.json({ categories, products, extras, areas, drivers, customers });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export default router;
