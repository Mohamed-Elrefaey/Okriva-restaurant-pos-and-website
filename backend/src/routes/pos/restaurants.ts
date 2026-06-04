import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, requireAdmin, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/restaurants/web-orders-status
// Returns whether web orders can be accepted based on 3 conditions:
// 1. acceptingWebOrders flag enabled (admin setting)
// 2. Active shift exists (CashierSession without endedAt)
// 3. POS socket connected
router.get('/web-orders-status', requireAuth, async (req: AuthRequest, res) => {
  try {
    const branchId = req.query.branchId as string || req.branchId!;
    const restaurantId = req.restaurantId!;

    // Condition 1: Admin has enabled web orders
    const branch = await prisma.branch.findUnique({ where: { id: branchId } });
    const adminEnabled = branch?.acceptingWebOrders ?? false;

    // Condition 2: Active shift exists
    const activeShift = await prisma.cashierShift.findFirst({
      where: { branchId, endedAt: null },
    });
    const hasActiveShift = !!activeShift;

    // Condition 3: POS socket is connected (at least one socket in pos_{branchId})
    const io = req.app.get('io');
    let isPosConnected = false;
    if (io) {
      const room = io.sockets.adapter.rooms.get(`pos_${branchId}`);
      isPosConnected = !!room && room.size > 0;
    }

    const isActive = adminEnabled && hasActiveShift && isPosConnected;

    res.json({
      acceptingWebOrders: adminEnabled,
      hasActiveShift,
      isPosConnected,
      isActive,
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PATCH /api/pos/restaurants/toggle-web-orders
router.patch('/toggle-web-orders', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branchId = req.query.branchId as string || req.branchId!;
    const { accepting } = req.body;

    const branch = await prisma.branch.update({
      where: { id: branchId },
      data: { acceptingWebOrders: accepting ?? false },
    });

    // Notify POS sockets
    const io = req.app.get('io');
    if (io) {
      io.to(`pos_${branchId}`).emit('web_orders_status_changed', {
        acceptingWebOrders: branch.acceptingWebOrders,
      });
      io.to(`admin_${branchId}`).emit('web_orders_status_changed', {
        acceptingWebOrders: branch.acceptingWebOrders,
      });
    }

    res.json({
      success: true,
      acceptingWebOrders: branch.acceptingWebOrders,
      message: branch.acceptingWebOrders ? 'طلب ويب مفعل' : 'طلب ويب متوقف',
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/restaurants/settings — update branch settings
router.put('/settings', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branchId = req.query.branchId as string || req.branchId!;
    const branch = await prisma.branch.update({
      where: { id: branchId },
      data: req.body,
    });
    res.json(branch);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
