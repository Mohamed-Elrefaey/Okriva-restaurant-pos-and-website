import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';

const prisma = new PrismaClient();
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
    return res.status(500).json({ error: err.message });
  }
});

export default router;
