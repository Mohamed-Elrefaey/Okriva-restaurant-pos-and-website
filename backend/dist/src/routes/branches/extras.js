"use strict";
var __createBinding = (this && this.__createBinding) || (Object.create ? (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    var desc = Object.getOwnPropertyDescriptor(m, k);
    if (!desc || ("get" in desc ? !m.__esModule : desc.writable || desc.configurable)) {
      desc = { enumerable: true, get: function() { return m[k]; } };
    }
    Object.defineProperty(o, k2, desc);
}) : (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    o[k2] = m[k];
}));
var __setModuleDefault = (this && this.__setModuleDefault) || (Object.create ? (function(o, v) {
    Object.defineProperty(o, "default", { enumerable: true, value: v });
}) : function(o, v) {
    o["default"] = v;
});
var __importStar = (this && this.__importStar) || (function () {
    var ownKeys = function(o) {
        ownKeys = Object.getOwnPropertyNames || function (o) {
            var ar = [];
            for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) ar[ar.length] = k;
            return ar;
        };
        return ownKeys(o);
    };
    return function (mod) {
        if (mod && mod.__esModule) return mod;
        var result = {};
        if (mod != null) for (var k = ownKeys(mod), i = 0; i < k.length; i++) if (k[i] !== "default") __createBinding(result, mod, k[i]);
        __setModuleDefault(result, mod);
        return result;
    };
})();
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const multer_1 = __importDefault(require("multer"));
const XLSX = __importStar(require("xlsx"));
const index_1 = require("../../index");
const auth_1 = require("../../middleware/auth");
const _branchGuard_1 = require("./_branchGuard");
const router = (0, express_1.Router)({ mergeParams: true });
const upload = (0, multer_1.default)({ storage: multer_1.default.memoryStorage() });
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const extras = await index_1.prisma.globalExtra.findMany({
            where: { branchId },
            orderBy: { createdAt: 'desc' },
        });
        res.json(extras);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.post('/upload', auth_1.requireAdmin, upload.single('file'), async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        if (!req.file)
            return res.status(400).json({ error: 'لم يتم رفع ملف' });
        const workbook = XLSX.read(req.file.buffer, { type: 'buffer' });
        const sheetName = workbook.SheetNames[0];
        const worksheet = workbook.Sheets[sheetName];
        const data = XLSX.utils.sheet_to_json(worksheet);
        if (!data || data.length === 0)
            return res.status(400).json({ error: 'الملف فارغ' });
        const existingExtras = await index_1.prisma.globalExtra.findMany({ where: { branchId } });
        const existingNamesAr = new Set(existingExtras.map(e => e.nameAr));
        const existingNames = new Set(existingExtras.map(e => e.name));
        const errors = [];
        const extrasToCreate = [];
        for (let i = 0; i < data.length; i++) {
            const row = data[i];
            const rowNum = i + 2;
            const name = (row['name'] || row['Name'] || row['english'] || row['English'] || row['الاسم_انجليزي'] || '');
            const nameAr = (row['nameAr'] || row['NameAr'] || row['arabic'] || row['Arabic'] || row['الاسم_عربي'] || row['الاسم'] || '');
            const price = row['price'] || row['Price'] || row['السعر'];
            const isActiveRaw = row['isActive'] || row['IsActive'] || row['active'] || row['نشط'] || 'نعم';
            const description = (row['description'] || row['Description'] || row['الوصف'] || null);
            if (!name.trim()) {
                errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' });
                continue;
            }
            if (!nameAr.trim()) {
                errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' });
                continue;
            }
            if (price === null || price === undefined || price === '') {
                errors.push({ row: rowNum, message: 'السعر مطلوب' });
                continue;
            }
            const priceNum = parseFloat(String(price));
            if (isNaN(priceNum) || priceNum < 0) {
                errors.push({ row: rowNum, message: 'السعر يجب أن يكون رقماً موجباً' });
                continue;
            }
            if (existingNamesAr.has(nameAr.trim())) {
                errors.push({ row: rowNum, message: `"${nameAr.trim()}" موجود بالفعل في هذا الفرع` });
                continue;
            }
            if (existingNames.has(name.trim())) {
                errors.push({ row: rowNum, message: `"${name.trim()}" موجود بالفعل في هذا الفرع` });
                continue;
            }
            const existingInBatch = extrasToCreate.find(e => e.nameAr === nameAr.trim() || e.name === name.trim());
            if (existingInBatch) {
                errors.push({ row: rowNum, message: `"${nameAr.trim()}" مكرر في نفس الملف` });
                continue;
            }
            const isActiveStr = String(isActiveRaw ?? '').toLowerCase();
            const isActive = isActiveRaw === true || isActiveStr === 'نعم' || isActiveStr === 'yes' || isActiveStr === 'true' || isActiveStr === 'نشط' || isActiveRaw === 1;
            extrasToCreate.push({ name: name.trim(), nameAr: nameAr.trim(), price: priceNum, isActive, description, branchId });
        }
        if (errors.length > 0 && extrasToCreate.length === 0) {
            return res.status(400).json({ success: false, count: 0, errors, message: `فشل إضافة جميع الإضافات (${errors.length} أخطاء)` });
        }
        if (extrasToCreate.length > 0) {
            await index_1.prisma.globalExtra.createMany({ data: extrasToCreate });
        }
        const newExtras = await index_1.prisma.globalExtra.findMany({ where: { branchId }, orderBy: { nameAr: 'asc' } });
        res.json({
            success: true, count: extrasToCreate.length,
            errors: errors.length > 0 ? errors : undefined,
            extras: newExtras,
            message: errors.length > 0 ? `تم إضافة ${extrasToCreate.length} إضافة، فشل ${errors.length} إضافة` : `تم إضافة ${extrasToCreate.length} إضافة بنجاح`
        });
    }
    catch (error) {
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
    }
    catch (error) {
        res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' });
    }
});
router.get('/:extraId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, extraId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const extra = await index_1.prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
        if (!extra)
            return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
        res.json(extra);
    }
    catch (e) {
        res.status(500).json({ error: e.message });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const { name, nameAr, description, price, isActive } = req.body;
        if (!nameAr || price === undefined)
            return res.status(400).json({ error: 'الاسم والسعر مطلوبان' });
        const extra = await index_1.prisma.globalExtra.create({
            data: { branchId, name: name || nameAr, nameAr, description: description || null, price: Number(price), isActive: isActive ?? true },
        });
        console.log(`✅ Extra created in branch ${branchId}: ${extra.nameAr}`);
        res.status(201).json(extra);
    }
    catch (e) {
        console.error('Create extra error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:extraId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, extraId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
        const { name, nameAr, description, price, isActive } = req.body;
        const extra = await index_1.prisma.globalExtra.update({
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
    }
    catch (e) {
        console.error('Update extra error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:extraId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, extraId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const extra = await index_1.prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
        if (!extra)
            return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
        const usageCount = await index_1.prisma.orderItemExtra.count({ where: { extraId } });
        if (usageCount > 0) {
            await index_1.prisma.globalExtra.update({ where: { id: extraId }, data: { isActive: false } });
            return res.json({ success: true, softDelete: true, message: 'تم تعطيل الإضافة لوجود طلبات مرتبطة بها' });
        }
        await index_1.prisma.globalExtra.delete({ where: { id: extraId } });
        console.log(`🗑️ Extra deleted from branch ${branchId}: ${extra.nameAr}`);
        res.json({ success: true, hardDelete: true, message: 'تم حذف الإضافة بنجاح' });
    }
    catch (e) {
        console.error('Delete extra error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:extraId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, extraId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const extra = await index_1.prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
        if (!extra)
            return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
        const updated = await index_1.prisma.globalExtra.update({
            where: { id: extraId },
            data: { isActive: true },
        });
        console.log(`✅ Extra reactivated in branch ${branchId}: ${updated.nameAr}`);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate extra error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:extraId/force', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, extraId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const extra = await index_1.prisma.globalExtra.findFirst({ where: { id: extraId, branchId } });
        if (!extra)
            return res.status(404).json({ error: 'الإضافة غير موجودة في هذا الفرع' });
        const orderCount = await index_1.prisma.orderItemExtra.count({ where: { extraId } });
        // Implicit join table _ProductToGlobalExtra is auto-cleaned by Prisma M2M
        // OrderItemExtra.extraId → NULL via onDelete: SetNull
        await index_1.prisma.globalExtra.delete({ where: { id: extraId } });
        console.log(`💥 Extra FORCE DELETED from branch ${branchId}: ${extra.nameAr} (${orderCount} order items preserved)`);
        res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للإضافة', orderCount });
    }
    catch (e) {
        console.error('Force delete extra error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=extras.js.map