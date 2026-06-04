import { Request, Response, NextFunction } from 'express';
import prisma from '../lib/prisma';

export interface ApiKeyRequest extends Request {
  branchId?: string;
  restaurantId?: string;
  branchApiKey?: string;
  branch?: any;
  user?: {
    id: string;
    role: string;
    branchId?: string;
    restaurantId?: string;
    branchSlug?: string;
    restaurantSlug?: string;
    name?: string;
  };
}

/**
 * Middleware that authenticates branch devices via API key.
 *
 * Accepts:
 *   Authorization: ApiKey <key>
 *   X-Api-Key: <key>
 *   X-Branch-ID: <branchId> (optional, for multi-branch routing)
 *   Query: ?apiKey=<key>
 *
 * Single restaurant behaviour: if X-Branch-ID is provided but the branch
 * doesn't exist, we still accept any valid API key and resolve the branch
 * from the key itself (not the requested ID).  This lets POS devices push
 * under a local UUID that doesn't exist on the server yet.
 *
 * Sets req.branchId + req.restaurantId (restaurantId is also auto-set
 * by the global middleware — this ensures it's set before the middleware).
 */
export async function requireApiKey(
  req: ApiKeyRequest,
  res: Response,
  next: NextFunction,
): Promise<void> {
  const authHeader = req.headers.authorization ?? '';
  let key: string | null = null;

  if (authHeader.toLowerCase().startsWith('apikey ')) {
    key = authHeader.slice(7).trim();
  } else if (req.headers['x-api-key']) {
    key = req.headers['x-api-key'] as string;
  } else if (req.query.apiKey) {
    key = req.query.apiKey as string;
  }

  if (!key) {
    res.status(401).json({ error: 'API key مطلوب', code: 'MISSING_API_KEY' });
    return;
  }

  try {
    const requestedBranchId = req.headers['x-branch-id'] as string | undefined;

    // Try exact match: branchId + apiKey
    let branch = null;
    if (requestedBranchId) {
      branch = await prisma.branch.findFirst({
        where: { id: requestedBranchId, apiKey: key, isActive: true },
        select: { id: true, restaurantId: true, isActive: true },
      });
    }

    // Fallback: any branch with this apiKey (single restaurant mode)
    if (!branch) {
      branch = await prisma.branch.findFirst({
        where: { apiKey: key, isActive: true },
        select: { id: true, restaurantId: true, isActive: true },
      });
    }

    if (!branch) {
      res.status(401).json({ error: 'API key غير صحيح', code: 'INVALID_API_KEY' });
      return;
    }

    if (!branch.isActive) {
      res.status(403).json({ error: 'الفرع غير نشط', code: 'BRANCH_INACTIVE' });
      return;
    }

    req.branchId     = branch.id;
    req.restaurantId = branch.restaurantId;
    req.branchApiKey = key;
    next();
  } catch (err) {
    console.error('apiKeyAuth error:', err);
    res.status(500).json({ error: 'خطأ في التحقق من الـ API key' });
    return;
  }
}

/**
 * Middleware that authenticates bulk-sync / catalog pushes via API key.
 *
 * Accepts X-Api-Key header and optionally X-Branch-ID.
 * Single restaurant mode: any valid API key is accepted regardless of
 * the requested branchId — the branch is resolved from the API key itself.
 *
 * This is used by bulk-sync routes (categories, products, areas, extras,
 * drivers, branches) to allow the POS to push catalog data.
 */
export async function branchApiKeyMiddleware(
  req: ApiKeyRequest,
  res: Response,
  next: NextFunction,
): Promise<void> {
  const branchId = req.headers['x-branch-id'] as string | undefined;
  const apiKey   = req.headers['x-api-key']   as string | undefined;

  if (!apiKey) {
    res.status(401).json({
      error: 'غير مصرح - مفتاح API مفقود',
      code:  'MISSING_API_KEY',
    });
    return;
  }

  try {
    // Find branch by apiKey (regardless of branchId)
    // Single restaurant: any branch's API key is valid
    const branch = await prisma.branch.findFirst({
      where: {
        OR: [
          { id: branchId, apiKey: apiKey },
          { apiKey: apiKey, isActive: true },
        ],
      },
    });

    if (!branch) {
      res.status(401).json({
        error: 'غير مصرح - رمز دخول غير صالح',
        code:  'INVALID_TOKEN',
      });
      return;
    }

    req.branchId     = branch.id;
    req.branch       = branch;
    req.restaurantId = branch.restaurantId;
    req.branchApiKey = apiKey;
    // Set a minimal user object for compatibility with AuthRequest-based routes
    req.user = {
      id: '',
      role: 'admin',
      branchId: branch.id,
      restaurantId: branch.restaurantId,
    };
    next();
  } catch (err) {
    console.error('branchApiKeyMiddleware error:', err);
    res.status(500).json({ error: 'خطأ في التحقق من الـ API key' });
  }
}

/**
 * Combined auth: accepts either JWT admin token OR API key.
 * Used by bulk-sync routes where the POS may have either credential.
 */
export async function deviceAdminAuth(
  req: ApiKeyRequest,
  res: Response,
  next: NextFunction,
): Promise<void> {
  const apiKeyHeader = req.headers['x-api-key'] as string | undefined;
  const authHeader   = (req.headers.authorization as string | undefined) ?? '';

  if (apiKeyHeader || authHeader.toLowerCase().startsWith('apikey ')) {
    await branchApiKeyMiddleware(req, res, next);
    return;
  }
  // Fallback to JWT admin auth
  const { requireAdmin } = require('./auth');
  await (requireAdmin as any)(req, res, next);
}
