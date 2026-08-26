import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { hashSecret } from '../../password';
import { requireRoles, type AuthRequest } from '../../middleware/auth';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

// ── No-auth user sync endpoint (MUST be registered before posOrApiKey) ───────
// Returns all active users with bcrypt pin hashes for POS first-install sync.
// No JWT or API key required — safe because:
//   1. bcrypt hashes are one-way (can't reverse to PIN)
//   2. This system runs on a private LAN only
router.get('/for-offline', requireRoles('ADMIN', 'DEVELOPER', 'MANAGER'), async (_req, res) => {
  try {
    const anyBranch = await prisma.branch.findFirst({
      where: { isActive: true },
      select: { restaurantId: true },
      orderBy: { name: 'asc' },
    });
    if (!anyBranch) return res.json([]);
    const users = await prisma.user.findMany({
      where: {
        branch: { restaurantId: anyBranch.restaurantId },
        isActive: true,
      },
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
    return res.json(users.map(u => ({
      id:       u.id,
      name:     u.name,
      role:     u.role,
      pin:      u.pin,
      branchId: u.branchId ?? '',
      phone:    u.phone ?? '',
      isActive: u.isActive,
    })));
  } catch (err: any) {
    console.error('GET /api/pos/users/for-offline error:', err);
    return fail(res, err, 'routes/pos/users GET /for-offline');
  }
});

async function restaurantIdFromReq(req: AuthRequest): Promise<string | null> {
  if (req.user?.restaurantId) return req.user.restaurantId;
  const branchId = req.user?.branchId;
  if (branchId) {
    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { restaurantId: true },
    });
    return branch?.restaurantId ?? null;
  }
  const anyBranch = await prisma.branch.findFirst({
    where: { isActive: true },
    select: { restaurantId: true },
    orderBy: { name: 'asc' },
  });
  return anyBranch?.restaurantId ?? null;
}

router.get('/', async (req: AuthRequest, res) => {
  try {
    const rid = await restaurantIdFromReq(req);
    if (!rid) return res.json([]);
    const users = await prisma.user.findMany({
      where: {
        branch: { restaurantId: rid },
      },
      select: {
        id: true,
        name: true,
        role: true,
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
    console.error('GET /api/pos/users error:', err);
    fail(res, err, 'routes/pos/users GET /');
  }
});

router.get('/offline-sync', requireRoles('ADMIN', 'DEVELOPER', 'MANAGER'), async (req: AuthRequest, res) => {
  try {
    const rid = await restaurantIdFromReq(req);
    if (!rid) return res.json({ cashiers: [] });
    const users = await prisma.user.findMany({
      where: {
        branch: { restaurantId: rid },
      },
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
    res.json({ cashiers: users });
  } catch (err: any) {
    console.error('GET /api/pos/users/offline-sync error:', err);
    fail(res, err, 'routes/pos/users GET /offline-sync');
  }
});

router.post('/', async (req: AuthRequest, res) => {
  try {
    const { name, pin, role, branchId, phone, isActive } = req.body || {};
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
    console.error('POST /api/pos/users error:', err);
    fail(res, err, 'routes/pos/users POST /');
  }
});

router.put('/:id', async (req: AuthRequest, res) => {
  try {
    const { name, pin, role, branchId, phone, isActive } = req.body || {};
    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });

    const data: Record<string, unknown> = {};
    if (name !== undefined) data.name = name;
    if (role !== undefined) data.role = role;
    if (branchId !== undefined) data.branchId = branchId || null;
    if (phone !== undefined) data.phone = phone || null;
    if (isActive !== undefined) data.isActive = isActive;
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
    console.error('PUT /api/pos/users/:id error:', err);
    fail(res, err, 'routes/pos/users PUT /:id');
  }
});

router.delete('/:id', async (req: AuthRequest, res) => {
  try {
    const existing = await prisma.user.findUnique({ where: { id: req.params.id } });
    if (!existing) return res.status(404).json({ error: 'User not found' });
    await prisma.user.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    console.error('DELETE /api/pos/users/:id error:', err);
    fail(res, err, 'routes/pos/users DELETE /:id');
  }
});

export default router;
