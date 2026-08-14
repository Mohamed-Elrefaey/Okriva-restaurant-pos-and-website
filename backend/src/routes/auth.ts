import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcryptjs';
import { signToken } from '../middleware/auth';

const prisma = new PrismaClient();
const router = Router();

// POST /api/auth/login — { pin } → { token, user, restaurant, branch }
router.post('/login', async (req, res) => {
  try {
    const { pin } = (req.body ?? {}) as { pin?: string };
    const adminPin = process.env.ADMIN_PIN;
    const name     = process.env.ADMIN_NAME ?? 'الأدمن';

    if (!adminPin || !pin || pin !== adminPin) {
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
        // POS uses this for sync auth (never expires, unlike the 24h JWT).
        apiKey:             branch.apiKey,
      },
    });
  } catch (err: any) {
    console.error('login error:', err);
    return res.status(500).json({ error: err.message });
  }
});

// POST /api/auth/login-pin — { pin } → { token, user, branch }
// Validates PIN against the Prisma users table (all roles).
// Returns specific error codes for different failure modes.
router.post('/login-pin', async (req, res) => {
  try {
    const { pin } = (req.body ?? {}) as { pin?: string };
    if (!pin) {
      return res.status(400).json({ error: 'PIN is required' });
    }

    // Check if any users exist at all
    const userCount = await prisma.user.count();
    if (userCount === 0) {
      return res.status(401).json({
        error: 'NO_USERS',
        message: 'No users found. System needs initial setup.',
      });
    }

    // Find user by PIN — search ALL users (including inactive).
    // Restaurant may not exist yet (system not set up). Users with
    // branchId = null (unassigned) are always included.
    const restaurant = await prisma.restaurant.findFirst();
    const allUsers = restaurant
      ? await prisma.user.findMany({
          where: {
            OR: [
              { branch: { restaurantId: restaurant.id } },
              { branchId: null },
            ],
          },
        })
      : await prisma.user.findMany({
          where: { branchId: null },
        });

    let matchedUser: any = null;
    for (const user of allUsers) {
      if (await bcrypt.compare(pin, user.pin)) {
        matchedUser = user;
        break;
      }
    }

    // Case A: PIN matches no user at all
    if (!matchedUser) {
      return res.status(401).json({ error: 'USER_NOT_FOUND', message: 'User not found' });
    }

    // Case B: PIN matches but user is disabled
    if (!matchedUser.isActive) {
      return res.status(401).json({
        error: 'USER_DISABLED',
        message: 'User is disabled. Contact admin.',
        userId: matchedUser.id,
      });
    }

    let branch = matchedUser.branchId
      ? await prisma.branch.findUnique({ where: { id: matchedUser.branchId } })
      : restaurant
        ? await prisma.branch.findFirst({
            where: { restaurantId: restaurant.id, isActive: true },
            orderBy: { name: 'asc' },
          })
        : null;

    const token = signToken({
      userId:       matchedUser.id,
      name:         matchedUser.name,
      role:         matchedUser.role.toLowerCase(),
      restaurantId: restaurant?.id ?? null,
      branchId:     branch?.id ?? null,
    });
    const canProvisionDevice = ['ADMIN', 'DEVELOPER', 'MANAGER'].includes(
      String(matchedUser.role).toUpperCase(),
    );

    return res.json({
      token,
      user: {
        id:       matchedUser.id,
        name:     matchedUser.name,
        role:     matchedUser.role,
        pin:      matchedUser.pin,
        branchId: matchedUser.branchId,
        phone:    matchedUser.phone,
      },
      branch: branch ? {
        id:                 branch.id,
        name:               branch.name,
        nameAr:             branch.nameAr,
        acceptingWebOrders: branch.acceptingWebOrders,
        ...(canProvisionDevice && branch.apiKey ? { apiKey: branch.apiKey } : {}),
      } : null,
    });
  } catch (err: any) {
    console.error('login-pin error:', err);
    return res.status(500).json({ error: err.message });
  }
});

// GET /api/auth/me — return current server info
router.get('/me', async (_req, res) => {
  return res.json({ server: 'RestoPOS', version: '1.0' });
});

export default router;
