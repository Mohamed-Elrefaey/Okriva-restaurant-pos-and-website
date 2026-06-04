import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { signToken, requireAuth, AuthRequest } from '../middleware/auth';

const prisma = new PrismaClient();
const router = Router();

// POST /api/auth/login — { pin } → { token, user, restaurant, branch }
router.post('/login', async (req, res) => {
  try {
    const { pin } = (req.body ?? {}) as { pin?: string };
    const adminPin = process.env.ADMIN_PIN ?? '1234';
    const name     = process.env.ADMIN_NAME ?? 'الأدمن';

    if (!pin || pin !== adminPin) {
      return res.status(401).json({ error: 'Invalid PIN' });
    }

    const restaurant = await prisma.restaurant.findFirst();
    if (!restaurant) {
      return res.status(500).json({ error: 'No restaurant configured. Run db:seed.' });
    }
    const branch = await prisma.branch.findFirst({
      where: { restaurantId: restaurant.id, isActive: true },
      orderBy: { name: 'asc' },
    });
    if (!branch) {
      return res.status(500).json({ error: 'No active branch. Run db:seed.' });
    }

    const token = signToken({
      name,
      role:         'admin',
      restaurantId: restaurant.id,
      branchId:     branch.id,
    });

    return res.json({
      token,
      user: { name, role: 'admin' },
      restaurant: {
        id:      restaurant.id,
        name:    restaurant.name,
        nameAr:  restaurant.nameAr,
        slug:    restaurant.slug,
        logoUrl: restaurant.logoUrl,
      },
      branch: {
        id:                 branch.id,
        name:               branch.name,
        nameAr:             branch.nameAr,
        acceptingWebOrders: branch.acceptingWebOrders,
      },
    });
  } catch (err: any) {
    console.error('login error:', err);
    return res.status(500).json({ error: err.message });
  }
});

// GET /api/auth/me — verify JWT, return user
router.get('/me', requireAuth, async (req: AuthRequest, res) => {
  return res.json({ user: req.user });
});

export default router;
