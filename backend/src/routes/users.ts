import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import jwt from 'jsonwebtoken';

const prisma = new PrismaClient();
const router = Router();
const JWT_SECRET = process.env.JWT_SECRET ?? 'dev-secret-change-me';

function resolveUserId(req: any): string | null {
  try {
    const header = req.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    if (!token) return null;
    const decoded = jwt.verify(token, JWT_SECRET) as any;
    return decoded.userId || decoded.id || null;
  } catch {
    return null;
  }
}

// GET /api/users/me/status — returns the current user's active status
// Used by the POS client as a fallback to detect if user was disabled
router.get('/me/status', (req: any, res) => {
  const userId = resolveUserId(req);
  if (!userId) {
    return res.status(401).json({ error: 'Unauthorized' });
  }
  (async () => {
    try {
      const user = await prisma.user.findUnique({
        where: { id: userId },
        select: { id: true, name: true, role: true, isActive: true },
      });
      if (!user) {
        return res.status(404).json({ error: 'User not found' });
      }
      res.json({ isActive: user.isActive, role: user.role, name: user.name });
    } catch (err: any) {
      console.error('GET /api/users/me/status error:', err);
      res.status(500).json({ error: err.message });
    }
  })();
});

export default router;
