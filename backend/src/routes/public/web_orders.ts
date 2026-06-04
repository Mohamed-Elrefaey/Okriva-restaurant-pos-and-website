import { Router, Request, Response } from 'express';
import { prisma } from '../../index';

const router = Router();

// POST /api/web-orders
router.post('/', async (req: Request, res: Response) => {
  try {
    const {
      branchId, items, customerName, customerPhone,
      orderType, areaId, deliveryAddress, deliveryFee,
      subtotal, total, notes, paymentMethod,
    } = req.body;

    if (!customerPhone) {
      return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
    }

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

    const restaurant = await prisma.restaurant.findUnique({ where: { id: branch.restaurantId } });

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

    // Generate order number
    const ts = Date.now().toString().slice(-6);
    const datePart = new Date().toISOString().slice(0, 10).replace(/-/g, '');
    const orderNumber = `ORD-${datePart}-${ts}`;

    const order = await prisma.order.create({
      data: {
        branchId: branch.id,
        orderNumber,
        source: 'web',
        orderType: (orderType || 'delivery').toLowerCase(),
        status: 'pending',
        paymentStatus: 'unpaid',
        customerId: customer.id,
        customerName: customerName || customer.name,
        customerPhone,
        areaId: areaId || null,
        areaName: null,
        address: deliveryAddress || null,
        deliveryFee: deliveryFee || 0,
        subtotal: subtotal || 0,
        total: total || 0,
        notes: notes || null,
        items: JSON.stringify(items || []),
      },
    });

    // Notify POS via socket
    const io = req.app.get('io');
    if (io) {
      io.to(`pos_${branch.id}`).emit('order:push', {
        type: 'web_order',
        order: {
          id: order.id,
          orderNumber: order.orderNumber,
          customerName: order.customerName,
          customerPhone: order.customerPhone,
          orderType: order.orderType,
          status: order.status,
          total: order.total,
          items: items || [],
          createdAt: order.createdAt,
        },
      });
    }

    const responseItems = (items || []).map((i: any) => ({
      productId: i.productId || '',
      productName: i.productName || '',
      sizeId: i.sizeId || null,
      sizeName: i.sizeName || null,
      sizePrice: i.sizePrice || 0,
      quantity: i.quantity || 1,
      unitPrice: i.unitPrice || 0,
      totalPrice: i.totalPrice || 0,
      notes: i.notes || null,
      extras: (i.extras || []).map((e: any) => ({
        extraId: e.extraId || '',
        extraName: e.extraName || '',
        quantity: e.quantity || 1,
        unitPrice: e.unitPrice || 0,
        totalPrice: e.totalPrice || 0,
      })),
    }));

    res.status(201).json({
      id: order.id,
      restaurantId: restaurant?.id || branch.restaurantId,
      orderNumber: order.orderNumber,
      status: 'PENDING',
      items: responseItems,
      customerName: order.customerName,
      customerPhone: order.customerPhone,
      orderType: (order.orderType || 'DELIVERY').toUpperCase(),
      areaId: order.areaId,
      deliveryAddress: order.address,
      deliveryFee: order.deliveryFee,
      subtotal: order.subtotal,
      total: order.total,
      notes: order.notes,
      rejectionReason: null,
      paymentMethod: paymentMethod || null,
      isPaid: false,
      orderId: order.id,
      createdAt: order.createdAt.toISOString(),
      updatedAt: order.updatedAt.toISOString(),
    });
  } catch (e: any) {
    console.error('Web order error:', e);
    res.status(500).json({ error: e.message });
  }
});

// GET /api/web-orders/:id
router.get('/:id', async (req: Request, res: Response) => {
  try {
    const order = await prisma.order.findUnique({
      where: { id: req.params.id },
      include: { customer: true, area: true, branch: true },
    });

    if (!order) {
      return res.status(404).json({ error: 'الطلب غير موجود' });
    }

    let parsedItems: any[] = [];
    if (order.items) {
      try {
        parsedItems = typeof order.items === 'string'
          ? JSON.parse(order.items)
          : (order.items as any);
      } catch { /* ignore */ }
    }

    res.json({
      id: order.id,
      restaurantId: order.branch?.restaurantId || '',
      orderNumber: order.orderNumber,
      status: order.status.toUpperCase(),
      items: parsedItems.map((i: any) => ({
        productId: i.productId || '',
        productName: i.productName || '',
        sizeId: i.sizeId || null,
        sizeName: i.sizeName || null,
        sizePrice: i.sizePrice || 0,
        quantity: i.quantity || 1,
        unitPrice: i.unitPrice || 0,
        totalPrice: i.totalPrice || 0,
        notes: i.notes || null,
        extras: (i.extras || []).map((e: any) => ({
          extraId: e.extraId || '',
          extraName: e.extraName || '',
          quantity: e.quantity || 1,
          unitPrice: e.unitPrice || 0,
          totalPrice: e.totalPrice || 0,
        })),
      })),
      customerName: order.customerName,
      customerPhone: order.customerPhone,
      orderType: (order.orderType || 'DELIVERY').toUpperCase(),
      areaId: order.areaId,
      deliveryAddress: order.address,
      deliveryFee: order.deliveryFee,
      subtotal: order.subtotal,
      total: order.total,
      notes: order.notes,
      rejectionReason: null,
      paymentMethod: null,
      isPaid: order.paymentStatus === 'paid',
      orderId: order.id,
      createdAt: order.createdAt.toISOString(),
      updatedAt: order.updatedAt.toISOString(),
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
