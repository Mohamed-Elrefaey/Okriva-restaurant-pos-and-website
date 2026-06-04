import { Router } from 'express';
import multer from 'multer';
import * as XLSX from 'xlsx';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { deviceAdminAuth } from '../../middleware/apiKeyAuth';
import { guardBranch, resolveSyncBranch } from './_branchGuard';

const router = Router({ mergeParams: true });
const upload = multer({ storage: multer.memoryStorage() });

function generateSKU(productNameAr: string, sizeNameAr: string, index: number): string {
  const cleaned = productNameAr.replace(/[^\u0600-\u06FFa-zA-Z0-9]/g, '').toUpperCase();
  const productCode = cleaned.substring(0, 3) || 'PRD';
  const sizeCode = sizeNameAr.replace(/[^\u0600-\u06FFa-zA-Z0-9]/g, '').substring(0, 2).toUpperCase() || 'SZ';
  return `${productCode}-${sizeCode}-${Date.now()}-${index}`;
}

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const products = await prisma.product.findMany({
      where: { branchId },
      include: { sizes: true, extras: true, category: { select: { id: true, nameAr: true, name: true } } },
      orderBy: { createdAt: 'desc' },
    });
    res.json(products);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/upload', requireAdmin, upload.single('file'), async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    if (!req.file) return res.status(400).json({ error: 'لم يتم رفع ملف' });

    const categories = await prisma.category.findMany({ where: { branchId } });
    const categoryMap = new Map<string, string>();
    for (const cat of categories) { categoryMap.set(cat.nameAr, cat.id); categoryMap.set(cat.name, cat.id); }

    const workbook = XLSX.read(req.file.buffer, { type: 'buffer' });
    const sheetName = workbook.SheetNames[0];
    const worksheet = workbook.Sheets[sheetName];
    const data = XLSX.utils.sheet_to_json(worksheet) as Record<string, unknown>[];

    if (!data || data.length === 0) return res.status(400).json({ error: 'الملف فارغ' });

    const errors: { row: number; message: string }[] = [];
    let createdCount = 0;

    const headers = Object.keys(data[0]);
    const sizeColumns: { nameCol: string; priceCol: string; index: number }[] = [];
    for (let i = 1; i <= 10; i++) {
      const nameCol = `size${i}_name`; const priceCol = `size${i}_price`;
      if (headers.includes(nameCol) || headers.includes(priceCol)) sizeColumns.push({ nameCol, priceCol, index: i });
    }

    for (let i = 0; i < data.length; i++) {
      const row = data[i];
      const rowNum = i + 2;

      const nameAr = (row['nameAr'] || row['الاسم_عربي'] || row['الاسم (عربي)'] || row['العربي'] || '') as string;
      const name = (row['name'] || row['الاسم_انجليزي'] || row['الاسم (انجليزي)'] || row['الاسم'] || '') as string;
      const categoryName = (row['category'] || row['القسم'] || row['Category'] || '') as string;
      const type = ((row['type'] || row['نوع المنتج'] || row['النوع'] || 'fixed') as string).toLowerCase();
      const isActiveRaw = row['isActive'] || row['نشط'] || row['active'];
      const isAvailableRaw = row['isAvailable'] || row['متوفر'] || row['available'];
      const description = (row['description'] || row['الوصف'] || null) as string | null;
      const prepTimeRaw = row['prepTime'] || row['وقت_التحضير'] || row['prep_time'] || 15;

      if (!nameAr.trim()) { errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' }); continue; }
      if (!name.trim()) { errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' }); continue; }
      if (!categoryName.toString().trim()) { errors.push({ row: rowNum, message: 'القسم مطلوب' }); continue; }

      const categoryId = categoryMap.get(categoryName.toString().trim());
      if (!categoryId) { errors.push({ row: rowNum, message: `القسم "${categoryName}" غير موجود في هذا الفرع — يرجى رفع الأقسام أولاً` }); continue; }

      const sizes: { name: string; nameAr: string; price: number; cost: number; sku: string; prepTime: number; isDefault: boolean }[] = [];
      let hasValidSize = false;

      for (const sizeCol of sizeColumns) {
        const sizeNameAr = row[sizeCol.nameCol] as string | undefined;
        const sizePrice = row[sizeCol.priceCol];
        if (sizePrice && parseFloat(String(sizePrice)) > 0) {
          const defaultNames = ['', 'صغير', 'وسط', 'كبير', 'عائلة', 'إضافي', 'مقاس6', 'مقاس7', 'مقاس8', 'مقاس9', 'مقاس10'];
          const defaultNamesEn = ['', 'Small', 'Medium', 'Large', 'Family', 'Extra', 'Size6', 'Size7', 'Size8', 'Size9', 'Size10'];
          const sizeNameArValue = sizeNameAr || defaultNames[sizeCol.index] || `مقاس${sizeCol.index}`;
          sizes.push({
            name: sizeNameArValue, nameAr: sizeNameArValue, price: parseFloat(String(sizePrice)),
            cost: 0, sku: generateSKU(nameAr, sizeNameArValue, i), prepTime: parseInt(String(prepTimeRaw)) || 15, isDefault: sizes.length === 0,
          });
          hasValidSize = true;
        }
      }

      if (type !== 'weight' && !hasValidSize) { errors.push({ row: rowNum, message: 'يجب إضافة مقاس واحد على الأقل' }); continue; }

      const isActiveStr = String(isActiveRaw ?? '').toLowerCase();
      const isAvailableStr = String(isAvailableRaw ?? '').toLowerCase();
      const isActive = isActiveRaw === true || isActiveStr === 'نعم' || isActiveStr === 'yes' || isActiveStr === 'true' || isActiveStr === 'نشط' || isActiveRaw === 1;
      const isAvailable = isAvailableRaw === true || isAvailableStr === 'نعم' || isAvailableStr === 'yes' || isAvailableStr === 'true' || isAvailableStr === 'متوفر' || isAvailableRaw === 1;

      try {
        const basePrice = sizes.length > 0 ? sizes[0].price : 0;
        await prisma.product.create({
          data: {
            name: name.toString().trim(), nameAr: nameAr.toString().trim(), description, categoryId,
            basePrice, cost: 0, prepTime: parseInt(String(prepTimeRaw)) || 15,
            type: type === 'weight' ? 'weight' : 'fixed', isActive, isAvailable, branchId,
            sizes: sizes.length > 0 ? { create: sizes } : undefined,
          }
        });
        createdCount++;
      } catch (dbError: any) { errors.push({ row: rowNum, message: `خطأ في الحفظ: ${dbError.message}` }); }
    }

    const allProducts = await prisma.product.findMany({ where: { branchId }, include: { sizes: true, category: true }, orderBy: { createdAt: 'desc' } });

    if (errors.length > 0 && createdCount === 0) {
      return res.status(400).json({ success: false, count: 0, errors, products: allProducts, message: `فشل إضافة جميع المنتجات (${errors.length} أخطاء)` });
    }

    res.json({
      success: true, count: createdCount,
      errors: errors.length > 0 ? errors : undefined,
      products: allProducts,
      message: errors.length > 0 ? `تم إضافة ${createdCount} منتج، فشل ${errors.length} منتج` : `تم إضافة ${createdCount} منتج بنجاح`
    });
  } catch (error: any) {
    console.error('Upload products error:', error);
    res.status(500).json({ error: error.message || 'خطأ في رفع الملف' });
  }
});

// ── Bulk-sync: POS pushes its local product catalog to the server ─────────────
router.post('/bulk-sync', deviceAdminAuth, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    const { items } = req.body as { items: Record<string, unknown>[] };
    if (!Array.isArray(items)) return res.status(400).json({ error: 'items array required' });
    const targetBranchId = await resolveSyncBranch(req, res, branchId);
    if (!targetBranchId) return;

    let upserted = 0;
    for (const p of items) {
      const id     = (p['id'] as string | undefined)?.trim();
      const nameAr = ((p['name_ar'] ?? p['nameAr']) as string | undefined)?.trim();
      const name   = ((p['name'] ?? p['nameAr']) as string | undefined)?.trim();
      const catId  = (p['category_id'] ?? p['categoryId']) as string | undefined;
      if (!id || !nameAr || !catId) continue;

      // Ensure the category exists for this branch before linking
      const catExists = await prisma.category.findFirst({ where: { id: catId, branchId: targetBranchId } });
      if (!catExists) continue;

      await prisma.product.upsert({
        where: { id },
        create: {
          id, branchId: targetBranchId,
          categoryId: catId,
          name: name ?? nameAr,
          nameAr,
          type: ((p['type'] as string) ?? 'FIXED').toUpperCase() as 'FIXED' | 'WEIGHT',
          isActive: (p['is_active'] ?? p['isActive'] ?? true) !== 0,
          isAvailable: (p['is_available'] ?? p['isAvailable'] ?? true) !== 0,
          basePrice: Number(p['base_price'] ?? p['basePrice'] ?? 0),
          cost: 0,
          prepTime: Number(p['prep_time'] ?? p['prepTime'] ?? 15),
        },
        update: {
          branchId: targetBranchId,
          categoryId: catId,
          name: name ?? nameAr,
          nameAr,
          isActive: (p['is_active'] ?? p['isActive'] ?? true) !== 0,
          isAvailable: (p['is_available'] ?? p['isAvailable'] ?? true) !== 0,
          basePrice: Number(p['base_price'] ?? p['basePrice'] ?? 0),
        },
      });
      upserted++;
    }
    res.json({ success: true, count: upserted });
  } catch (e: any) {
    console.error('Bulk-sync products error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.get('/download-template', async (_req, res) => {
  try {
    const template = [
      { nameAr: 'بيتزا مارجريتا', name: 'Margherita Pizza', category: 'بيتزا', type: 'fixed', size1_name: 'صغير', size1_price: 65, size2_name: 'وسط', size2_price: 85, size3_name: 'كبير', size3_price: 100, isActive: 'نعم', isAvailable: 'نعم', prepTime: 15, description: 'بيتزا بالجبنة والريحان' },
      { nameAr: 'بطاطس مقلية', name: 'French Fries', category: 'مقبلات', type: 'fixed', size1_name: 'عادي', size1_price: 25, isActive: 'نعم', isAvailable: 'نعم', prepTime: 10, description: 'بطاطس مقلية مقرمشة' },
      { nameAr: 'كيلو شاورما فراخ', name: 'Chicken Shawarma KG', category: 'أوزان', type: 'weight', isActive: 'نعم', isAvailable: 'نعم', description: 'شاورما فراخ طازجة' },
    ];
    const workbook = XLSX.utils.book_new();
    const worksheet = XLSX.utils.json_to_sheet(template);
    worksheet['!cols'] = [{ wch: 20 }, { wch: 20 }, { wch: 15 }, { wch: 12 }, { wch: 12 }, { wch: 12 }, { wch: 12 }, { wch: 12 }, { wch: 12 }, { wch: 12 }, { wch: 10 }, { wch: 10 }, { wch: 10 }, { wch: 30 }];
    XLSX.utils.book_append_sheet(workbook, worksheet, 'Products');
    const buffer = XLSX.write(workbook, { type: 'buffer', bookType: 'xlsx' });
    res.setHeader('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    res.setHeader('Content-Disposition', 'attachment; filename=products_template.xlsx');
    res.send(buffer);
  } catch (error: any) { res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' }); }
});

router.get('/:productId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, productId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const product = await prisma.product.findFirst({
      where: { id: productId, branchId },
      include: { sizes: true, extras: true, category: true },
    });
    if (!product) return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
    res.json(product);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { name, nameAr, description, descriptionAr, categoryId, type, isActive, isAvailable, cost, sizes, extraIds } = req.body;
    if (!nameAr || !categoryId) return res.status(400).json({ error: 'الاسم والفئة مطلوبان' });
    const catExists = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
    if (!catExists) return res.status(400).json({ error: 'الفئة لا تنتمي لهذا الفرع' });
    const product = await prisma.product.create({
      data: {
        branchId, name: name || nameAr, nameAr,
        description: description || null,
        descriptionAr: descriptionAr || null,
        categoryId, type: type || 'FIXED',
        basePrice: sizes?.length ? Number(sizes[0].price) : 0,
        isActive: isActive ?? true,
        isAvailable: isAvailable ?? true,
        cost: cost ?? 0,
        sizes: sizes?.length ? { create: sizes.map((s: any) => ({
          name: s.name || s.nameAr, nameAr: s.nameAr,
          price: Number(s.price), cost: Number(s.cost || 0),
          sku: s.sku || '', prepTime: s.prepTime ?? 15, isDefault: s.isDefault ?? false,
        })) } : undefined,
        extras: extraIds?.length ? { connect: extraIds.map((id: string) => ({ id })) } : undefined,
      },
      include: { sizes: true, extras: true, category: true },
    });
    console.log(`✅ Product created in branch ${branchId}: ${product.nameAr}`);
    res.status(201).json(product);
  } catch (e: any) {
    console.error('Create product error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:productId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, productId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.product.findFirst({ where: { id: productId, branchId } });
    if (!existing) return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
    const { name, nameAr, description, descriptionAr, categoryId, type, isActive, isAvailable, cost, sizes, extraIds } = req.body;
    if (categoryId) {
      const catExists = await prisma.category.findFirst({ where: { id: categoryId, branchId } });
      if (!catExists) return res.status(400).json({ error: 'الفئة لا تنتمي لهذا الفرع' });
    }
    if (sizes !== undefined) {
      await prisma.productSize.deleteMany({ where: { productId } });
    }
    const product = await prisma.product.update({
      where: { id: productId },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(description !== undefined && { description }),
        ...(descriptionAr !== undefined && { descriptionAr }),
        ...(categoryId !== undefined && { categoryId }),
        ...(type !== undefined && { type }),
        ...(isActive !== undefined && { isActive }),
        ...(isAvailable !== undefined && { isAvailable }),
        ...(cost !== undefined && { cost }),
        ...(sizes?.length && { sizes: { create: sizes.map((s: any) => ({
          name: s.name || s.nameAr, nameAr: s.nameAr,
          price: Number(s.price), cost: Number(s.cost || 0),
          sku: s.sku || '', prepTime: s.prepTime ?? 15, isDefault: s.isDefault ?? false,
        })) } }),
        ...(extraIds !== undefined && { extras: { set: extraIds.map((id: string) => ({ id })) } }),
      },
      include: { sizes: true, extras: true, category: true },
    });
    console.log(`✅ Product updated in branch ${branchId}: ${product.nameAr}`);
    res.json(product);
  } catch (e: any) {
    console.error('Update product error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:productId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, productId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const product = await prisma.product.findFirst({ where: { id: productId, branchId } });
    if (!product) return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });

    const orderItemCount = await prisma.orderItem.count({ where: { productId } });

    if (orderItemCount > 0) {
      await prisma.product.update({
        where: { id: productId },
        data: { isActive: false, isAvailable: false },
      });
      console.log(`⚠️ Product deactivated (has ${orderItemCount} orders) in branch ${branchId}: ${product.nameAr}`);
      return res.json({ success: true, softDelete: true, message: 'تم تعطيل المنتج لوجود طلبات مرتبطة به' });
    }

    await prisma.product.delete({ where: { id: productId } });
    console.log(`🗑️ Product hard deleted from branch ${branchId}: ${product.nameAr}`);
    res.json({ success: true, hardDelete: true, message: 'تم حذف المنتج بنجاح' });
  } catch (e: any) {
    console.error('Delete product error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:productId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, productId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const product = await prisma.product.findFirst({ where: { id: productId, branchId } });
    if (!product) return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
    const updated = await prisma.product.update({
      where: { id: productId },
      data: { isActive: true, isAvailable: true },
      include: { sizes: true, extras: true, category: true },
    });
    console.log(`✅ Product reactivated in branch ${branchId}: ${product.nameAr}`);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate product error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:productId/force', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, productId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const product = await prisma.product.findFirst({ where: { id: productId, branchId } });
    if (!product) return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
    const orderCount = await prisma.orderItem.count({ where: { productId } });
    // ProductSizes cascade-delete; OrderItem.productId/sizeId → NULL via onDelete: SetNull
    await prisma.product.delete({ where: { id: productId } });
    console.log(`💥 Product FORCE DELETED from branch ${branchId}: ${product.nameAr} (${orderCount} orders preserved)`);
    res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للمنتج', orderCount });
  } catch (e: any) {
    console.error('Force delete product error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
