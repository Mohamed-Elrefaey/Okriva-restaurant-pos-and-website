import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { hashSecret } from '../password';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// POST /api/setup/first-user — create the very first user (must be DEVELOPER).
// Only works when User table has 0 rows.
router.post('/first-user', async (req, res) => {
  try {
    const { name, pin, phone } = req.body || {};

    const userCount = await prisma.user.count();
    if (userCount > 0) {
      return res.status(403).json({
        error: 'Users already exist. This endpoint is for initial setup only.',
      });
    }

    if (!name || !pin) {
      return res.status(400).json({ error: 'Name and PIN are required' });
    }
    if (!/^\d{4,6}$/.test(String(pin))) {
      return res.status(400).json({ error: 'PIN must be 4-6 digits' });
    }

    const hash = await hashSecret(String(pin));
    const user = await prisma.user.create({
      data: {
        name,
        pin: hash,
        role: 'DEVELOPER',
        isActive: true,
        isSystem: true,
        phone: phone || null,
      },
    });

    res.status(201).json({
      id: user.id,
      name: user.name,
      role: user.role,
      message: 'First user created successfully',
    });
  } catch (err: any) {
    console.error('POST /api/setup/first-user error:', err);
    fail(res, err, 'routes/setup POST /first-user');
  }
});

export default router;
