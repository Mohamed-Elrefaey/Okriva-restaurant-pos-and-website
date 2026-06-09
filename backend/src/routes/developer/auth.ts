import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcryptjs';

const prisma = new PrismaClient();
const router = Router();

/// Extracts the DEVELOPER user identity from the JWT.
function getDeveloperId(req: any): string | null {
  try {
    const header = req.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    if (!token) return null;
    const jwt = require('jsonwebtoken');
    const secret = process.env.JWT_SECRET ?? 'dev-secret-change-me';
    const decoded = jwt.verify(token, secret) as any;
    if (decoded.role === 'developer') return decoded.userId || decoded.id || null;
    return null;
  } catch {
    return null;
  }
}

function requireDeveloper(req: any, res: any, next: any): void {
  const devId = getDeveloperId(req);
  if (!devId) {
    res.status(403).json({ error: 'Developer access required' });
    return;
  }
  (req as any).developerId = devId;
  next();
}

// POST /api/developer/verify — verify developer's PIN for panel access
router.post('/verify', requireDeveloper, async (req: any, res) => {
  try {
    const { password } = req.body || {};
    if (!password) {
      return res.status(400).json({ error: 'Password is required' });
    }

    const user = await prisma.user.findUnique({
      where: { id: req.developerId as string },
    });

    if (!user) {
      return res.status(404).json({ error: 'User not found' });
    }

    const isValid = await bcrypt.compare(String(password), user.pin);
    if (!isValid) {
      return res.status(401).json({ error: 'Invalid password' });
    }

    res.json({ success: true });
  } catch (err: any) {
    console.error('POST /api/developer/verify error:', err);
    res.status(500).json({ error: err.message });
  }
});

export default router;
