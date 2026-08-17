import { Router } from 'express';
import { resolveBranchId } from './_helpers';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// GET /api/categories?branchId=xxx
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const categories = await prisma.category.findMany({
      where: { branchId },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    const withOrder = categories.map((c) => ({ ...c, orderIndex: c.displayOrder }));
    return res.json(withOrder);
  } catch (err: any) {
    console.error('GET /categories:', err);
    return fail(res, err, 'routes/categories GET /');
  }
});

export default router;
