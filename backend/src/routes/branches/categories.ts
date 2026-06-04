import { Router } from 'express';
import multer from 'multer';
import * as XLSX from 'xlsx';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { deviceAdminAuth } from '../../middleware/apiKeyAuth';
import { guardBranch, resolveSyncBranch } from './_branchGuard';

const router = Router({ mergeParams: true });
const upload = multer({ storage: multer.memoryStorage() });

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const categories = await prisma.category.findMany({
      where: { branchId },
      include: { _count: { select: { products: true } } },
      orderBy: { sortOrder: 'asc' },
    });
    res.json(categories);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/upload', requireAdmin, upload.single('file'), async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    if (!req.file) return res.status(400).json({ error: 'لم يتم رفع ملف' });

    const workbook = XLSX.read(req.file.buffer, { type: 'buffer' });
    const sheetName = workbook.SheetNames[0];
    const worksheet = workbook.Sheets[sheetName];
    const data = XLSX.utils.sheet_to_json(worksheet) as Record<string, unknown>[];

    if (!data || data.length === 0) return res.status(400).json({ error: 'الملف فارغ' });

    const upserted: { name: string; nameAr: string; action: 'created' | 'updated' | 'reactivated' }[] = [];
    const errors: { row: number; message: string }[] = [];
    const incomingNames: string[] = [];

    for (let i = 0; i < data.length; i++) {
      const row = data[i];
      const rowNum = i + 2;
      const name = (row['name'] || row['Name'] || row['english'] || row['English'] || row['الاسم'] || '') as string;
      const nameAr = (row['nameAr'] || row['NameAr'] || row['arabic'] || row['Arabic'] || row['الاسم_عربي'] || row['الاسم بالعربية'] || '') as string;
      const sortOrder = parseInt(String(row['sortOrder'] || row['orderIndex'] || row['Order'] || row['الترتيب'] || i)) || 0;

      if (!name.trim()) { errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' }); continue; }
      if (!nameAr.trim()) { errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' }); continue; }

      incomingNames.push(name.trim());

      const existing = await prisma.category.findFirst({
        where: { branchId, OR: [{ name: name.trim() }, { nameAr: nameAr.trim() }] }
      });

      if (existing) {
        // Update existing category (name, order, and reactivate if it was inactive)
        await prisma.category.update({
          where: { id: existing.id },
          data: {
            name: name.trim(),
            nameAr: nameAr.trim(),
            sortOrder,
            isActive: true,
          },
        });
        const action = existing.isActive ? 'updated' : 'reactivated';
        upserted.push({ name: name.trim(), nameAr: nameAr.trim(), action });
      } else {
        // Create new category
        await prisma.category.create({
          data: { branchId, name: name.trim(), nameAr: nameAr.trim(), sortOrder, isActive: true },
        });
        upserted.push({ name: name.trim(), nameAr: nameAr.trim(), action: 'created' });
      }
    }

    // ── Sync: delete categories in DB that are NOT in the Excel ────────────
    let deletedCount = 0;
    let deletedProductCount = 0;
    const categoriesInDb = await prisma.category.findMany({
      where: { branchId },
      select: { id: true, name: true, nameAr: true },
    });

    const categoriesToDelete = categoriesInDb.filter(
      (cat) => !incomingNames.includes(cat.name),
    );

    if (categoriesToDelete.length > 0) {
      const idsToDelete = categoriesToDelete.map((c) => c.id);
      await prisma.$transaction(async (tx) => {
        // Delete products in these categories first (cascades sizes, sets OrderItem.productId→NULL)
        const delProds = await tx.product.deleteMany({
          where: { categoryId: { in: idsToDelete }, branchId },
        });
        deletedProductCount = delProds.count;

        // Then delete the categories
        await tx.category.deleteMany({
          where: { id: { in: idsToDelete } },
        });
      });
      deletedCount = categoriesToDelete.length;
    }

    const newCategories = await prisma.category.findMany({
      where: { branchId },
      orderBy: { sortOrder: 'asc' },
      include: { _count: { select: { products: true } } },
    });

    const totalUpserted = upserted.length;
    const created = upserted.filter((u) => u.action === 'created').length;
    const updated = upserted.filter((u) => u.action === 'updated').length;
    const reactivated = upserted.filter((u) => u.action === 'reactivated').length;

    let message: string;
    if (errors.length > 0) {
      message = `تمت معالجة ${totalUpserted} قسم (${created} جديد، ${updated} تحديث، ${reactivated} إعادة تفعيل)، فشل ${errors.length} قسم`;
    } else {
      message = `تمت معالجة ${totalUpserted} قسم بنجاح (${created} جديد، ${updated} تحديث، ${reactivated} إعادة تفعيل)`;
    }
    if (deletedCount > 0) {
      message += `، وتم حذف ${deletedCount} قسم مع ${deletedProductCount} منتج`;
    }

    res.json({
      success: true,
      count: totalUpserted,
      created,
      updated,
      reactivated,
      deleted: deletedCount,
      deletedProducts: deletedProductCount,
      errors: errors.length > 0 ? errors : undefined,
      categories: newCategories,
      message,
    });
  } catch (error: any) {
    console.error('Upload categories error:', error);
    res.status(500).json({ error: error.message || 'خطأ في رفع الملف' });
  }
});

// ── Bulk-sync: POS pushes its local catalog so web customers can read it ──────
// Accepts JWT admin token (Authorization: Bearer) OR branch API key (X-Api-Key).
router.post('/bulk-sync', deviceAdminAuth, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    const { items } = req.body as { items: Record<string, unknown>[] };
    if (!Array.isArray(items)) return res.status(400).json({ error: 'items array required' });
    const targetBranchId = await resolveSyncBranch(req, res, branchId);
    if (!targetBranchId) return;

    let upserted = 0;
    for (const cat of items) {
      const id = (cat['id'] as string | undefined)?.trim();
      const nameAr = ((cat['name_ar'] ?? cat['nameAr'] ?? cat['name']) as string | undefined)?.trim();
      const name   = ((cat['name'] ?? cat['nameAr']) as string | undefined)?.trim();
      if (!id || !nameAr) continue;
      await prisma.category.upsert({
        where: { id },
        create: {
          id,
          branchId: targetBranchId,
          name: name ?? nameAr,
          nameAr,
          sortOrder: Number(cat['order_index'] ?? cat['orderIndex'] ?? 0),
          isActive: (cat['is_active'] ?? cat['isActive'] ?? true) !== 0,
        },
        update: {
          branchId: targetBranchId,
          name: name ?? nameAr,
          nameAr,
          sortOrder: Number(cat['order_index'] ?? cat['orderIndex'] ?? 0),
          isActive: (cat['is_active'] ?? cat['isActive'] ?? true) !== 0,
        },
      });
      upserted++;
    }
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync categories error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.get('/download-template', async (_req, res) => {
  try {
    const template = [
      { name: 'Meals', nameAr: 'ركن الوجبات', orderIndex: 1 },
      { name: 'Appetizers', nameAr: 'ركن المقبلات', orderIndex: 2 },
      { name: 'Pizza', nameAr: 'ركن البيتزا', orderIndex: 3 },
      { name: 'Drinks', nameAr: 'مشروبات', orderIndex: 4 },
    ];
    const workbook = XLSX.utils.book_new();
    const worksheet = XLSX.utils.json_to_sheet(template);
    XLSX.utils.book_append_sheet(workbook, worksheet, 'Categories');
    const buffer = XLSX.write(workbook, { type: 'buffer', bookType: 'xlsx' });
    res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    res.setHeader('Content-Disposition', 'attachment; filename=categories_template.xlsx');
    res.send(buffer);
  } catch (error: any) {
    res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' });
  }
});

router.get('/:categoryId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, categoryId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const cat = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
    if (!cat) return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
    res.json(cat);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { name, nameAr, sortOrder, isActive } = req.body;
    if (!nameAr) return res.status(400).json({ error: 'اسم الفئة مطلوب' });
    const existing = await prisma.category.findFirst({ where: { branchId, nameAr } });
    if (existing) return res.status(400).json({ error: 'هذه الفئة موجودة بالفعل في هذا الفرع' });
    const category = await prisma.category.create({
      data: { branchId, name: name || nameAr, nameAr, sortOrder: sortOrder ?? 0, isActive: isActive ?? true },
    });
    console.log(`✅ Category created in branch ${branchId}: ${category.nameAr}`);
    res.status(201).json(category);
  } catch (e: any) {
    console.error('Create category error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:categoryId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, categoryId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
    if (!existing) return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
    const { name, nameAr, sortOrder, isActive, details } = req.body;
    const category = await prisma.category.update({
      where: { id: categoryId },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(sortOrder !== undefined && { sortOrder }),
        ...(isActive !== undefined && { isActive }),
        ...(details !== undefined && { details }),
      },
    });
    console.log(`✅ Category updated in branch ${branchId}: ${category.nameAr}`);
    res.json(category);
  } catch (e: any) {
    console.error('Update category error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:categoryId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, categoryId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;

    const cat = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
    if (!cat) return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });

    // Fetch product IDs before deletion for the audit log / response
    const products = await prisma.product.findMany({
      where: { categoryId, branchId },
      select: { id: true },
    });
    const deletedProductIds = products.map((p) => p.id);

    await prisma.$transaction(async (tx) => {
      // Delete products first — cascades to ProductSize; SetNull on OrderItem.productId
      if (deletedProductIds.length > 0) {
        await tx.product.deleteMany({ where: { categoryId, branchId } });
      }
      await tx.category.delete({ where: { id: categoryId } });
    });

    console.log(
      `🗑️ Category "${cat.nameAr}" permanently deleted from branch ${branchId}` +
      (deletedProductIds.length > 0 ? ` — ${deletedProductIds.length} products also deleted` : ''),
    );

    res.json({
      success: true,
      deletedCategory: { id: cat.id, name: cat.name, nameAr: cat.nameAr },
      deletedProductsCount: deletedProductIds.length,
      deletedProductIds,
    });
  } catch (e: any) {
    console.error('Delete category error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:categoryId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, categoryId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const cat = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
    if (!cat) return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
    const updated = await prisma.category.update({
      where: { id: categoryId },
      data: { isActive: true },
    });
    console.log(`✅ Category reactivated in branch ${branchId}: ${updated.nameAr}`);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate category error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
