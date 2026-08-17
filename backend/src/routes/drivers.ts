import { Router } from 'express';
import { resolveBranchId } from './_helpers';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// GET /api/drivers?branchId=xxx
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const drivers = await prisma.driver.findMany({
      where: { branchId, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json(drivers);
  } catch (err: any) {
    console.error('GET /drivers:', err);
    return fail(res, err, 'routes/drivers GET /');
  }
});

// GET /api/drivers/with-stats?branchId=xxx
// Returns drivers with aggregate stats (delivery count & collected amount).
// Stats are computed client-side from the local SQLite orders table since
// the backend does not persist individual Order records.
router.get('/with-stats', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const drivers = await prisma.driver.findMany({
      where: { branchId, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json(
      drivers.map((d) => ({
        ...d,
        totalDeliveries: 0,
        totalCollected: 0,
      })),
    );
  } catch (err: any) {
    console.error('GET /drivers/with-stats:', err);
    return fail(res, err, 'routes/drivers GET /with-stats');
  }
});

export default router;
