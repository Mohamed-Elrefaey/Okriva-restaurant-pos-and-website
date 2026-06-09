// POST /api/pos/drivers/bulk — separate from /api/pos/catalog/drivers so the
// POS (which historically pushed to /api/pos/drivers/bulk) syncs without
// 404-ing. No auth required — uses first active branch.

import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchIdForRequest } from './_helpers';

const prisma = new PrismaClient();
const router = Router();

router.post('/bulk', async (req: any, res) => {
  try {
    const branchId = await resolveBranchIdForRequest(req);
    if (!branchId) return res.status(400).json({ error: 'No active branch' });

    const items = ((req.body ?? {}).items ?? []) as any[];
    let upserted = 0;
    for (const it of items) {
      const id   = typeof it.id   === 'string' ? it.id   : '';
      const name = typeof it.name === 'string' ? it.name : '';
      if (!id || !name) continue;
      const phone =
        typeof it.phone === 'string' && it.phone.length > 0 ? it.phone : null;
      const isActive =
        typeof it.isActive === 'boolean'
          ? it.isActive
          : (it.is_active === 0 || it.is_active === '0' || it.is_active === false ? false : true);
      await prisma.driver.upsert({
        where:  { id },
        create: { id, name, phone, branchId, isActive },
        update: { name, phone, branchId, isActive },
      });
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS drivers bulk:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
