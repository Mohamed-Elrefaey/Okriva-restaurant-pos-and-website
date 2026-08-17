import { Router } from 'express';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

async function resolveRestaurant(branchId?: string): Promise<{ id: string; logoUrl: string | null } | null> {
  if (branchId) {
    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { restaurantId: true },
    });
    if (branch) {
      const r = await prisma.restaurant.findUnique({ where: { id: branch.restaurantId } });
      if (r) return { id: r.id, logoUrl: r.logoUrl };
    }
  }
  const fallback = await prisma.restaurant.findFirst({
    include: { branches: { where: { isActive: true }, orderBy: { name: 'asc' }, take: 1 } },
  });
  return fallback ? { id: fallback.id, logoUrl: fallback.logoUrl } : null;
}

// GET /api/pos/restaurants/logo?branchId=xxx
router.get('/logo', async (req, res) => {
  try {
    const branchId = (req.query?.branchId as string) || undefined;
    const restaurant = await resolveRestaurant(branchId);
    if (!restaurant) return res.status(404).json({ error: 'No restaurant found' });
    return res.json({ logoUrl: restaurant.logoUrl });
  } catch (err: any) {
    console.error('GET /restaurants/logo error:', err);
    return fail(res, err, 'routes/pos/restaurants GET /logo');
  }
});

// POST /api/pos/restaurants/logo
// Body: { logoData: string, branchId?: string }
router.post('/logo', async (req, res) => {
  try {
    const { logoData, branchId } = (req.body ?? {}) as { logoData?: string; branchId?: string };
    if (!logoData) {
      return res.status(400).json({ error: 'logoData is required' });
    }
    const restaurant = await resolveRestaurant(branchId);
    if (!restaurant) {
      return res.status(404).json({ error: 'No restaurant found' });
    }
    await prisma.restaurant.update({
      where: { id: restaurant.id },
      data: { logoUrl: logoData },
    });
    return res.json({ success: true });
  } catch (err: any) {
    console.error('POST /restaurants/logo error:', err);
    return fail(res, err, 'routes/pos/restaurants POST /logo');
  }
});

// DELETE /api/pos/restaurants/logo
// Query: ?branchId=xxx
router.delete('/logo', async (req, res) => {
  try {
    const branchId = (req.query?.branchId as string) || (req.body?.branchId as string) || undefined;
    const restaurant = await resolveRestaurant(branchId);
    if (!restaurant) {
      return res.status(404).json({ error: 'No restaurant found' });
    }
    await prisma.restaurant.update({
      where: { id: restaurant.id },
      data: { logoUrl: null },
    });
    return res.json({ success: true });
  } catch (err: any) {
    console.error('DELETE /restaurants/logo error:', err);
    return fail(res, err, 'routes/pos/restaurants DELETE /logo');
  }
});

export default router;
