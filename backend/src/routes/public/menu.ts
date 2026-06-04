import { Router } from 'express';
import { prisma } from '../../index';

const router = Router();

async function getRestaurant() {
  return prisma.restaurant.findFirst({ where: { isActive: true } })!;
}

// GET /api/menu/categories
router.get('/categories', async (_req, res) => {
  try {
    const restaurant = await getRestaurant();
    if (!restaurant) return res.status(404).json({ error: 'No restaurant' });
    const categories = await prisma.category.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
      orderBy: { sortOrder: 'asc' },
    });
    res.json(categories);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/menu/products
router.get('/products', async (req, res) => {
  try {
    const { branchId, categoryId } = req.query;
    const branch = branchId
      ? await prisma.branch.findUnique({ where: { id: branchId as string } })
      : await prisma.branch.findFirst({ where: { isMain: true, isActive: true } });
    if (!branch) return res.status(404).json({ error: 'Branch not found' });
    const where: any = { branchId: branch.id, isActive: true };
    if (categoryId) where.categoryId = categoryId as string;
    const products = await prisma.product.findMany({
      where,
      include: { sizes: true, category: true },
      orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
    });
    res.json(products);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/menu/extras
router.get('/extras', async (_req, res) => {
  try {
    const restaurant = await getRestaurant();
    if (!restaurant) return res.status(404).json({ error: 'No restaurant' });
    const extras = await prisma.extra.findMany({
      where: { restaurantId: restaurant.id, isActive: true },
    });
    res.json(extras);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/menu/areas
router.get('/areas', async (req, res) => {
  try {
    const { branchId } = req.query;
    const branch = branchId
      ? await prisma.branch.findUnique({ where: { id: branchId as string } })
      : await prisma.branch.findFirst({ where: { isMain: true } });
    if (!branch) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId: branch.id, isActive: true },
      orderBy: { name: 'asc' },
    });
    res.json(areas);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

// GET /api/menu/branches
router.get('/branches', async (_req, res) => {
  try {
    const branches = await prisma.branch.findMany({
      where: { isActive: true },
      select: { id: true, name: true, address: true, phone: true, isMain: true },
      orderBy: { isMain: 'desc' },
    });
    res.json(branches);
  } catch (e: any) {
    res.status(500).json({ error: e.message });
  }
});

export default router;
