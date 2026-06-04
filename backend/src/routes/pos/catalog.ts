import { Router } from 'express';
import { prisma } from '../../index';
import { requireAuth, AuthRequest } from '../../middleware/posAuth';

const router = Router();

// ---- CATEGORIES ----

router.get('/categories', requireAuth, async (req: AuthRequest, res) => {
  try {
    const categories = await prisma.category.findMany({
      where: { restaurantId: req.restaurantId, isActive: true },
      orderBy: { sortOrder: 'asc' },
    });
    res.json(categories);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/categories', requireAuth, async (req: AuthRequest, res) => {
  try {
    const category = await prisma.category.create({
      data: {
        restaurantId: req.restaurantId!,
        name: req.body.name,
        sortOrder: req.body.sortOrder ?? 0,
      },
    });
    res.status(201).json(category);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.put('/categories/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const category = await prisma.category.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(category);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.delete('/categories/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.category.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/categories/bulk', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { items } = req.body;
    if (!items?.length) return res.json({ count: 0 });

    const bool = (v: any) => v == true || v == 1;
    const results = await prisma.$transaction(
      items.map((item: any) => {
        const sid = item.restaurant_id || item.restaurantId;
        return prisma.category.upsert({
          where: { id: item.id },
          create: {
            id: item.id,
            restaurantId: sid || req.restaurantId!,
            name: item.name,
            imageUrl: item.image_url || item.imageUrl || null,
            sortOrder: item.order_index ?? item.sortOrder ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
          update: {
            name: item.name,
            imageUrl: item.image_url || item.imageUrl || null,
            sortOrder: item.order_index ?? item.sortOrder ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
        });
      })
    );
    res.json({ count: results.length });
  } catch (e: any) { res.status(500).json({ error: e.message, details: e.meta }); }
});

// ---- PRODUCTS ----

router.get('/products', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { branchId, categoryId } = req.query;
    const bId = (branchId as string) || req.branchId;
    const where: any = { branchId: bId, isActive: true };
    if (categoryId) where.categoryId = categoryId as string;
    const products = await prisma.product.findMany({
      where,
      include: { sizes: true, category: true },
      orderBy: [{ sortOrder: 'asc' }, { name: 'asc' }],
    });
    res.json(products);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/products', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { name, price, categoryId, branchId, sizes, sortOrder } = req.body;
    const product = await prisma.product.create({
      data: {
        name,
        price: price ?? 0,
        categoryId,
        branchId: branchId || req.branchId!,
        sortOrder: sortOrder ?? 0,
        sizes: sizes ? { create: sizes.map((s: any) => ({ name: s.name, price: s.price })) } : undefined,
      },
      include: { sizes: true },
    });
    res.status(201).json(product);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.put('/products/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { sizes, ...data } = req.body;
    const product = await prisma.product.update({
      where: { id: req.params.id },
      data,
      include: { sizes: true },
    });
    if (sizes) {
      await prisma.productSize.deleteMany({ where: { productId: req.params.id } });
      await prisma.productSize.createMany({
        data: sizes.map((s: any) => ({ productId: req.params.id, name: s.name, price: s.price })),
      });
    }
    res.json(await prisma.product.findUnique({
      where: { id: req.params.id },
      include: { sizes: true },
    }));
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.delete('/products/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.product.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/products/bulk', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { items } = req.body;
    if (!items?.length) return res.json({ count: 0 });

    // Get valid branch IDs for this restaurant
    const branches = await prisma.branch.findMany({
      where: { restaurantId: req.restaurantId, isActive: true },
      select: { id: true },
    });
    const validBranchIds = new Set(branches.map(b => b.id));
    const defaultBranchId = req.branchId || branches[0]?.id;
    if (!defaultBranchId) {
      return res.status(400).json({ error: 'No branch found' });
    }

    const bool = (v: any) => v == true || v == 1;
    const results = await prisma.$transaction(
      items.map((item: any) => {
        const catId = item.category_id || item.categoryId;
        const rawBId = item.branch_id || item.branchId || defaultBranchId;
        const bId = validBranchIds.has(rawBId) ? rawBId : defaultBranchId;
        return prisma.product.upsert({
          where: { id: item.id },
          create: {
            id: item.id,
            branchId: bId,
            categoryId: catId || null,
            name: item.name || item.name_ar || 'منتج',
            price: item.price ?? 0,
            imageUrl: item.image_url || item.imageUrl || null,
            description: item.description || null,
            sortOrder: item.sort_order ?? item.sortOrder ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
          update: {
            name: item.name || item.name_ar || 'منتج',
            price: item.price ?? 0,
            imageUrl: item.image_url || item.imageUrl || null,
            description: item.description || null,
            sortOrder: item.sort_order ?? item.sortOrder ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
        });
      })
    );
    res.json({ count: results.length });
  } catch (e: any) { res.status(500).json({ error: e.message, details: e.meta }); }
});

// ---- EXTRAS ----

router.get('/extras', requireAuth, async (req: AuthRequest, res) => {
  try {
    const extras = await prisma.extra.findMany({
      where: { restaurantId: req.restaurantId, isActive: true },
    });
    res.json(extras);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/extras', requireAuth, async (req: AuthRequest, res) => {
  try {
    const extra = await prisma.extra.create({
      data: {
        restaurantId: req.restaurantId!,
        name: req.body.name,
        price: req.body.price ?? 0,
      },
    });
    res.status(201).json(extra);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.put('/extras/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const extra = await prisma.extra.update({
      where: { id: req.params.id },
      data: req.body,
    });
    res.json(extra);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.delete('/extras/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    await prisma.extra.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/extras/bulk', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { items, restaurantId } = req.body;
    if (!items?.length) return res.json({ count: 0 });
    const rid = restaurantId || req.restaurantId!;
    const bool = (v: any) => v == true || v == 1;
    const results = await prisma.$transaction(
      items.map((item: any) => {
        const sid = item.restaurant_id || item.restaurantId;
        return prisma.extra.upsert({
          where: { id: item.id },
          create: {
            id: item.id,
            restaurantId: sid || rid,
            name: item.name || item.name_ar || 'إضافي',
            price: item.price ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
          update: {
            name: item.name || item.name_ar || 'إضافي',
            price: item.price ?? 0,
            isActive: bool(item.is_active ?? item.isActive ?? true),
          },
        });
      })
    );
    res.json({ count: results.length });
  } catch (e: any) { res.status(500).json({ error: e.message, details: e.meta }); }
});

export default router;
