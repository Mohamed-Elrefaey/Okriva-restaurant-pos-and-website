import { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';

export interface AuthRequest extends Request {
  user?: {
    name: string;
    role: 'admin';
    restaurantId?: string;
    branchId?: string;
  };
}

const SECRET = process.env.JWT_SECRET ?? 'dev-secret-change-me';

export function signToken(payload: Record<string, unknown>): string {
  return jwt.sign(payload, SECRET, { expiresIn: '24h' });
}

export function requireAuth(
  req: AuthRequest,
  res: Response,
  next: NextFunction,
): void {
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
