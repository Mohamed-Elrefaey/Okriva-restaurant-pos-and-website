import { Response, NextFunction } from 'express';
import { prisma } from '../index';
import { AuthRequest } from './posAuth';

export async function branchSyncMiddleware(req: AuthRequest, res: Response, next: NextFunction) {
  const apiKey = req.headers['x-api-key'] as string;
  if (!apiKey) {
    return res.status(401).json({ error: 'API key required' });
  }
  const branch = await prisma.branch.findUnique({ where: { apiKey } });
  if (!branch || !branch.isActive) {
    return res.status(401).json({ error: 'Invalid API key' });
  }
  req.branchId = branch.id;
  req.restaurantId = branch.restaurantId;
  next();
}

export async function multiAuth(req: AuthRequest, res: Response, next: NextFunction) {
  const apiKey = req.headers['x-api-key'] as string;
  if (apiKey) {
    const branch = await prisma.branch.findUnique({ where: { apiKey } });
    if (branch?.isActive) {
      req.branchId = branch.id;
      req.restaurantId = branch.restaurantId;
      return next();
    }
  }
  const { requireAuth } = await import('./posAuth');
  requireAuth(req, res, next);
}
