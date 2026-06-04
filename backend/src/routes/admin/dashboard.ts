import { Router } from 'express';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/admin/dashboard
router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const todayStart = new Date();
    todayStart.setHours(0, 0, 0, 0);

    const [orders, completedOrders, todayCount] = await Promise.all([
      prisma.order.findMany({ select: { total: true, status: true, createdAt: true } }),
      prisma.order.count({ where: { status: 'completed' } }),
      prisma.order.count({ where: { createdAt: { gte: todayStart } } }),
    ]);

    const totalRevenue = orders.reduce((s, o) => s + o.total, 0);
    const todayRevenue = orders
      .filter(o => o.createdAt >= todayStart)
      .reduce((s, o) => s + o.total, 0);

    res.json({
      totalOrders: orders.length,
      completedOrders,
      todayOrders: todayCount,
      totalRevenue,
      todayRevenue,
    });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
