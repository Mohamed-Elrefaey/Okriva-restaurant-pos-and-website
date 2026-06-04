import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// GET /api/pos/users
router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bId = req.query.branchId || req.branchId;
    const users = await prisma.user.findMany({
      where: { branchId: bId as string, isActive: true },
      select: { id: true, name: true, role: true, isActive: true, branchId: true },
      orderBy: { name: 'asc' },
    });
    res.json(users);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// POST /api/pos/users
router.post('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    const bcrypt = await import('bcryptjs');
    const pinHash = await bcrypt.hash(req.body.pin || '1234', 10);
    const user = await prisma.user.create({
      data: {
        restaurantId: req.restaurantId!,
        branchId: req.body.branchId || req.branchId!,
        name: req.body.name,
        role: req.body.role || 'cashier',
        pinHash,
      },
      select: { id: true, name: true, role: true, isActive: true },
    });
    res.status(201).json(user);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// PUT /api/pos/users/:id
router.put('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const data: any = {};
    if (req.body.name) data.name = req.body.name;
    if (req.body.role) data.role = req.body.role;
    if (req.body.isActive !== undefined) data.isActive = req.body.isActive;
    if (req.body.pin) {
      const bcrypt = await import('bcryptjs');
      data.pinHash = await bcrypt.hash(req.body.pin, 10);
    }
    const user = await prisma.user.update({
      where: { id: req.params.id },
      data,
      select: { id: true, name: true, role: true, isActive: true },
    });
    res.json(user);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

// DELETE /api/pos/users/:id (soft delete)
router.delete('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.user.update({
      where: { id: req.params.id },
      data: { isActive: false },
    });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

export default router;
