import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';

const prisma = new PrismaClient();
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
    return res.status(500).json({ error: err.message });
  }
});

export default router;
