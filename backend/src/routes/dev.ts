import { Router } from 'express';
import { prisma } from '../index';

const router = Router();

// GET /api/dev/branches - All active branches (single restaurant)
router.get('/branches', async (_req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
      orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
    });
    res.json(branches);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الفروع' });
  }
});

// PUT /api/dev/branches/:branchId/users/:userId/pin - Reset branch user PIN
router.put('/branches/:branchId/users/:userId/pin', async (req, res) => {
  try {
    const { pin } = req.body;
    if (!pin || !/^\d{4}$/.test(pin)) {
      return res.status(400).json({ error: 'الرقم السري يجب أن يكون 4 أرقام' });
    }
    const user = await prisma.user.update({
      where: { id: req.params.userId, branchId: req.params.branchId },
      data: { pin },
      select: { id: true, name: true, role: true },
    });
    res.json({ success: true, user, pin });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// GET /api/dev/cleanup-areas?restaurantId=X&prefix=test
// Lists or removes areas whose nameAr starts with a given prefix (default: 0). Disabled in production.
router.get('/cleanup-areas', async (req, res) => {
  if (process.env.NODE_ENV === 'production') {
    return res.status(403).json({ error: 'غير متاح في بيئة الإنتاج' });
  }
  try {
    const { restaurantId, prefix, dryRun } = req.query;
    const where: any = {};
    if (restaurantId) {
      where.branch = { restaurantId: restaurantId as string };
    }
    if (prefix) {
      where.nameAr = { startsWith: prefix as string };
    }
    if (dryRun !== 'false') {
      const areas = await prisma.area.findMany({
        where,
        select: { id: true, nameAr: true, branch: { select: { nameAr: true } } },
        orderBy: { nameAr: 'asc' },
      });
      return res.json({ count: areas.length, dryRun: true, areas });
    }
    const areas = await prisma.area.findMany({ where, select: { id: true } });
    const ids = areas.map((a) => a.id);
    await prisma.area.deleteMany({ where: { id: { in: ids } } });
    res.json({ deleted: ids.length, dryRun: false });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

export default router;
