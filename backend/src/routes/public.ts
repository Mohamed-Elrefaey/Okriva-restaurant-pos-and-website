import { Router } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

async function defaultBranchId(): Promise<string | null> {
  const b = await prisma.branch.findFirst({
    where: { isActive: true },
    select: { id: true },
    orderBy: { name: 'asc' },
  });
  return b?.id ?? null;
}

router.get('/products', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json([]);
    const products = await prisma.product.findMany({
      where: { branchId, isActive: true },
      include: { category: true },
      orderBy: { name: 'asc' },
    });
    return res.json(products);
  } catch (err: any) {
    console.error('GET /public/products:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/categories', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json([]);
    const categories = await prisma.category.findMany({
      where: { branchId, isActive: true },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    const withOrder = categories.map((c) => ({ ...c, orderIndex: c.displayOrder }));
    return res.json(withOrder);
  } catch (err: any) {
    console.error('GET /public/categories:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/areas', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json([]);
    const areas = await prisma.area.findMany({
      where: { branchId },
      orderBy: { name: 'asc' },
    });
    return res.json(areas);
  } catch (err: any) {
    console.error('GET /public/areas:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/drivers', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json([]);
    const drivers = await prisma.driver.findMany({
      where: { branchId, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json(drivers);
  } catch (err: any) {
    console.error('GET /public/drivers:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/extras', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json([]);
    const extras = await prisma.globalExtra.findMany({
      where: { branchId, isActive: true },
      orderBy: { name: 'asc' },
    });
    return res.json(extras);
  } catch (err: any) {
    console.error('GET /public/extras:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/settings', async (_req, res) => {
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true }, orderBy: { name: 'asc' } } },
    });
    if (!r) return res.status(404).json({ error: 'No restaurant' });
    const b = r.branches[0] ?? null;
    res.json({
      id: r.id,
      name: r.name,
      nameAr: r.nameAr,
      slug: r.slug,
      logoUrl: r.logoUrl,
      phones: r.phones ? JSON.parse(r.phones) : [],
      acceptingWebOrders: b?.acceptingWebOrders ?? false,
      isPosConnected: true,
    });
  } catch (err: any) {
    console.error('GET /public/settings:', err);
    return res.status(500).json({ error: err.message });
  }
});

router.get('/menu', async (_req, res) => {
  try {
    const branchId = await defaultBranchId();
    if (!branchId) return res.json({ products: [], categories: [] });
    const products = await prisma.product.findMany({
      where: { branchId, isActive: true },
      include: { category: true },
      orderBy: { name: 'asc' },
    });
    const categories = await prisma.category.findMany({
      where: { branchId },
      orderBy: [{ displayOrder: 'asc' }, { name: 'asc' }],
    });
    return res.json({
      products: products.map((p) => ({
        id: p.id,
        name: p.name,
        nameAr: p.nameAr,
        price: p.price,
        categoryId: p.categoryId,
        categoryName: p.category?.nameAr ?? p.category?.name ?? '',
        isAvailable: p.isAvailable,
        isActive: p.isActive,
      })),
      categories: categories.map((c) => ({
        id: c.id,
        name: c.name,
        nameAr: c.nameAr,
        orderIndex: c.displayOrder,
      })),
    });
  } catch (err: any) {
    console.error('GET /public/menu:', err);
    return res.status(500).json({ error: err.message });
  }
});

// GET /public/slides — active carousel slides
router.get('/slides', async (_req, res) => {
  try {
    const slides = await prisma.slide.findMany({
      where: { isActive: true },
      orderBy: { displayOrder: 'asc' },
    });
    return res.json(slides);
  } catch (err: any) {
    console.error('GET /public/slides:', err);
    return res.json([]);
  }
});

// GET /public/offers — active offers
router.get('/offers', async (_req, res) => {
  try {
    const now = new Date().toISOString();
    const rows = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
      SELECT * FROM Offer
      WHERE isActive = 1
        AND (startDate IS NULL OR startDate <= ?)
        AND (endDate IS NULL OR endDate >= ?)
      ORDER BY displayOrder ASC, createdAt DESC
    `, now, now);
    const offers = await Promise.all((rows as any[]).map(async (o) => {
      const items = await prisma.$queryRawUnsafe<Array<Record<string, unknown>>>(`
        SELECT * FROM OfferItem WHERE offerId = ?
      `, o.id);
      return {
        id: o.id, name: o.name, nameAr: o.nameAr, imageUrl: o.imageUrl,
        normalPrice: o.normalPrice, offerPrice: o.offerPrice,
        discountPercent: o.discountPercent ?? null,
        discountAmount: Math.round((o.normalPrice - o.offerPrice) * 100) / 100,
        startDate: o.startDate?.toISOString?.() ?? null,
        endDate: o.endDate?.toISOString?.() ?? null,
        isActive: true, displayOrder: o.displayOrder ?? 0, branchId: o.branchId,
        items: (items as any[]).map((i) => ({
          id: i.id, offerId: i.offerId, productId: i.productId,
          productName: i.productName, sizeId: i.sizeId, sizeName: i.sizeName,
          quantity: i.quantity ?? 1, unitPrice: i.unitPrice ?? null,
          totalPrice: i.totalPrice ?? null,
        })),
      };
    }));
    return res.json({ offers });
  } catch (err: any) {
    console.error('GET /public/offers:', err);
    return res.json({ offers: [] });
  }
});

export default router;
