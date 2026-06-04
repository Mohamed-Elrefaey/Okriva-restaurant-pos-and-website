import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';

const prisma = new PrismaClient();
const router = Router();

// GET /api/extras?branchId=xxx
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);
    const extras = await prisma.globalExtra.findMany({
      where: { branchId, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json(extras);
  } catch (err: any) {
    console.error('GET /extras:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
