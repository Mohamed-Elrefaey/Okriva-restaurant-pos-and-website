import { Router, Request } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

function isAuthenticated(req: Request): boolean {
  const header = req.headers.authorization ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
  if (token) {
    try {
      const jwt = require('jsonwebtoken');
      jwt.verify(token, process.env.JWT_SECRET ?? 'dev-secret-change-me');
      return true;
    } catch {}
  }
  const apiKey = (req.headers['x-api-key'] as string | undefined)?.trim();
  if (apiKey) return true;
  return false;
}

router.get('/', async (req: Request, res) => {
  if (!isAuthenticated(req)) return res.status(401).json({ error: 'Unauthorized' });
  try {
    let { restaurantId } = req.query as { restaurantId?: string };
    if (!restaurantId) {
      const r = await prisma.restaurant.findFirst();
      restaurantId = r?.id;
    }
    if (!restaurantId) return res.json([]);

    const branches = await prisma.branch.findMany({
      where: { restaurantId },
      orderBy: { name: 'asc' },
    });
    res.json(branches);
  } catch (err: any) {
    console.error('GET /api/admin/branches error:', err);
    res.status(500).json({ error: err.message });
  }
});

export default router;
