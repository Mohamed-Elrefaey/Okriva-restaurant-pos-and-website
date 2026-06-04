import { Router } from 'express';
import * as XLSX from 'xlsx';
import { prisma } from '../index';
import { AuthRequest, requireAdmin } from '../middleware/auth';

const router = Router();

router.get('/', async (req: AuthRequest, res) => {
  try {
    const restaurantSlug = req.query.restaurantSlug as string || req.restaurantSlug;
    let branchId = (req.query.restaurantId as string) || req.branchId;
    if (!branchId && restaurantSlug) {
      const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug } });
      if (restaurant) branchId = restaurant.id;
    }
    const where: any = { isActive: true };
    if (branchId) {
      where.branchId = branchId;
    }
    const extras = await prisma.globalExtra.findMany({
      where,
      orderBy: { nameAr: 'asc' },
    });
    res.json(extras);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الإضافات' });
  }
});

router.get('/download-template', async (_req, res) => {
  try {
    const template = [
      { name: 'Potato', nameAr: 'بطاطس', price: 10, isActive: 'نعم', description: 'إضافة بطاطس' },
      { name: 'Extra Cheese', nameAr: 'جبنة إضافية', price: 15, isActive: 'نعم', description: 'جبنة موتزاريلا إضافية' },
      { name: 'Olives', nameAr: 'زيتون', price: 8, isActive: 'نعم', description: 'زيتون أسود' },
      { name: 'Hot Sauce', nameAr: 'صوص حار', price: 5, isActive: 'نعم', description: 'صوص حار' },
      { name: 'Garlic Sauce', nameAr: 'صوص ثوم', price: 5, isActive: 'نعم', description: 'صوص ثوم' },
    ];
    const workbook = XLSX.utils.book_new();
    const worksheet = XLSX.utils.json_to_sheet(template);
    worksheet['!cols'] = [{ wch: 20 }, { wch: 20 }, { wch: 10 }, { wch: 10 }, { wch: 30 }];
    XLSX.utils.book_append_sheet(workbook, worksheet, 'Extras');
    const buffer = XLSX.write(workbook, { type: 'buffer', bookType: 'xlsx' });
    res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    res.setHeader('Content-Disposition', 'attachment; filename=extras_template.xlsx');
    res.send(buffer);
  } catch (error: any) { res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' }); }
});

router.get('/:id', async (req: AuthRequest, res) => {
  try {
    const restaurantSlug = req.query.restaurantSlug as string || req.restaurantSlug;
    let rid = (req.query.restaurantId as string) || req.branchId;
    if (!rid && restaurantSlug) {
      const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug } });
      if (restaurant) rid = restaurant.id;
    }
    if (!rid) {
      return res.status(400).json({ error: 'معرف المطعم مطلوب' });
    }
    const extra = await prisma.globalExtra.findFirst({
      where: { id: req.params.id, branchId: rid },
    });
    if (!extra) {
      return res.status(404).json({ error: 'الإضافة غير موجودة' });
    }
    res.json(extra);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب الإضافة' });
  }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, price, description } = req.body;
    if (!nameAr || price == null) {
      return res.status(400).json({ error: 'الاسم والسعر مطلوبان' });
    }
    const extra = await prisma.globalExtra.create({
      data: {
        name: name || nameAr,
        nameAr,
        price,
        description,
        branchId: req.branchId!,
      },
    });
    res.status(201).json(extra);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في إنشاء الإضافة' });
  }
});

router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, price, description, isActive } = req.body;
    const result = await prisma.globalExtra.updateMany({
      where: { id: req.params.id, branchId: req.branchId! },
      data: { name, nameAr, price, description, isActive },
    });
    if (result.count === 0) {
      return res.status(404).json({ error: 'الإضافة غير موجودة' });
    }
    const updated = await prisma.globalExtra.findUnique({ where: { id: req.params.id } });
    res.json(updated);
  } catch (error) {
    res.status(500).json({ error: 'خطأ في تحديث الإضافة' });
  }
});

router.delete('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const result = await prisma.globalExtra.deleteMany({
      where: { id: req.params.id, branchId: req.branchId! },
    });
    if (result.count === 0) {
      return res.status(404).json({ error: 'الإضافة غير موجودة' });
    }
    res.json({ message: 'Extra deleted' });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في حذف الإضافة' });
  }
});

// ── Bulk-sync: POS pushes its local extras catalog to the server ──────────────
import { deviceAdminAuth } from '../middleware/apiKeyAuth';
router.post('/bulk-sync', deviceAdminAuth, async (req: AuthRequest, res) => {
  try {
    const { items, restaurantId } = req.body as {
      items: Record<string, unknown>[];
      restaurantId?: string;
    };
    if (!Array.isArray(items)) return res.status(400).json({ error: 'items array required' });
    const branchId = req.branchId ?? restaurantId;
    if (!branchId) return res.status(400).json({ error: 'branchId required' });

    let upserted = 0;
    for (const e of items) {
      const id     = (e['id'] as string | undefined)?.trim();
      const nameAr = ((e['name_ar'] ?? e['nameAr'] ?? e['name']) as string | undefined)?.trim();
      const name   = ((e['name'] ?? e['nameAr']) as string | undefined)?.trim();
      if (!id || !nameAr) continue;
      await prisma.globalExtra.upsert({
        where: { id },
        create: {
          id, branchId,
          name: name ?? nameAr,
          nameAr,
          price: Number(e['price'] ?? 0),
          isActive: (e['is_active'] ?? e['isActive'] ?? true) !== 0,
        },
        update: {
          name: name ?? nameAr,
          nameAr,
          price: Number(e['price'] ?? 0),
          isActive: (e['is_active'] ?? e['isActive'] ?? true) !== 0,
        },
      });
      upserted++;
    }
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync extras error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
