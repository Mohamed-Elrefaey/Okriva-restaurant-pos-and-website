import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { emitWebOrder } from '../socket';
import { resolveBranchId } from './_helpers';
import crypto from 'crypto';

const prisma = new PrismaClient();
const router = Router();

/**
 * POST /api/web-orders — public order from the customer web app.
 *
 * The order is relayed to the POS via Socket.io and NOT persisted.  The POS
 * owns order storage; this endpoint is a transport.  A 503 is returned if the
 * branch isn't accepting web orders.
 *
 * Body: { branchId?, items, customer:{name,phone,address?,areaId?}, notes?, total? }
 */
router.post('/', async (req, res) => {
  try {
    const body = (req.body ?? {}) as Record<string, unknown>;
    const branchId = await resolveBranchId(body.branchId as string | undefined);

    if (!branchId) {
      return res.status(400).json({ error: 'No branch resolved' });
    }

    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { id: true, name: true, acceptingWebOrders: true, isActive: true },
    });
    if (!branch || !branch.isActive) {
      return res.status(404).json({ error: 'Branch not found' });
    }
    if (!branch.acceptingWebOrders) {
      return res.status(503).json({
        error: 'الفرع لا يقبل طلبات الويب حالياً',
        code:  'NOT_ACCEPTING',
      });
    }

    const orderId = `web_${crypto.randomUUID()}`;
    const order = {
      id:        orderId,
      branchId:  branch.id,
      createdAt: new Date().toISOString(),
      source:    'web',
      ...body,
      branchId_resolved: branch.id, // resolved (server) id, in case body had a stale one
    };

    emitWebOrder(branch.id, order);
    console.log(`📨 web_order:new → branch:${branch.id} (orderId=${orderId})`);

    return res.status(201).json({ success: true, orderId, branchId: branch.id });
  } catch (err: any) {
    console.error('POST /web-orders:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
