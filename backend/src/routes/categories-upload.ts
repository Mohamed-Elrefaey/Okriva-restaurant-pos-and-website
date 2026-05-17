import { Router } from 'express';
import multer from 'multer';
import * as XLSX from 'xlsx';
import { prisma } from '../index';
import { requireAdmin, AuthRequest } from '../middleware/auth';

const router = Router();
const upload = multer({ storage: multer.memoryStorage() });

interface CategoryRow {
  name: string;
  nameAr: string;
  sortOrder: number;
}

router.post('/upload', requireAdmin, upload.single('file'), async (req: AuthRequest, res) => {
  try {
    const branchId = req.user?.branchId;
    if (!branchId) {
      return res.status(400).json({ error: 'بيانات المطعم غير موجودة' });
    }
    if (!req.file) {
      return res.status(400).json({ error: 'لم يتم رفع ملف' });
    }

    const workbook = XLSX.read(req.file.buffer, { type: 'buffer' });
    const sheetName = workbook.SheetNames[0];
    const worksheet = workbook.Sheets[sheetName];
    const data = XLSX.utils.sheet_to_json(worksheet) as Record<string, unknown>[];

    if (!data || data.length === 0) {
      return res.status(400).json({ error: 'الملف فارغ' });
    }

    const upserted: { name: string; nameAr: string; action: 'created' | 'updated' | 'reactivated' }[] = [];
    const errors: { row: number; message: string }[] = [];
    const incomingNames: string[] = [];

    for (let i = 0; i < data.length; i++) {
      const row = data[i];
      const rowNum = i + 2;

      const name = (row['name'] || row['Name'] || row['english'] || row['English'] || row['الاسم'] || '') as string;
      const nameAr = (row['nameAr'] || row['NameAr'] || row['NameAr'] || row['arabic'] || row['Arabic'] || row['الاسم_عربي'] || row['الاسم بالعربية'] || '') as string;
      const sortOrder = parseInt(String(row['sortOrder'] || row['orderIndex'] || row['Order'] || row['الترتيب'] || i)) || 0;

      if (!name.trim()) {
        errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' });
        continue;
      }
      if (!nameAr.trim()) {
        errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' });
        continue;
      }

      incomingNames.push(name.trim());

      const existing = await prisma.category.findFirst({
        where: {
          branchId,
          OR: [
            { name: name.trim() },
            { nameAr: nameAr.trim() }
          ]
        }
      });

      if (existing) {
        // Update existing category and reactivate if inactive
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
        const delProds = await tx.product.deleteMany({
          where: { categoryId: { in: idsToDelete }, branchId },
        });
        deletedProductCount = delProds.count;

        await tx.category.deleteMany({
          where: { id: { in: idsToDelete } },
        });
      });
      deletedCount = categoriesToDelete.length;
    }

    const newCategories = await prisma.category.findMany({
      where: { branchId },
      orderBy: { sortOrder: 'asc' },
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
    console.error('Upload error:', error);
    res.status(500).json({ error: error.message || 'خطأ في رفع الملف' });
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

export default router;
