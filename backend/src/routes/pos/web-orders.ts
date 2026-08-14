import { Router } from 'express';
import { orders } from '../web-orders';
import { emitWebOrderAccepted, emitWebOrderRejected } from '../../socket';

const router = Router();

/** GET /api/pos/web-orders/pending — return all pending orders (single branch). */
router.get('/pending', (_req, res) => {
  const pending: unknown[] = [];
  for (const order of orders.values()) {
    if (order.status === 'PENDING') {
      pending.push(order);
    }
  }
  res.json(pending);
});

/**
 * PATCH /api/pos/web-orders/:id/accept
 * Pickup orders are completed and paid immediately. Delivery orders remain
 * accepted and unpaid until cash collection.
 */
router.patch('/:id/accept', (req, res) => {
  const order = orders.get(req.params.id);
  if (!order) {
    return res.status(404).json({ error: 'Order not found' });
  }
  if (order.status !== 'PENDING') {
    return res.status(400).json({ error: 'already_processed', status: order.status });
  }

  const isPickup = String(order.orderType ?? order.type ?? '')
    .toUpperCase()
    .startsWith('PICKUP');
  order.status = isPickup ? 'COMPLETED' : 'ACCEPTED';
  order.isPaid = isPickup || order.isPaid === true;
  order.updatedAt = new Date().toISOString();
  orders.set(req.params.id, order);

  emitWebOrderAccepted(req.params.id, order);

  res.json(order);
});

/**
 * PATCH /api/pos/web-orders/:id/reject
 * Marks the order as REJECTED, emits socket event, returns updated order.
 */
router.patch('/:id/reject', (req, res) => {
  const order = orders.get(req.params.id);
  if (!order) {
    return res.status(404).json({ error: 'Order not found' });
  }
  if (order.status !== 'PENDING') {
    return res.status(400).json({ error: 'already_processed', status: order.status });
  }

  order.status = 'REJECTED';
  order.rejectionReason = (req.body as any)?.reason ?? '';
  order.updatedAt = new Date().toISOString();
  orders.set(req.params.id, order);

  emitWebOrderRejected(req.params.id, order);

  res.json(order);
});

export default router;
