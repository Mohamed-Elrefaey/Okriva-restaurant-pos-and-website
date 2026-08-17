import { Router, Request } from 'express';
import { prisma } from '../../db';
import { resolveBranchIdFromHeader } from '../_helpers';
import { fail } from '../../http-errors';

const router = Router();

router.get('/', async (req: Request, res) => {
  try {
    const { status, type, date, startDate, endDate, limit } = req.query;
    const branchId = (req.headers['x-branch-id'] as string) || (await resolveBranchIdFromHeader(req));
    const where: Record<string, unknown> = {};
    if (branchId) where.branchId = branchId;
    if (status) where.status = String(status);
    if (type) where.type = String(type);
    if (startDate || endDate) {
      const createdAt: Record<string, unknown> = {};
      if (startDate) createdAt.gte = new Date(String(startDate));
      if (endDate) createdAt.lte = new Date(String(endDate));
      where.createdAt = createdAt;
    } else if (date) {
      const d = new Date(String(date));
      const next = new Date(d.getTime() + 86400000);
      where.createdAt = { gte: d, lt: next };
    }
    const orders = await prisma.order.findMany({
      where,
      include: { items: true, customer: true },
      orderBy: { createdAt: 'desc' },
      take: Number(limit) || 500,
    });
    res.json(orders);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders GET /');
  }
});

router.post('/', async (req: Request, res) => {
  try {
    const branchId = await resolveBranchIdFromHeader(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const { items, customer, type, total, notes, paymentMethod, status, shiftId } = req.body || {};
    const order = await prisma.order.create({
      data: {
        branch: { connect: { id: branchId } },
        type: type ?? 'PICKUP',
        status: status ?? 'NEW',
        total: Number(total ?? 0),
        notes,
        paymentMethod,
        shift: shiftId ? { connect: { id: shiftId } } : undefined,
        customer: customer ? {
          connectOrCreate: {
            where: { phone: customer.phone ?? '' },
            create: { name: customer.name ?? '', phone: customer.phone ?? '', branch: { connect: { id: branchId } } },
          },
        } : undefined,
        items: items ? {
          create: items.map((item: any) => ({
            productId: item.productId,
            productName: item.productName,
            quantity: Number(item.quantity ?? 1),
            unitPrice: Number(item.unitPrice ?? 0),
            totalPrice: Number(item.totalPrice ?? 0),
          })),
        } : undefined,
      },
      include: { items: true, customer: true },
    });
    res.status(201).json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /');
  }
});

router.get('/unpaid', async (req: Request, res) => {
  try {
    const branchId = (req.headers['x-branch-id'] as string) || (await resolveBranchIdFromHeader(req));
    const where: Record<string, unknown> = { status: { not: 'PAID' }, branchId };
    const orders = await prisma.order.findMany({
      where,
      include: { items: true, customer: true },
      orderBy: { createdAt: 'desc' },
    });
    const dineIn = orders.filter((o) => o.type === 'DINE_IN');
    const delivery = orders.filter((o) => o.type === 'DELIVERY');
    const pickup = orders.filter((o) => o.type === 'PICKUP' || !['DINE_IN', 'DELIVERY'].includes(o.type));
    res.json({ dineIn, delivery, pickup });
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders GET /unpaid');
  }
});

router.put('/:id', async (req: Request, res) => {
  try {
    const { type, total, notes, paymentMethod, status } = req.body || {};
    const data: Record<string, unknown> = {};
    if (type !== undefined) data.type = type;
    if (total !== undefined) data.total = Number(total);
    if (notes !== undefined) data.notes = notes;
    if (paymentMethod !== undefined) data.paymentMethod = paymentMethod;
    if (status !== undefined) data.status = status;
    const order = await prisma.order.update({ where: { id: req.params.id }, data, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders PUT /:id');
  }
});

router.delete('/:id', async (req: Request, res) => {
  try {
    await prisma.order.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders DELETE /:id');
  }
});

router.patch('/:id/status', async (req: Request, res) => {
  try {
    const { status } = req.body || {};
    if (!status) return res.status(400).json({ error: 'Status is required' });
    const order = await prisma.order.update({ where: { id: req.params.id }, data: { status }, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders PATCH /:id/status');
  }
});

router.post('/:id/accept', async (req: Request, res) => {
  try {
    const order = await prisma.order.update({ where: { id: req.params.id }, data: { status: 'ACCEPTED' }, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/accept');
  }
});

router.post('/:id/reject', async (req: Request, res) => {
  try {
    const order = await prisma.order.update({ where: { id: req.params.id }, data: { status: 'REJECTED' }, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/reject');
  }
});

router.patch('/:id/pay', async (req: Request, res) => {
  try {
    const { paymentMethod } = req.body || {};
    const data: Record<string, unknown> = { status: 'PAID' };
    if (paymentMethod) data.paymentMethod = paymentMethod;
    const order = await prisma.order.update({ where: { id: req.params.id }, data, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders PATCH /:id/pay');
  }
});

router.patch('/:id/print', async (req: Request, res) => {
  try {
    const order = await prisma.order.findUnique({ where: { id: req.params.id }, include: { items: true, customer: true } });
    if (!order) return res.status(404).json({ error: 'Order not found' });
    res.json({ success: true, order });
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders PATCH /:id/print');
  }
});

router.patch('/:id/printed', async (req: Request, res) => {
  try {
    const order = await prisma.order.findUnique({ where: { id: req.params.id }, include: { items: true, customer: true } });
    if (!order) return res.status(404).json({ error: 'Order not found' });
    res.json({ success: true, order });
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders PATCH /:id/printed');
  }
});

router.post('/:id/cash-collected', async (req: Request, res) => {
  try {
    const order = await prisma.order.update({ where: { id: req.params.id }, data: { status: 'CASH_COLLECTED' }, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/cash-collected');
  }
});

router.post('/:id/mark-paid', async (req: Request, res) => {
  try {
    const { paymentMethod } = req.body || {};
    const data: Record<string, unknown> = { status: 'PAID' };
    if (paymentMethod) data.paymentMethod = paymentMethod;
    const order = await prisma.order.update({ where: { id: req.params.id }, data, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/mark-paid');
  }
});

router.post('/:id/assign-driver', async (req: Request, res) => {
  try {
    const order = await prisma.order.findUnique({ where: { id: req.params.id }, include: { items: true, customer: true } });
    if (!order) return res.status(404).json({ error: 'Order not found' });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/assign-driver');
  }
});

router.post('/:id/collect-cash', async (req: Request, res) => {
  try {
    const order = await prisma.order.update({ where: { id: req.params.id }, data: { status: 'CASH_COLLECTED' }, include: { items: true, customer: true } });
    res.json(order);
  } catch (err: any) {
    fail(res, err, 'routes/admin/orders POST /:id/collect-cash');
  }
});

router.get('/:id/action-logs', async (_req: Request, res) => {
  res.json([]);
});

export default router;
