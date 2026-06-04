import { Router } from 'express';
import path from 'path';
import fs from 'fs';
import { prisma } from '../index';
import { requireAuth, requireAdmin, AuthRequest } from '../middleware/auth';

const router = Router();

async function resolveRestaurantId(req: any): Promise<string | null> {
  if (req.branchId) return req.branchId;
  const queryRid = req.query.restaurantId as string;
  if (queryRid) return queryRid;
  const slug = req.query.restaurantSlug as string || req.restaurantSlug;
  if (slug) {
    const restaurant = await prisma.branch.findUnique({ where: { slug } });
    if (restaurant) return restaurant.id;
  }
  return null;
}

router.get('/', async (req: AuthRequest, res) => {
  try {
    const { search, categoryId, isAvailable } = req.query;
    const branchId = await resolveRestaurantId(req);

    if (!branchId) {
      return res.status(400).json({ error: 'معرف المطعم غير موجود' });
    }

    const where: any = {
      branchId,
      isActive: true,
      category: { isActive: true }
    };

    if (search) {
      where.OR = [
        { name: { contains: search as string } },
        { nameAr: { contains: search as string } },
      ];
    }
    if (categoryId) {
      where.categoryId = categoryId as string;
    }
    if (isAvailable !== undefined) {
      where.isAvailable = isAvailable === 'true';
    }

    const products = await prisma.product.findMany({
      where,
      include: {
        category: { select: { id: true, name: true, nameAr: true, isActive: true, sortOrder: true } },
        sizes: true,
        extras: true,
      },
      orderBy: { name: 'asc' },
    });
    console.log(`📦 Found ${products.length} products with active categories`);
    res.json(products);
  } catch (error) {
    console.error('Get products error:', error);
    res.status(500).json({ error: 'خطأ في جلب المنتجات' });
  }
});

router.get('/:id', async (req: AuthRequest, res) => {
  try {
    const branchId = await resolveRestaurantId(req);
    if (!branchId) {
      return res.status(400).json({ error: 'معرف المطعم غير موجود' });
    }
    const product = await prisma.product.findFirst({
      where: { id: req.params.id, branchId, category: { isActive: true } },
      include: {
        category: true,
        sizes: true,
        extras: true,
      },
    });
    if (!product) {
      return res.status(404).json({ error: 'المنتج غير موجود' });
    }
    res.json(product);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب المنتج' });
  }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, description, descriptionAr, imageUrl, categoryId, basePrice, cost, prepTime, type, sizes, extraIds } = req.body;

    // Validate category exists and belongs to the same restaurant
    const category = await prisma.category.findFirst({
      where: { id: categoryId, branchId: req.branchId! }
    });
    if (!category) {
      return res.status(400).json({ error: 'القسم غير موجود في هذا المطعم' });
    }

    const product = await prisma.product.create({
      data: {
        name,
        nameAr,
        description,
        descriptionAr,
        imageUrl,
        categoryId,
        basePrice,
        cost,
        prepTime,
        type,
        branchId: req.branchId!,
        sizes: sizes ? { create: sizes } : undefined,
        extras: extraIds && extraIds.length > 0
          ? { connect: extraIds.map((id: string) => ({ id })) }
          : undefined,
      },
      include: { sizes: true, extras: true },
    });
    res.status(201).json(product);
  } catch (error) {
    console.error('Create product error:', error);
    res.status(500).json({ error: 'خطأ في إنشاء المنتج' });
  }
});

router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { id } = req.params;
    const { name, nameAr, description, descriptionAr, imageUrl, categoryId, basePrice, cost, prepTime, type, isActive, isAvailable, sizes, extraIds } = req.body;
    const branchId = req.branchId;

    const existing = await prisma.product.findFirst({
      where: { id, branchId },
    });
    if (!existing) {
      return res.status(404).json({ error: 'المنتج غير موجود' });
    }

    // Validate category if changing it
    if (categoryId) {
      const category = await prisma.category.findFirst({
        where: { id: categoryId, branchId }
      });
      if (!category) {
        return res.status(400).json({ error: 'القسم غير موجود في هذا المطعم' });
      }
    }

    await prisma.productSize.deleteMany({ where: { productId: id } });

    const product = await prisma.product.update({
      where: { id },
      data: {
        name,
        nameAr,
        description,
        descriptionAr,
        imageUrl,
        categoryId,
        basePrice,
        cost,
        prepTime,
        type,
        isActive,
        isAvailable,
        sizes: sizes && sizes.length > 0
          ? {
              create: sizes.map((s: any) => ({
                name: s.name || s.nameAr,
                nameAr: s.nameAr,
                price: s.price,
                sku: s.sku || '',
                prepTime: s.prepTime ?? 15,
                cost: s.cost ?? 0,
                isDefault: s.isDefault ?? false,
              })),
            }
          : undefined,
        extras: {
          set: extraIds ? extraIds.map((eid: string) => ({ id: eid })) : [],
        },
      },
      include: { sizes: true, extras: true, category: true },
    });
    res.json(product);
  } catch (error) {
    console.error('Update product error:', error);
    res.status(500).json({ error: 'خطأ في تحديث المنتج' });
  }
});

router.delete('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { id } = req.params;
    const branchId = req.branchId;

    const existing = await prisma.product.findFirst({
      where: { id, branchId },
    });
    if (!existing) {
      return res.status(404).json({ error: 'المنتج غير موجود' });
    }

    await prisma.productSize.deleteMany({ where: { productId: id } });
    await prisma.product.delete({ where: { id } });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في حذف المنتج' });
  }
});

router.patch('/:id/availability', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { isAvailable } = req.body;
    const product = await prisma.product.update({
      where: { id: req.params.id, branchId: req.branchId! },
      data: { isAvailable },
    });
    res.json(product);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في تحديث التوفر' });
  }
});

router.post('/upload-image', async (req: AuthRequest, res) => {
  try {
    const { image, fileName } = req.body;
    if (!image || !fileName) {
      return res.status(400).json({ error: 'No image data provided' });
    }
    const matches = image.match(/^data:image\/(png|jpg|jpeg|gif|webp);base64,(.+)$/);
    const buffer = matches
      ? Buffer.from(matches[2], 'base64')
      : Buffer.from(image, 'base64');
    const ext = matches ? matches[1] : fileName.split('.').pop() || 'png';
    const name = `product-${Date.now()}.${ext}`;
    const dir = path.join(__dirname, '../../public/uploads/products');
    if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, name), buffer);
    const url = `/uploads/products/${name}`;
    res.json({ url });
  } catch (error) {
    res.status(500).json({ error: 'فشل رفع الصورة' });
  }
});

export default router;

