import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

router.get('/check-availability', async (req, res) => {
  try {
    const { areaId, branchId, productIds } = req.query;

    if (!areaId && !branchId) {
      return res.status(400).json({ error: 'areaId أو branchId مطلوب' });
    }
    if (!productIds) {
      return res.status(400).json({ error: 'productIds مطلوب' });
    }

    const productIdList = (productIds as string).split(',').filter(Boolean);
    let targetBranchId: string;
    let deliveryFee: number | undefined;
    let estimatedTime: number | undefined;

    if (branchId) {
      // Pickup path — validate branch directly
      const branch = await prisma.branch.findUnique({
        where: { id: branchId as string },
        select: {
          id: true,
          name: true,
          nameAr: true,
          isActive: true,
          acceptingWebOrders: true,
          branchStatus: { select: { isPosConnected: true } },
        },
      });

      if (!branch) {
        return res.status(404).json({ error: 'الفرع غير موجود' });
      }

      const branchLive =
        branch.isActive &&
        branch.acceptingWebOrders &&
        branch.branchStatus?.isPosConnected === true;

      if (!branchLive) {
        return res.json({
          available: false,
          message: 'هذا الفرع لا يستقبل طلبات أونلاين حالياً',
          unavailableProducts: [],
        });
      }

      targetBranchId = branch.id;
    } else {
      // Delivery path — resolve branch via area
      const area = await prisma.area.findUnique({
        where: { id: areaId as string },
        include: {
          branch: {
            select: {
              id: true,
              name: true,
              nameAr: true,
              isActive: true,
              acceptingWebOrders: true,
              branchStatus: { select: { isPosConnected: true } },
            },
          },
        },
      });

      if (!area) {
        return res.status(404).json({ error: 'المنطقة غير موجودة' });
      }

      const branchLive =
        area.branch.isActive &&
        area.branch.acceptingWebOrders &&
        area.branch.branchStatus?.isPosConnected === true;

      if (!branchLive) {
        return res.json({
          available: false,
          message: 'هذا الفرع لا يستقبل طلبات أونلاين حالياً',
          unavailableProducts: [],
        });
      }

      targetBranchId = area.branchId;
      deliveryFee = area.deliveryFee;
      if (area.estimatedTime != null) estimatedTime = area.estimatedTime;
    }

    // Check which products exist and are available at the resolved branch
    const existingProducts = await prisma.product.findMany({
      where: {
        id: { in: productIdList },
        branchId: targetBranchId,
        isActive: true,
        isAvailable: true,
      },
      select: { id: true },
    });

    const existingIds = new Set(existingProducts.map((p) => p.id));
    let unavailableIds = productIdList.filter((id) => !existingIds.has(id));

    // Name-based fallback: products may have different IDs across branches
    // (unified menu groups same-name products but uses one canonical ID per brand).
    // If a product ID isn't found in the target branch, check whether a product
    // with the same name exists in the target branch.
    if (unavailableIds.length > 0) {
      const failedProducts = await prisma.product.findMany({
        where: { id: { in: unavailableIds } },
        select: { id: true, nameAr: true, name: true },
      });

      const normalise = (s: string) => s.trim().replace(/\s+/g, ' ').toLowerCase();
      const failedNames: string[] = [];
      const nameToFailedId = new Map<string, string[]>();
      for (const fp of failedProducts) {
        const rawName = fp.nameAr || fp.name;
        if (rawName) {
          const key = normalise(rawName);
          failedNames.push(rawName);
          if (!nameToFailedId.has(key)) nameToFailedId.set(key, []);
          nameToFailedId.get(key)!.push(fp.id);
        }
      }

      if (failedNames.length > 0) {
        const sameNameInBranch = await prisma.product.findMany({
          where: {
            branchId: targetBranchId,
            isActive: true,
            isAvailable: true,
            OR: failedNames.map((name) => ({
              OR: [{ nameAr: name }, { name: name }],
            })),
          },
          select: { nameAr: true, name: true },
        });

        const matchedNames = new Set(
          sameNameInBranch.map((p) => normalise(p.nameAr || p.name || '')),
        );

        unavailableIds = unavailableIds.filter((id) => {
          const fp = failedProducts.find((x) => x.id === id);
          if (!fp) return true;
          const key = normalise(fp.nameAr || fp.name || '');
          return !matchedNames.has(key);
        });
      }

      if (unavailableIds.length > 0) {
        const productsWithNames = await prisma.product.findMany({
          where: { id: { in: unavailableIds } },
          select: { id: true, nameAr: true },
        });

        const nameMap = new Map(productsWithNames.map((p) => [p.id, p.nameAr]));
        const unavailableProducts = unavailableIds.map((id) => ({
          id,
          name: nameMap.get(id) || 'غير معروف',
        }));

        return res.json({
          available: false,
          message: branchId
            ? 'بعض المنتجات غير متوفرة في هذا الفرع'
            : 'بعض المنتجات غير متوفرة في منطقتك',
          unavailableProducts,
        });
      }
    }

    res.json({
      available: true,
      branchId: targetBranchId,
      ...(deliveryFee !== undefined && { deliveryFee }),
      ...(estimatedTime !== undefined && { estimatedTime }),
    });
  } catch (error: any) {
    console.error('Check availability error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
