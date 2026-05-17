import { Router } from 'express';
import multer from 'multer';
import * as XLSX from 'xlsx';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { guardBranch } from './_branchGuard';

const router = Router({ mergeParams: true });
const upload = multer({ storage: multer.memoryStorage() });

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const extras = await prisma.globalExtra.findMany({
      where: { branchId },
      orderBy: { createdAt: 'desc' },
    });
    res.json(extras);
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

    const existingExtras = await prisma.globalExtra.findMany({ where: { branchId } });
    const existingNamesAr = new Set(existingExtras.map(e => e.nameAr));
    const existingNames = new Set(existingExtras.map(e => e.name));

    const errors: { row: number; message: string }[] = [];
    const extrasToCreate: { name: string; nameAr: string; price: number; isActive: boolean; description?: string | null; branchId: string }[] = [];

    for (let i = 0; i < data.length; i++) {
      const row = data[i];
      const rowNum = i + 2;
      const name = (row['name'] || row['Name'] || row['english'] || row['English'] || row['الاسم_انجليزي'] || '') as string;
      const nameAr = (row['nameAr'] || row['NameAr'] || row['arabic'] || row['Arabic'] || row['الاسم_عربي'] || row['الاسم'] || '') as string;
      const price = row['price'] || row['Price'] || row['السعر'];
      const isActiveRaw = row['isActive'] || row['IsActive'] || row['active'] || row['نشط'] || 'نعم';
      const description = (row['description'] || row['Description'] || row['الوصف'] || null) as string | null;

      if (!name.trim()) { errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' }); continue; }
      if (!nameAr.trim()) { errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' }); continue; }
      if (price === null || price === undefined || price === '') { errors.push({ row: rowNum, message: 'السعر مطلوب' }); continue; }

      const priceNum = parseFloat(String(price));
      if (isNaN(priceNum) || priceNum < 0) { errors.push({ row: rowNum, message: 'السعر يجب أن يكون رقماً موجباً' }); continue; }

      if (existingNamesAr.has(nameAr.trim())) { errors.push({ row: rowNum, message: `"${nameAr.trim()}" موجود بالفعل في هذا الفرع` }); continue; }
      if (existingNames.has(name.trim())) { errors.push({ row: rowNum, message: `"${name.trim()}" موجود بالفعل في هذا الفرع` }); continue; }

      const existingInBatch = extrasToCreate.find(e => e.nameAr === nameAr.trim() || e.name === name.trim());
      if (existingInBatch) { errors.push({ row: rowNum, message: `"${nameAr.trim()}" مكرر في نفس الملف` }); continue; }

      const isActiveStr = String(isActiveRaw ?? '').toLowerCase();
      const isActive = isActiveRaw === true || isActiveStr === 'نعم' || isActiveStr === 'yes' || isActiveStr === 'true' || isActiveStr === 'نشط' || isActiveRaw === 1;

      extrasToCreate.push({ name: name.trim(), nameAr: nameAr.trim(), price: priceNum, isActive, description, branchId });
    }

    if (errors.length > 0 && extrasToCreate.length === 0) {
      return res.status(400).json({ success: false, count: 0, errors, message: `فشل إضافة جميع الإضافات (${errors.length} أخطاء)` });
    }

    if (extrasToCreate.length > 0) { await prisma.globalExtra.createMany({ data: extrasToCreate }); }

    const newExtras = await prisma.globalExtra.findMany({ where: { branchId }, orderBy: { nameAr: 'asc' } });

    res.json({
      success: true, count: extrasToCreate.length,
      errors: errors.length > 0 ? errors : undefined,
      extras: newExtras,
      message: errors.length > 0 ? `تم إضافة ${extrasToCreate.length} إضافة، فشل ${errors.length} إضافة` : `تم إضافة ${extrasToCreate.length} إضافة بنجاح`
    });
  } catch (error: any) {
    console.error('Upload extras error:', error);
    res.status(500).json({ error: error.message || 'خطأ في رفع الملف' });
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

router.get('/:extraId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, extraId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const extra = await prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
    if (!extra) return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
    res.json(extra);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { name, nameAr, description, price, isActive } = req.body;
    if (!nameAr || price === undefined) return res.status(400).json({ error: 'الاسم والسعر مطلوبان' });
    const extra = await prisma.globalExtra.create({
      data: { branchId, name: name || nameAr, nameAr, description: description || null, price: Number(price), isActive: isActive ?? true },
    });
    console.log(`✅ Extra created in branch ${branchId}: ${extra.nameAr}`);
    res.status(201).json(extra);
  } catch (e: any) {
    console.error('Create extra error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:extraId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, extraId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
    if (!existing) return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
    const { name, nameAr, description, price, isActive } = req.body;
    const extra = await prisma.globalExtra.update({
      where: { id: extraId },
      data: {
        ...(name !== undefined && { name }),
        ...(nameAr !== undefined && { nameAr }),
        ...(description !== undefined && { description }),
        ...(price !== undefined && { price: Number(price) }),
        ...(isActive !== undefined && { isActive }),
      },
    });
    console.log(`✅ Extra updated in branch ${branchId}: ${extra.nameAr}`);
    res.json(extra);
  } catch (e: any) {
    console.error('Update extra error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:extraId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, extraId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const extra = await prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
    if (!extra) return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
    const usageCount = await prisma.orderItemExtra.count({ where: { extraId } });
    if (usageCount > 0) {
      await prisma.globalExtra.update({ where: { id: extraId }, data: { isActive: false } });
      return res.json({ success: true, softDelete: true, message: 'تم تعطيل الإضافة لوجود طلبات مرتبطة بها' });
    }
    await prisma.globalExtra.delete({ where: { id: extraId } });
    console.log(`🗑️ Extra deleted from branch ${branchId}: ${extra.nameAr}`);
    res.json({ success: true, hardDelete: true, message: 'تم حذف الإضافة بنجاح' });
  } catch (e: any) {
    console.error('Delete extra error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:extraId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, extraId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const extra = await prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
    if (!extra) return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
    const updated = await prisma.globalExtra.update({
      where: { id: extraId },
      data: { isActive: true },
    });
    console.log(`✅ Extra reactivated in branch ${branchId}: ${updated.nameAr}`);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate extra error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:extraId/force', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, extraId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const extra = await prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
    if (!extra) return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
    const orderCount = await prisma.orderItemExtra.count({ where: { extraId } });
    // Implicit join table _ProductToGlobalExtra is auto-cleaned by Prisma M2M
    // OrderItemExtra.extraId → NULL via onDelete: SetNull
    await prisma.globalExtra.delete({ where: { id: extraId } });
    console.log(`💥 Extra FORCE DELETED from branch ${branchId}: ${extra.nameAr} (${orderCount} order items preserved)`);
    res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للإضافة', orderCount });
  } catch (e: any) {
    console.error('Force delete extra error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
