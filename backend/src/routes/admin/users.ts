import { Router, Request } from 'express';
import bcrypt from 'bcryptjs';
import { hashSecret } from '../../password';
import jwt from 'jsonwebtoken';
import { getSession } from '../../session';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

const JWT_SECRET = process.env.JWT_SECRET ?? '';

async function resolveRestaurantId(req: Request): Promise<string | null> {
  const session = getSession(req.cookies?.admin_session);
  if (session) return null;

  const apiKey = (req.headers['x-api-key'] as string | undefined)?.trim();
  if (apiKey) {
    const branch = await prisma.branch.findFirst({
      where: { apiKey, isActive: true },
      select: { restaurantId: true },
    });
    if (branch) return branch.restaurantId;
  }

  const header = req.headers.authorization ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (token) {
    try {
      const decoded = jwt.verify(token, JWT_SECRET) as any;
      return decoded.restaurantId ?? null;
    } catch {}
  }

  return null;
}

function isAuthenticated(req: Request): boolean {
  if (getSession(req.cookies?.admin_session)) return true;

  const apiKey = (req.headers['x-api-key'] as string | undefined)?.trim();
  if (apiKey) return true;

  const header = req.headers.authorization ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (token) {
    try {
      jwt.verify(token, JWT_SECRET);
      return true;
    } catch {}
  }

  return false;
}

router.get('/', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    const rid = await resolveRestaurantId(req);
    // Include users with no branch (admin accounts) AND users belonging to
    // branches in this restaurant. Skip restaurant filter when rid is null.
    const baseWhere = rid
      ? {
          OR: [
            { branch: { restaurantId: rid } },
            { branchId: null },
          ],
        }
      : {};
    const users = await prisma.user.findMany({
      where: {
        ...baseWhere,
        NOT: { role: 'DEVELOPER' },
      },
      select: {
        id: true,
        name: true,
        role: true,
        pin: true,
        branchId: true,
        phone: true,
        isActive: true,
        serial: true,
        createdAt: true,
        updatedAt: true,
      },
      orderBy: [{ role: 'asc' }, { name: 'asc' }],
    });
    res.json(users);
  } catch (err: any) {
    console.error('GET /api/admin/users error:', err);
    fail(res, err, 'routes/admin/users GET /');
  }
});

router.get('/offline-sync', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    const rid = await resolveRestaurantId(req);
    const baseWhere = rid
      ? { OR: [{ branch: { restaurantId: rid } }, { branchId: null }] }
      : {};
    console.log(`[offline-sync] rid=${rid}, where=${JSON.stringify(baseWhere)}`);
    const users = await prisma.user.findMany({
      where: baseWhere,
      select: {
        id: true,
        name: true,
        role: true,
        pin: true,
        branchId: true,
        phone: true,
        isActive: true,
      },
      orderBy: [{ role: 'asc' }, { name: 'asc' }],
    });
    console.log(`[offline-sync] found ${users.length} users`);
    res.json({ cashiers: users });
  } catch (err: any) {
    console.error('GET /api/admin/users/offline-sync error:', err);
    fail(res, err, 'routes/admin/users GET /offline-sync');
  }
});

router.post('/', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    const { name, pin, role, branchId, phone, isActive } = req.body || {};
    if (!name || !pin) {
      return res.status(400).json({ error: 'Name and PIN are required' });
    }
    if (!/^\d{4,6}$/.test(String(pin))) {
      return res.status(400).json({ error: 'PIN must be 4-6 digits' });
    }
    if (role === 'DEVELOPER') {
      return res.status(403).json({ error: 'Cannot create DEVELOPER via admin endpoint' });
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
    console.error('POST /api/admin/users error:', err);
    fail(res, err, 'routes/admin/users POST /');
  }
});

router.put('/:id', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    const { name, pin, role, branchId, phone, isActive } = req.body || {};

    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });

    if (existing.role === 'DEVELOPER') {
      return res.status(403).json({ error: 'Cannot modify DEVELOPER via admin endpoint' });
    }

    const session = getSession(req.cookies?.admin_session);
    const data: Record<string, unknown> = {};
    if (name !== undefined) data.name = name;
    if (role !== undefined) {
      if (role === 'DEVELOPER') {
        return res.status(403).json({ error: 'Cannot set DEVELOPER role via admin endpoint' });
      }
      data.role = role;
    }
    if (branchId !== undefined) data.branchId = branchId || null;
    if (phone !== undefined) data.phone = phone || null;
    if (isActive !== undefined) {
      data.isActive = isActive;
    }
    if (pin) {
      if (!/^\d{4,6}$/.test(String(pin))) {
        return res.status(400).json({ error: 'PIN must be 4-6 digits' });
      }
      data.pin = await hashSecret(String(pin));
    }

    const user = await prisma.user.update({
      where: { id: req.params.id },
      data,
    });
    const { pin: _ignore, ...safe } = user;
    void _ignore;
    res.json(safe);
  } catch (err: any) {
    console.error('PUT /api/admin/users/:id error:', err);
    fail(res, err, 'routes/admin/users PUT /:id');
  }
});

router.delete('/:id', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    const session = getSession(req.cookies?.admin_session);
    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });

    if (existing.role === 'DEVELOPER') {
      return res.status(403).json({ error: 'لا يمكن حذف المطور من هذه الواجهة' });
    }

    if (session && req.params.id === session.userId) {
      return res.status(400).json({ error: 'لا يمكن حذف حسابك الخاص' });
    }
    if (existing.role === 'ADMIN') {
      const adminCount = await prisma.user.count({ where: { role: 'ADMIN' } });
      if (adminCount <= 1) {
        return res.status(400).json({ error: 'لا يمكن حذف آخر أدمن في النظام' });
      }
    }

    await prisma.user.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    console.error('DELETE /api/admin/users/:id error:', err);
    fail(res, err, 'routes/admin/users DELETE /:id');
  }
});

export default router;
