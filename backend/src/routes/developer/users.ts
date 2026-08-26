import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { hashSecret } from '../../password';
import { forceUserLogout } from '../../socket';
import jwt from 'jsonwebtoken';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

/// Extracts the DEVELOPER user identity from the JWT.
function getDeveloperId(req: any): string | null {
  try {
    const header = req.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    if (!token) return null;
    const secret = process.env.JWT_SECRET ?? '';
    const decoded = jwt.verify(token, secret) as any;
    if (decoded.role === 'developer') return decoded.userId || decoded.id || null;
    return null;
  } catch {
    return null;
  }
}

/// Simple auth: checks for a Bearer JWT where role === 'developer'.
function requireDeveloper(req: any, res: any, next: any): void {
  const devId = getDeveloperId(req);
  if (!devId) {
    res.status(403).json({ error: 'Developer access required' });
    return;
  }
  (req as any).developerId = devId;
  next();
}

// GET /api/developer/users — all users (DEVELOPER, ADMIN, CASHIER)
router.get('/', requireDeveloper, async (req: any, res) => {
  try {
    const users = await prisma.user.findMany({
      select: {
        id: true,
        name: true,
        role: true,
        pin: true,
        branchId: true,
        phone: true,
        isActive: true,
        isSystem: true,
        serial: true,
        createdAt: true,
        updatedAt: true,
      },
      orderBy: [{ role: 'asc' }, { name: 'asc' }],
    });
    res.json(users);
  } catch (err: any) {
    console.error('GET /api/developer/users error:', err);
    fail(res, err, 'routes/developer/users GET /');
  }
});

// POST /api/developer/users — create any user (including DEVELOPER)
router.post('/', requireDeveloper, async (req: any, res) => {
  try {
    const { name, pin, role, branchId, phone, isActive } = req.body || {};
    if (!name || !pin) {
      return res.status(400).json({ error: 'Name and PIN are required' });
    }
    if (!/^\d{4,6}$/.test(String(pin))) {
      return res.status(400).json({ error: 'PIN must be 4-6 digits' });
    }
    if (!['DEVELOPER', 'ADMIN', 'CASHIER'].includes(role)) {
      return res.status(400).json({ error: 'Invalid role' });
    }

    const hash = await hashSecret(String(pin));
    const user = await prisma.user.create({
      data: {
        name,
        pin: hash,
        role: role || 'CASHIER',
        branchId: branchId || null,
        phone: phone || null,
        isActive: isActive !== false,
      },
    });
    const { pin: _ignore, ...safe } = user;
    void _ignore;
    res.status(201).json(safe);
  } catch (err: any) {
    console.error('POST /api/developer/users error:', err);
    fail(res, err, 'routes/developer/users POST /');
  }
});

// PUT /api/developer/users/:id — update any user
router.put('/:id', requireDeveloper, async (req: any, res) => {
  try {
    const devId = req.developerId as string;
    const { name, pin, role, branchId, phone, isActive } = req.body || {};

    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });

    // Prevent developer from disabling their own account
    if (isActive === false && req.params.id === devId) {
      return res.status(403).json({ error: 'لا يمكن تعطيل حسابك الخاص' });
    }

    const data: Record<string, unknown> = {};
    if (name !== undefined) data.name = name;
    if (role !== undefined) {
      if (!['DEVELOPER', 'ADMIN', 'CASHIER'].includes(role)) {
        return res.status(400).json({ error: 'Invalid role' });
      }
      data.role = role;
    }
    if (branchId !== undefined) data.branchId = branchId || null;
    if (phone !== undefined) data.phone = phone || null;
    if (isActive !== undefined) data.isActive = isActive;
    if (pin) {
      if (!/^\d{4,6}$/.test(String(pin))) {
        return res.status(400).json({ error: 'PIN must be 4-6 digits' });
      }
      data.pin = await hashSecret(String(pin));
    }

    console.log(`[DEVELOPER] Updating user ${req.params.id}:`, JSON.stringify(data));
    const user = await prisma.user.update({
      where: { id: req.params.id },
      data,
    });
    const { pin: _ignore, ...safe } = user;
    void _ignore;

    // If disabling this user, force-logout any connected sockets
    let loggedOut = false;
    if (isActive === false) {
      loggedOut = forceUserLogout(req.params.id);
    }

    res.json({ ...safe, forceLogout: loggedOut });
  } catch (err: any) {
    console.error('PUT /api/developer/users/:id error:', err);
    fail(res, err, 'routes/developer/users PUT /:id');
  }
});

// DELETE /api/developer/users/:id — delete any user (except self, except last DEVELOPER)
router.delete('/:id', requireDeveloper, async (req: any, res) => {
  try {
    const devId = req.developerId as string;

    if (req.params.id === devId) {
      return res.status(400).json({ error: 'لا يمكن حذف حسابك الخاص' });
    }

    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });

    // Protect the last DEVELOPER in the system
    if (existing.role === 'DEVELOPER') {
      const devCount = await prisma.user.count({ where: { role: 'DEVELOPER' } });
      if (devCount <= 1) {
        return res.status(400).json({ error: 'لا يمكن حذف آخر مطور في النظام' });
      }
    }

    await prisma.user.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    console.error('DELETE /api/developer/users/:id error:', err);
    fail(res, err, 'routes/developer/users DELETE /:id');
  }
});

export default router;
