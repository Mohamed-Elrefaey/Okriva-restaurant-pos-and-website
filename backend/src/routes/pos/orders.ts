import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/orders
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { status, type, date, source, limit = '500' } = req.query;
    const bId = req.query.branchId || req.branchId;
    const where: any = { branchId: bId };

    if (status) where.status = status as string;
    if (type) where.orderType = type as string;
    if (source) where.source = source as string;
    if (date) {
      const d = new Date(date as string);
      const next = new Date(d.getTime() + 86400000);
      where.createdAt = { gte: d, lt: next };
    }

    const orders = await prisma.order.findMany({
      where,
      orderBy: { createdAt: 'desc' },
      take: Math.min(parseInt(limit as string, 10) || 500, 1000),
    });
    res.json(orders);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/pos/orders/:id
router.get('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const order = await prisma.order.findUnique({
      where: { id: req.params.id },
      include: { customer: true, area: true },
    });
    if (!order) return res.status(404).json({ error: 'Order not found' });
    res.json(order);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/orders
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const {
      orderNumber, orderType, source,
      customerName, customerPhone, customerId,
      areaId, areaName, address, deliveryFee,
      items, subtotal, total, notes, status,
    } = req.body;

    const ts = Date.now().toString().slice(-6);
    const datePart = new Date().toISOString().slice(0, 10).replace(/-/g, '');
    const num = orderNumber || `ORD-${datePart}-${ts}`;

    let cId = customerId;
    if (!cId && customerPhone) {
      const existing = await prisma.customer.findFirst({
        where: { branchId: req.branchId, phone: customerPhone },
      });
      if (existing) {
        cId = existing.id;
      } else {
        const created = await prisma.customer.create({
          data: {
            branchId: req.branchId!,
            name: customerName || customerPhone,
            phone: customerPhone,
          },
        });
        cId = created.id;
      }
    }

    const order = await prisma.order.create({
      data: {
        branchId: req.branchId!,
        orderNumber: num,
        source: source || 'pos',
        orderType: orderType || 'dine_in',
        status: status || 'pending',
        paymentStatus: 'unpaid',
        customerId: cId,
        customerName: customerName || null,
        customerPhone: customerPhone || null,
        areaId: areaId || null,
        areaName: areaName || null,
        address: address || null,
        deliveryFee: deliveryFee ?? 0,
        items: JSON.stringify(items || []),
        subtotal: subtotal || 0,
        total: total || 0,
        notes: notes || null,
      },
    });

    res.status(201).json(order);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PATCH /api/pos/orders/:id/status
router.patch('/:id/status', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { status, paymentStatus } = req.body;
    const data: any = {};
    if (status) data.status = status;
    if (paymentStatus) data.paymentStatus = paymentStatus;
    const order = await prisma.order.update({
      where: { id: req.params.id },
      data,
    });
    res.json(order);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PATCH /api/pos/orders/:id/pay
router.patch('/:id/pay', requireAuth, async (req: AuthRequest, res) => {
  try {
    const order = await prisma.order.update({
      where: { id: req.params.id },
      data: { paymentStatus: 'paid', status: 'completed' },
    });
    res.json(order);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/orders/:id
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.order.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
