import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

// GET /api/order-status/:orderNumber — no auth
router.get('/:orderNumber', async (req, res) => {
  try {
    const order = await prisma.order.findFirst({
      where: { orderNumber: req.params.orderNumber },
      select: {
        id: true, orderNumber: true, status: true, paymentStatus: true,
        customerName: true, customerPhone: true, items: true,
        subtotal: true, deliveryFee: true, total: true,
        notes: true, createdAt: true, updatedAt: true,
        areaName: true, address: true, orderType: true,
      },
    });
    if (!order) return res.status(404).json({ error: 'Order not found' });
    res.json(order);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export default router;
