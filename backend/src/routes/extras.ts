import { Router } from 'express';
import { resolveBranchId } from './_helpers';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// GET /api/extras?branchId=xxx
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const extras = await prisma.globalExtra.findMany({
      // Public/web-facing route — the POS reads extras from /api/admin/extras instead.
      where: { branchId, isActive: true, showOnWeb: true },
      orderBy: { name: 'asc' },
    });
    return res.json(extras);
  } catch (err: any) {
    console.error('GET /extras:', err);
    return fail(res, err, 'routes/extras GET /');
  }
});

export default router;
