import { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

export interface AuthRequest extends Request {
  user?: {
    name: string;
    role: string;
    restaurantId?: string;
    branchId?: string;
  };
  branch?: { id: string; restaurantId: string; apiKey: string };
}

const SECRET = process.env.JWT_SECRET ?? '';

export function signToken(payload: Record<string, unknown>): string {
  if (!SECRET) throw new Error('JWT_SECRET must be configured');
  return jwt.sign(payload, SECRET, { expiresIn: '24h' });
}

export function requireAuth(
  req: AuthRequest,
  res: Response,
  next: NextFunction,
): void {
  if (!SECRET) {
    res.status(503).json({ error: 'Authentication is not configured' });
    return;
  }
  const header = req.headers.authorization ?? '';
  const token  = header.startsWith('Bearer ') ? header.slice(7).trim() : '';

  if (!token) {
    res.status(401).json({ error: 'Missing Authorization header' });
    return;
  }

  try {
    const decoded = jwt.verify(token, SECRET) as any;
    req.user = {
      name:         decoded.name,
      role:         decoded.role ?? 'admin',
      restaurantId: decoded.restaurantId,
      branchId:     decoded.branchId,
    };
    next();
  } catch {
    res.status(401).json({ error: 'Invalid or expired token' });
  }
}

/** Require an authenticated user with one of the supplied application roles. */
export function requireRoles(...allowedRoles: string[]) {
  const allowed = new Set(allowedRoles.map((role) => role.toUpperCase()));
  return (req: AuthRequest, res: Response, next: NextFunction): void => {
    const checkRole = () => {
      const role = String(req.user?.role ?? '').toUpperCase();
      if (!allowed.has(role)) {
        res.status(403).json({ error: 'Insufficient permissions' });
        return;
      }
      next();
    };
    if (req.user) {
      checkRole();
      return;
    }
    requireAuth(req, res, checkRole);
  };
}

/**
 * Dual auth for POS sync: accept EITHER a JWT (Authorization: Bearer …) OR an
 * API key (X-Api-Key: qs_…). API keys never expire, so the POS keeps syncing
 * even when its 24h JWT has lapsed — which previously caused the cascade of
 * 401s on every bulk-sync after re-login.
 */
export async function posOrApiKey(
  req: AuthRequest,
  res: Response,
  next: NextFunction,
): Promise<void> {
  const apiKey = (req.headers['x-api-key'] as string | undefined)?.trim();
  if (apiKey) {
    try {
      const branch = await prisma.branch.findFirst({
        where: { apiKey, isActive: true },
        select: { id: true, restaurantId: true, apiKey: true },
      });
      if (!branch) {
        res.status(401).json({ error: 'Invalid API key' });
        return;
      }
      req.branch = branch;
      req.user = {
        name:         'pos',
        role:         'admin',
        restaurantId: branch.restaurantId,
        branchId:     branch.id,
      };
      next();
      return;
    } catch (e: any) {
      console.error('posOrApiKey:', e);
      res.status(500).json({ error: e.message });
      return;
    }
  }
  // No API key: fall through to JWT.
  requireAuth(req, res, next);
}
