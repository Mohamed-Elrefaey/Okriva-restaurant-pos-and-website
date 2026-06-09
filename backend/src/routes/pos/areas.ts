// POST /api/pos/areas/bulk — separate from /api/pos/catalog/areas so the POS
// (which historically pushed to /api/pos/areas/bulk) syncs without 404-ing.
// Same behaviour as catalog/areas; no auth required — uses first active branch.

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
      const id = typeof it.id === 'string' ? it.id : '';
      const name   = typeof it.name   === 'string' ? it.name   : (it.nameAr ?? '');
      const nameAr = typeof it.nameAr === 'string' ? it.nameAr : (it.name   ?? '');
      if (!name && !nameAr) continue;
      const deliveryFee = Number(it.deliveryFee ?? it.delivery_fee ?? 0) || 0;
      if (id) {
        await prisma.area.upsert({
          where:  { id },
          create: { id, name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
          update: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
        });
      } else {
        // No ID — upsert by (name, branchId) to prevent duplicates
        await prisma.area.upsert({
          where:  { name_branchId: { name: name || nameAr, branchId } },
          create: { name: name || nameAr, nameAr: nameAr || name, branchId, deliveryFee },
          update: { nameAr: nameAr || name, deliveryFee },
        });
      }
      upserted++;
    }
    return res.json({ success: true, count: upserted });
  } catch (err: any) {
    console.error('POS areas bulk:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
