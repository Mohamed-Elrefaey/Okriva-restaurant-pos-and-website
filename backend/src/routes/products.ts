import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { resolveBranchId } from './_helpers';

const prisma = new PrismaClient();
const router = Router();

// GET /api/products?branchId=xxx&categoryId=yyy
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);

    const where: any = { branchId, isActive: true };
    const categoryId = req.query.categoryId as string | undefined;
    if (categoryId) where.categoryId = categoryId;

    const products = await prisma.product.findMany({
      where,
      include: {
        category: true,
        sizes: { orderBy: { price: 'asc' } },
        extras: true,
      },
      orderBy: { name: 'asc' },
    });
    return res.json(products);
  } catch (err: any) {
    console.error('GET /products:', err);
    return res.status(500).json({ error: err.message });
  }
});

export default router;
