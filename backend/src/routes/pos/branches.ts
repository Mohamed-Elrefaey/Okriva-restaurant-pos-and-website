import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, requireAdmin, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/branches
router.get('/', requireAuth, async (_req: AuthRequest, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      include: { restaurant: { select: { id: true, name: true, slug: true } } },
      orderBy: { isMain: 'desc' },
    });
    res.json(branches);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/branches/:id
router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branch = await prisma.branch.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(branch);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
