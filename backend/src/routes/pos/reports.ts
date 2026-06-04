import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/reports/sales
router.get('/sales', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const { from, to } = req.query;

    const where: any = { branchId: bId as string };
    if (from || to) {
      where.createdAt = {};
      if (from) where.createdAt.gte = new Date(from as string);
      if (to) where.createdAt.lte = new Date(to as string);
    }

    const orders = await prisma.order.findMany({
      where: { ...where, status: 'completed' },
      select: { total: true, deliveryFee: true, orderType: true, createdAt: true },
    });

    const totalSales = orders.reduce((s, o) => s + o.total, 0);
    const totalDelivery = orders.reduce((s, o) => s + o.deliveryFee, 0);
    const orderCount = orders.length;

    res.json({ totalSales, totalDelivery, netSales: totalSales - totalDelivery, orderCount });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// GET /api/pos/reports/dashboard
router.get('/dashboard', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const todayStart = new Date();
    todayStart.setHours(0, 0, 0, 0);

    const [todayOrders, pendingOrders, totalOrders] = await Promise.all([
      prisma.order.findMany({
        where: { branchId: bId as string, createdAt: { gte: todayStart } },
        select: { total: true, status: true },
      }),
      prisma.order.count({
        where: { branchId: bId as string, status: { not: 'completed' } },
      }),
      prisma.order.count({ where: { branchId: bId as string } }),
    ]);

    const todaySales = todayOrders.reduce((s, o) => s + o.total, 0);
    const unpaidCount = todayOrders.filter(o => o.status !== 'completed').length;

    res.json({ todaySales, todayOrders: todayOrders.length, pendingOrders, totalOrders, unpaidCount });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
