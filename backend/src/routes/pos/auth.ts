import bcrypt from 'bcryptjs';
import jwt from 'jsonwebtoken';
import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();
const JWT_SECRET = process.env.JWT_SECRET || 'qss-dev-secret-2024';

// POST /api/pos/auth/login
router.post('/login', async (req, res) => {
  try {
    const { pin, branchId } = req.body;
    if (!pin) return res.status(400).json({ error: 'PIN is required' });

    const users = branchId
      ? await prisma.user.findMany({ where: { branchId, isActive: true } })
      : await prisma.user.findMany({ where: { isActive: true } });

    let matchedUser: any = null;
    for (const u of users) {
      if (await bcrypt.compare(pin, u.pinHash)) {
        matchedUser = u;
        break;
      }
    }

    if (!matchedUser) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }

    const branch = matchedUser.branchId
      ? await prisma.branch.findUnique({ where: { id: matchedUser.branchId } })
      : await prisma.branch.findFirst({ where: { isActive: true } });
    const restaurant = await prisma.restaurant.findUnique({ where: { id: matchedUser.restaurantId } });

    const token = jwt.sign(
      {
        userId: matchedUser.id,
        role: matchedUser.role,
        branchId: matchedUser.branchId ?? branch?.id,
        restaurantId: matchedUser.restaurantId,
      },
      JWT_SECRET,
      { expiresIn: '24h' }
    );

    res.json({
      token,
      user: { id: matchedUser.id, name: matchedUser.name, role: matchedUser.role },
      branch,
      restaurant,
    });
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/pos/auth/info
router.get('/info', requireAuth, async (req: AuthRequest, res) => {
  try {
    const branch = await prisma.branch.findUnique({
      where: { id: req.branchId },
      include: { restaurant: true },
    });
    res.json(branch);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export default router;
