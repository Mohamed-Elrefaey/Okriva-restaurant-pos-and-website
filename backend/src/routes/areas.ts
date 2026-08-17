import { Router } from 'express';
import { resolveBranchId } from './_helpers';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// GET /api/areas?branchId=xxx
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(areas);
  } catch (err: any) {
    console.error('GET /areas:', err);
    return fail(res, err, 'routes/areas GET /');
  }
});

export default router;
