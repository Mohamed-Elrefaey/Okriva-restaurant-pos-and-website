import { Request, Response, NextFunction } from 'express';
import jwt from 'jsonwebtoken';
import { prisma } from '../index';

const JWT_SECRET = (() => {
  const s = process.env.JWT_SECRET;
  if (!s || s.length < 64) {
    throw new Error(
      'JWT_SECRET is missing or too short (minimum 64 chars). ' +
      'Generate one with: node -e "console.log(require(\'crypto\').randomBytes(64).toString(\'hex\'))"'
    );
  }
  return s;
})();
const isProduction = process.env.NODE_ENV === 'production';

export interface AuthRequest extends Request {
  user?: {
    id: string;
    role: string;
    branchId?: string;
    restaurantId?: string;
    branchSlug?: string;
    restaurantSlug?: string;
    name?: string;
  };
  userId?: string;
  userRole?: string;
  branchId?: string;
  restaurantId?: string; // kept for inline index.ts routes backward compat
  branchSlug?: string;
  restaurantSlug?: string;
}

function extractToken(req: AuthRequest): string | null {
  const authHeader = req.headers.authorization;
  if (authHeader) {
    const parts = authHeader.split(' ');
    if (parts.length === 2 && parts[0].toLowerCase() === 'bearer') return parts[1];
    return authHeader.replace('Bearer ', '');
  }
  if (req.query?.token && typeof req.query.token === 'string') return req.query.token;
  if ((req as any).cookies?.token) return (req as any).cookies.token;
  return null;
}

function setUserFromToken(req: AuthRequest, token: string): boolean {
  try {
    const decoded = jwt.verify(token, JWT_SECRET) as any;
    const userId = decoded.id || decoded.userId || '';
    const branchId = decoded.branchId || decoded.restaurantId || ''; // fallback for old tokens

    req.user = {
      id: userId,
      role: decoded.role,
      branchId,
      restaurantId: decoded.restaurantId || branchId,
      branchSlug: decoded.branchSlug || decoded.restaurantSlug,
      restaurantSlug: decoded.restaurantSlug,
      name: decoded.name,
    };
    req.userId = userId;
    req.userRole = decoded.role;
    req.branchId = branchId;
    req.restaurantId = decoded.restaurantId || branchId;
    req.branchSlug = decoded.branchSlug || decoded.restaurantSlug;
    req.restaurantSlug = decoded.restaurantSlug;
    return true;
  } catch {
    return false;
  }
}

async function checkBranchActive(branchId: string | undefined): Promise<boolean> {
  if (!branchId) return true;
  try {
    const branch = await prisma.branch.findUnique({
      where: { id: branchId },
      select: { isActive: true },
    });
    return branch?.isActive !== false;
  } catch {
    return true;
  }
}

export async function requireAuth(req: AuthRequest, res: Response, next: NextFunction) {
  const token = extractToken(req);
  if (!token) {
    if (!isProduction) console.log('⚠️ No token provided — returning 401');
    return res.status(401).json({ error: 'غير مصرح - لا يوجد رمز دخول', code: 'NO_TOKEN' });
  }

  const decoded = setUserFromToken(req, token);
  if (!decoded) {
    if (!isProduction) console.log('⚠️ Invalid token');
    return res.status(401).json({ error: 'غير مصرح - رمز دخول غير صالح', code: 'INVALID_TOKEN' });
  }

  // Admin can switch branch via X-Branch-ID header
  if ((req.userRole || '').toLowerCase() === 'admin') {
    const overrideBranchId = req.headers['x-branch-id'] as string | undefined;
    if (overrideBranchId && overrideBranchId !== req.branchId) {
      const targetBranch = await prisma.branch.findUnique({
        where: { id: overrideBranchId },
        select: { id: true, restaurantId: true, isActive: true },
      }).catch(() => null);
      if (targetBranch && targetBranch.restaurantId === req.restaurantId && targetBranch.isActive) {
        req.branchId = overrideBranchId;
        if (req.user) req.user.branchId = overrideBranchId;
      }
    }
  }

  const isActive = await checkBranchActive(req.branchId);
  if (!isActive) {
    return res.status(403).json({ error: 'الفرع متوقف حالياً.', code: 'BRANCH_INACTIVE' });
  }

  if (!isProduction) {
    console.log(`✅ Auth OK — user:${req.userId} role:${req.userRole} branch:${req.branchId}`);
  }

  next();
}

export async function requireAdmin(req: AuthRequest, res: Response, next: NextFunction) {
  const token = extractToken(req);
  if (!token) {
    return res.status(401).json({ error: 'غير مصرح - لا يوجد رمز دخول', code: 'NO_TOKEN' });
  }

  const decoded = setUserFromToken(req, token);
  if (!decoded) {
    return res.status(401).json({ error: 'غير مصرح - رمز دخول غير صالح', code: 'INVALID_TOKEN' });
  }

  const role = (req.userRole || '').toLowerCase();
  if (role !== 'admin') {
    return res.status(403).json({ error: 'هذه الميزة متاحة للمدير فقط' });
  }

  // Admin branch switching via X-Branch-ID header
  const overrideBranchId = req.headers['x-branch-id'] as string | undefined;
  if (overrideBranchId && overrideBranchId !== req.branchId) {
    const targetBranch = await prisma.branch.findUnique({
      where: { id: overrideBranchId },
      select: { id: true, restaurantId: true, isActive: true },
    }).catch(() => null);
    if (targetBranch && targetBranch.restaurantId === req.restaurantId && targetBranch.isActive) {
      req.branchId = overrideBranchId;
      if (req.user) req.user.branchId = overrideBranchId;
    }
  }

  const isActive = await checkBranchActive(req.branchId);
  if (!isActive) {
    return res.status(403).json({ error: 'الفرع متوقف حالياً.', code: 'BRANCH_INACTIVE' });
  }

  if (!isProduction) {
    console.log(`✅ Admin OK — user:${req.userId} branch:${req.branchId}`);
  }

  next();
}

export async function optionalAuth(req: AuthRequest, res: Response, next: NextFunction) {
  const token = extractToken(req);
  if (token) setUserFromToken(req, token);
  next();
}

export default requireAuth;
