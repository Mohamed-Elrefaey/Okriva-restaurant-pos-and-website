import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

// POST /api/checkout/order — place web order (no auth)
router.post('/order', async (req, res) => {
  try {
    const {
      branchId, customerName, customerPhone,
      orderType, areaId, address, deliveryFee,
      subtotal, total, notes, items,
    } = req.body;

    if (!customerPhone) {
      return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
    }

    // Resolve branch
    let branch;
    if (branchId) {
      branch = await prisma.branch.findUnique({ where: { id: branchId } });
    }
    if (!branch) {
      branch = await prisma.branch.findFirst({ where: { isActive: true } });
    }
    if (!branch) {
      return res.status(400).json({ error: 'الفرع غير موجود' });
    }

    // Find or create customer
    let customer = await prisma.customer.findFirst({
      where: { branchId: branch.id, phone: customerPhone },
    });
    if (!customer) {
      customer = await prisma.customer.create({
        data: {
          branchId: branch.id,
          name: customerName || customerPhone,
          phone: customerPhone,
        },
      });
    }

    // Resolve area
    let area = null;
    if (areaId) {
      area = await prisma.area.findUnique({ where: { id: areaId } });
    }

    // Generate order number
    const ts = Date.now().toString().slice(-6);
    const datePart = new Date().toISOString().slice(0, 10).replace(/-/g, '');
    const orderNumber = `ORD-${datePart}-${ts}`;

    const order = await prisma.order.create({
      data: {
        branchId: branch.id,
        orderNumber,
        source: 'web',
        orderType: orderType || 'delivery',
        status: 'accepted',
        paymentStatus: 'unpaid',
        customerId: customer.id,
        customerName: customerName || customer.name,
        customerPhone,
        areaId: area?.id ?? null,
        areaName: area?.name ?? null,
        address: address || null,
        items: JSON.stringify(items || []),
        subtotal: subtotal || 0,
        deliveryFee: deliveryFee || 0,
        total: total || 0,
        notes: notes || null,
      },
      include: { customer: true, area: true },
    });

    res.status(201).json(order);
  } catch (e: any) {
    console.error('Checkout error:', e);
    res.status(500).json({ error: e.message });
  }
});

// GET /api/checkout/areas — get delivery areas for a branch
router.get('/areas', async (req, res) => {
  try {
    const { branchId } = req.query;
    const branch = branchId
      ? await prisma.branch.findUnique({ where: { id: branchId as string } })
      : await prisma.branch.findFirst({ where: { isMain: true } });
    if (!branch) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId: branch.id, isActive: true },
      orderBy: { name: 'asc' },
    });
    res.json(areas);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/checkout/branches
router.get('/branches', async (_req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      select: { id: true, name: true, address: true, phone: true, isMain: true },
      orderBy: { isMain: 'desc' },
    });
    res.json(branches);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export default router;
