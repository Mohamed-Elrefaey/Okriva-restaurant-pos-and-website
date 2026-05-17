import { Router } from 'express';
import { AuthRequest } from '../middleware/auth';
import { prisma } from '../index';

const router = Router();

// Start cashier session
router.post('/open', async (req: AuthRequest, res) => {
  try {
    const { userId, openingBalance } = req.body;

    // Check for open session
    const existingSession = await prisma.cashierSession.findFirst({
      where: { userId, status: 'OPEN', branchId: req.branchId! },
    });

    if (existingSession) {
      return res.status(400).json({ error: 'يوجد جلسة مفتوحة بالفعل' });
    }

    const session = await prisma.cashierSession.create({
      data: {
        userId,
        openingBalance,
        status: 'OPEN',
        branchId: req.branchId!,
      },
      include: { user: { select: { name: true } } },
    });

    res.json(session);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في فتح الجلسة' });
  }
});

// Get current open session
router.get('/current', async (req: AuthRequest, res) => {
  try {
    const { userId } = req.query;
    if (!userId) {
      return res.status(400).json({ error: 'معرف المستخدم مطلوب' });
    }

    const session = await prisma.cashierSession.findFirst({
      where: { userId: userId as string, status: 'OPEN', branchId: req.branchId! },
      include: { user: { select: { name: true } } },
    });

    res.json(session);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الجلسة' });
  }
});

// Close cashier session
router.post('/close', async (req: AuthRequest, res) => {
  try {
    const { sessionId, closingBalance, notes } = req.body;

    const session = await prisma.cashierSession.findUnique({
      where: { id: sessionId },
      include: {
        user: true,
      },
    });

    if (!session) {
      return res.status(404).json({ error: 'الجلسة غير موجودة' });
    }

    if (session.branchId !== req.branchId) {
      return res.status(403).json({ error: 'لا يمكن إغلاق جلسة من مطعم آخر' });
    }

    if (session.status !== 'OPEN') {
      return res.status(400).json({ error: 'الجلسة مغلقة بالفعل' });
    }

    // Calculate expected amount from orders linked to this session
    const sessionOrders = await prisma.order.findMany({
      where: {
        sessionId: sessionId,
        isPaid: true,
      },
    });

    const expectedAmount = sessionOrders.reduce((sum, order) => sum + order.total, 0) + session.openingBalance;
    const difference = closingBalance - expectedAmount;

    const updatedSession = await prisma.cashierSession.update({
      where: { id: sessionId },
      data: {
        closedAt: new Date(),
        closingBalance,
        expectedAmount,
        difference,
        notes,
        status: 'CLOSED',
      },
    });

    res.json({
      ...updatedSession,
      expectedAmount,
      difference,
      orderCount: sessionOrders.length,
    });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في إغلاق الجلسة' });
  }
});

// Get session history
router.get('/history', async (req: AuthRequest, res) => {
  try {
    const { userId, startDate, endDate, limit = 30 } = req.query;
    const where: any = { status: 'CLOSED', branchId: req.branchId! };

    if (userId) where.userId = userId as string;
    if (startDate || endDate) {
      where.closedAt = {};
      if (startDate) where.closedAt.gte = new Date(startDate as string);
      if (endDate) where.closedAt.lte = new Date(endDate as string);
    }

    const sessions = await prisma.cashierSession.findMany({
      where,
      include: { user: { select: { name: true } } },
      orderBy: { closedAt: 'desc' },
      take: Number(limit),
    });

    res.json(sessions);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب سجل الجلسات' });
  }
});

export default router;
