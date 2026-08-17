import { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '../db';
import { fail } from '../http-errors';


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

/** Attach the branch identified by an API key, or null when it doesn't match. */
async function branchForApiKey(apiKey: string) {
  return prisma.branch.findFirst({
    where:  { apiKey, isActive: true },
    select: { id: true, restaurantId: true, apiKey: true },
  });
}

/**
 * Dual auth for the POS: accept EITHER a JWT (Authorization: Bearer …) OR an
 * API key (X-Api-Key: qs_…). API keys never expire, so the POS keeps syncing
 * even when its 24h JWT has lapsed — which previously caused the cascade of
 * 401s on every bulk-sync after re-login.
 *
 * **The JWT wins whenever it is present and valid.** The POS sends both headers
 * on every request, and this used to check the API key first and stamp
 * `role: 'admin'` on the request without ever looking at the token. Because the
 * key is stored per *branch* and is sent no matter who is signed in, any
 * cashier session — or anyone who read the key off the machine — was treated as
 * an administrator by `requireRoles`, which made the client-side role checks on
 * admin screens decorative. Reading the token first means a signed-in user is
 * judged by their own role.
 *
 * The key still authenticates on its own when no token is sent (or the token has
 * expired), which is what keeps unattended sync working. That path is a device
 * credential: possession of the machine still implies branch-level access, so
 * this closes the "wrong signed-in user" hole, not the "stolen key" one. Scoping
 * key-only auth down to a device role needs the POS-side endpoint work noted in
 * the audit and is deliberately not bundled here.
 */
export async function posOrApiKey(
  req: AuthRequest,
  res: Response,
  next: NextFunction,
): Promise<void> {
  const apiKey = (req.headers['x-api-key'] as string | undefined)?.trim();
  const header = req.headers.authorization ?? '';
  const token  = header.startsWith('Bearer ') ? header.slice(7).trim() : '';

  // 1. A usable token identifies a real user — always prefer it.
  if (token && SECRET) {
    try {
      const decoded = jwt.verify(token, SECRET) as any;
      req.user = {
        name:         decoded.name,
        role:         decoded.role ?? 'admin',
        restaurantId: decoded.restaurantId,
        branchId:     decoded.branchId,
      };
      // Still attach the branch when a key came along, so handlers that read
      // req.branch (POS sync) behave exactly as before.
      if (apiKey) {
        try {
          const branch = await branchForApiKey(apiKey);
          if (branch) req.branch = branch;
        } catch (e) {
          console.error('posOrApiKey: branch lookup failed', e);
        }
      }
      next();
      return;
    } catch {
      // Expired or malformed — fall through to the API key so that sync
      // survives token expiry, which is the whole reason keys exist.
    }
  }

  // 2. No usable token: authenticate the device by its branch key.
  if (apiKey) {
    try {
      const branch = await branchForApiKey(apiKey);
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
      fail(res, e, 'middleware/auth');
      return;
    }
  }

  // 3. Neither credential — let requireAuth produce the right 401/503.
  requireAuth(req, res, next);
}
