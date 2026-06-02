import { Request, Response, NextFunction } from 'express';
import prisma from '../lib/prisma';

export interface ApiKeyRequest extends Request {
  branchId?: string;
  restaurantId?: string;
  branchApiKey?: string;
}

/**
 * Middleware that authenticates branch devices via API key.
 *
 * Accepts:
 *   Authorization: ApiKey <key>
 *   X-Api-Key: <key>
 *   Query: ?apiKey=<key>
 *
 * Sets req.branchId + req.restaurantId on success.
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
    const branch = await prisma.branch.findUnique({
      where: { apiKey: key },
      select: { id: true, restaurantId: true, isActive: true },
    });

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
  }
}
