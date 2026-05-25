import { Router } from 'express';
import { prisma } from '../index';
import { AuthRequest, requireAdmin, requireAuth } from '../middleware/auth';

const router = Router();

router.get('/', async (req: AuthRequest, res) => {
  try {
    console.log('📦 GET /api/categories called');

    const restaurantSlug = req.query.restaurantSlug as string || req.restaurantSlug;
    let branchId = req.branchId || (req.query.restaurantId as string);
    if (!branchId && restaurantSlug) {
      const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug } });
      if (restaurant) {
        branchId = restaurant.id;
      }
    }

    if (!branchId) {
      return res.status(400).json({ error: 'معرف المطعم غير موجود' });
    }

    const categories = await prisma.category.findMany({
      where: { isActive: true, branchId },
      orderBy: { sortOrder: 'asc' },
      include: {
        _count: {
          select: {
            products: {
              where: { isActive: true, isAvailable: true }
            }
          }
        }
      },
    });
    console.log(`📋 Found ${categories.length} active categories`);
    res.json(categories);
  } catch (error) {
    console.error('Get categories error:', error);
    res.status(500).json({ error: 'خطأ في جلب التصنيفات' });
  }
});

router.get('/:id', async (req: AuthRequest, res) => {
  try {
    const restaurantSlug = req.query.restaurantSlug as string || req.restaurantSlug;
    let branchId = req.branchId || (req.query.restaurantId as string);
    if (!branchId && restaurantSlug) {
      const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug } });
      if (restaurant) branchId = restaurant.id;
    }
    if (!branchId) {
      return res.status(400).json({ error: 'معرف المطعم غير موجود' });
    }
    const category = await prisma.category.findFirst({
      where: { id: req.params.id, branchId, isActive: true },
      include: {
        _count: {
          select: {
            products: {
              where: { isActive: true, isAvailable: true }
            }
          }
        }
      },
    });
    if (!category) {
      return res.status(404).json({ error: 'التصنيف غير موجود' });
    }
    res.json(category);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب التصنيف' });
  }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, sortOrder, imageUrl, details } = req.body;
    const category = await prisma.category.create({
      data: { name, nameAr, sortOrder: sortOrder || 0, imageUrl, details, branchId: req.branchId! },
    });
    res.json(category);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في إنشاء التصنيف' });
  }
});

router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, sortOrder, imageUrl, isActive, details } = req.body;
    const category = await prisma.category.update({
      where: { id: req.params.id, branchId: req.branchId! },
      data: { name, nameAr, sortOrder, imageUrl, isActive, details },
    });
    res.json(category);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في تحديث التصنيف' });
  }
});

router.delete('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    await prisma.category.update({
      where: { id: req.params.id, branchId: req.branchId! },
      data: { isActive: false },
    });
    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في حذف التصنيف' });
  }
});

export default router;
