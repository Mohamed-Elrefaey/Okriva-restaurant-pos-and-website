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
        const categories = await index_1.prisma.category.findMany({
            where: { branchId },
            include: { _count: { select: { products: true } } },
            orderBy: { sortOrder: 'asc' },
        });
        res.json(categories);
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
        const upserted = [];
        const errors = [];
        const incomingNames = [];
        for (let i = 0; i < data.length; i++) {
            const row = data[i];
            const rowNum = i + 2;
            const name = (row['name'] || row['Name'] || row['english'] || row['English'] || row['الاسم'] || '');
            const nameAr = (row['nameAr'] || row['NameAr'] || row['arabic'] || row['Arabic'] || row['الاسم_عربي'] || row['الاسم بالعربية'] || '');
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
            const existing = await index_1.prisma.category.findFirst({
                where: { branchId, OR: [{ name: name.trim() }, { nameAr: nameAr.trim() }] }
            });
            if (existing) {
                // Update existing category (name, order, and reactivate if it was inactive)
                await index_1.prisma.category.update({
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
            }
            else {
                // Create new category
                await index_1.prisma.category.create({
                    data: { branchId, name: name.trim(), nameAr: nameAr.trim(), sortOrder, isActive: true },
                });
                upserted.push({ name: name.trim(), nameAr: nameAr.trim(), action: 'created' });
            }
        }
        // ── Sync: delete categories in DB that are NOT in the Excel ────────────
        let deletedCount = 0;
        let deletedProductCount = 0;
        const categoriesInDb = await index_1.prisma.category.findMany({
            where: { branchId },
            select: { id: true, name: true, nameAr: true },
        });
        const categoriesToDelete = categoriesInDb.filter((cat) => !incomingNames.includes(cat.name));
        if (categoriesToDelete.length > 0) {
            const idsToDelete = categoriesToDelete.map((c) => c.id);
            await index_1.prisma.$transaction(async (tx) => {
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
        const newCategories = await index_1.prisma.category.findMany({
            where: { branchId },
            orderBy: { sortOrder: 'asc' },
            include: { _count: { select: { products: true } } },
        });
        const totalUpserted = upserted.length;
        const created = upserted.filter((u) => u.action === 'created').length;
        const updated = upserted.filter((u) => u.action === 'updated').length;
        const reactivated = upserted.filter((u) => u.action === 'reactivated').length;
        let message;
        if (errors.length > 0) {
            message = `تمت معالجة ${totalUpserted} قسم (${created} جديد، ${updated} تحديث، ${reactivated} إعادة تفعيل)، فشل ${errors.length} قسم`;
        }
        else {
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
    }
    catch (error) {
        console.error('Upload categories error:', error);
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
    }
    catch (error) {
        res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' });
    }
});
router.get('/:categoryId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, categoryId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const cat = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
        if (!cat)
            return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
        res.json(cat);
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
        const { name, nameAr, sortOrder, isActive, details } = req.body;
        if (!nameAr)
            return res.status(400).json({ error: 'اسم الفئة مطلوب' });
        const existing = await index_1.prisma.category.findFirst({ where: { branchId, nameAr } });
        if (existing)
            return res.status(400).json({ error: 'هذه الفئة موجودة بالفعل في هذا الفرع' });
        const category = await index_1.prisma.category.create({
            data: { branchId, name: name || nameAr, nameAr, sortOrder: sortOrder ?? 0, isActive: isActive ?? true, details },
        });
        console.log(`✅ Category created in branch ${branchId}: ${category.nameAr}`);
        res.status(201).json(category);
    }
    catch (e) {
        console.error('Create category error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:categoryId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, categoryId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
        const { name, nameAr, sortOrder, isActive, details } = req.body;
        const category = await index_1.prisma.category.update({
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
    }
    catch (e) {
        console.error('Update category error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:categoryId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, categoryId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const cat = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
        if (!cat)
            return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
        // Fetch product IDs before deletion for the audit log / response
        const products = await index_1.prisma.product.findMany({
            where: { categoryId, branchId },
            select: { id: true },
        });
        const deletedProductIds = products.map((p) => p.id);
        await index_1.prisma.$transaction(async (tx) => {
            // Delete products first — cascades to ProductSize; SetNull on OrderItem.productId
            if (deletedProductIds.length > 0) {
                await tx.product.deleteMany({ where: { categoryId, branchId } });
            }
            await tx.category.delete({ where: { id: categoryId } });
        });
        console.log(`🗑️ Category "${cat.nameAr}" permanently deleted from branch ${branchId}` +
            (deletedProductIds.length > 0 ? ` — ${deletedProductIds.length} products also deleted` : ''));
        res.json({
            success: true,
            deletedCategory: { id: cat.id, name: cat.name, nameAr: cat.nameAr },
            deletedProductsCount: deletedProductIds.length,
            deletedProductIds,
        });
    }
    catch (e) {
        console.error('Delete category error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:categoryId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, categoryId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const cat = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
        if (!cat)
            return res.status(404).json({ error: 'الفئة غير موجودة في هذا الفرع' });
        const updated = await index_1.prisma.category.update({
            where: { id: categoryId },
            data: { isActive: true },
        });
        console.log(`✅ Category reactivated in branch ${branchId}: ${updated.nameAr}`);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate category error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=categories.js.map