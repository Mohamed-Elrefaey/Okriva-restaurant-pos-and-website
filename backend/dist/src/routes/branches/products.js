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
function generateSKU(productNameAr, sizeNameAr, index) {
    const cleaned = productNameAr.replace(/[^\u0600-\u06FFa-zA-Z0-9]/g, '').toUpperCase();
    const productCode = cleaned.substring(0, 3) || 'PRD';
    const sizeCode = sizeNameAr.replace(/[^\u0600-\u06FFa-zA-Z0-9]/g, '').substring(0, 2).toUpperCase() || 'SZ';
    return `${productCode}-${sizeCode}-${Date.now()}-${index}`;
}
router.get('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const products = await index_1.prisma.product.findMany({
            where: { branchId },
            include: { sizes: true, extras: true, category: { select: { id: true, nameAr: true, name: true } } },
            orderBy: { createdAt: 'desc' },
        });
        res.json(products);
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
        const categories = await index_1.prisma.category.findMany({ where: { branchId } });
        const categoryMap = new Map();
        for (const cat of categories) {
            categoryMap.set(cat.nameAr, cat.id);
            categoryMap.set(cat.name, cat.id);
        }
        const workbook = XLSX.read(req.file.buffer, { type: 'buffer' });
        const sheetName = workbook.SheetNames[0];
        const worksheet = workbook.Sheets[sheetName];
        const data = XLSX.utils.sheet_to_json(worksheet);
        if (!data || data.length === 0)
            return res.status(400).json({ error: 'الملف فارغ' });
        const errors = [];
        let createdCount = 0;
        const headers = Object.keys(data[0]);
        const sizeColumns = [];
        for (let i = 1; i <= 10; i++) {
            const nameCol = `size${i}_name`;
            const priceCol = `size${i}_price`;
            if (headers.includes(nameCol) || headers.includes(priceCol))
                sizeColumns.push({ nameCol, priceCol, index: i });
        }
        for (let i = 0; i < data.length; i++) {
            const row = data[i];
            const rowNum = i + 2;
            const nameAr = (row['nameAr'] || row['الاسم_عربي'] || row['الاسم (عربي)'] || row['العربي'] || '');
            const name = (row['name'] || row['الاسم_انجليزي'] || row['الاسم (انجليزي)'] || row['الاسم'] || '');
            const categoryName = (row['category'] || row['القسم'] || row['Category'] || '');
            const type = (row['type'] || row['نوع المنتج'] || row['النوع'] || 'fixed').toLowerCase();
            const isActiveRaw = row['isActive'] || row['نشط'] || row['active'];
            const isAvailableRaw = row['isAvailable'] || row['متوفر'] || row['available'];
            const description = (row['description'] || row['الوصف'] || null);
            const prepTimeRaw = row['prepTime'] || row['وقت_التحضير'] || row['prep_time'] || 15;
            if (!nameAr.trim()) {
                errors.push({ row: rowNum, message: 'الاسم بالعربية مطلوب' });
                continue;
            }
            if (!name.trim()) {
                errors.push({ row: rowNum, message: 'الاسم بالإنجليزية مطلوب' });
                continue;
            }
            if (!categoryName.toString().trim()) {
                errors.push({ row: rowNum, message: 'القسم مطلوب' });
                continue;
            }
            const categoryId = categoryMap.get(categoryName.toString().trim());
            if (!categoryId) {
                errors.push({ row: rowNum, message: `القسم "${categoryName}" غير موجود في هذا الفرع — يرجى رفع الأقسام أولاً` });
                continue;
            }
            const sizes = [];
            let hasValidSize = false;
            for (const sizeCol of sizeColumns) {
                const sizeNameAr = row[sizeCol.nameCol];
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
            if (type !== 'weight' && !hasValidSize) {
                errors.push({ row: rowNum, message: 'يجب إضافة مقاس واحد على الأقل' });
                continue;
            }
            const isActiveStr = String(isActiveRaw ?? '').toLowerCase();
            const isAvailableStr = String(isAvailableRaw ?? '').toLowerCase();
            const isActive = isActiveRaw === true || isActiveStr === 'نعم' || isActiveStr === 'yes' || isActiveStr === 'true' || isActiveStr === 'نشط' || isActiveRaw === 1;
            const isAvailable = isAvailableRaw === true || isAvailableStr === 'نعم' || isAvailableStr === 'yes' || isAvailableStr === 'true' || isAvailableStr === 'متوفر' || isAvailableRaw === 1;
            try {
                const basePrice = sizes.length > 0 ? sizes[0].price : 0;
                await index_1.prisma.product.create({
                    data: {
                        name: name.toString().trim(), nameAr: nameAr.toString().trim(), description, categoryId,
                        basePrice, cost: 0, prepTime: parseInt(String(prepTimeRaw)) || 15,
                        type: type === 'weight' ? 'weight' : 'fixed', isActive, isAvailable, branchId,
                        sizes: sizes.length > 0 ? { create: sizes } : undefined,
                    }
                });
                createdCount++;
            }
            catch (dbError) {
                errors.push({ row: rowNum, message: `خطأ في الحفظ: ${dbError.message}` });
            }
        }
        const allProducts = await index_1.prisma.product.findMany({ where: { branchId }, include: { sizes: true, category: true }, orderBy: { createdAt: 'desc' } });
        if (errors.length > 0 && createdCount === 0) {
            return res.status(400).json({ success: false, count: 0, errors, products: allProducts, message: `فشل إضافة جميع المنتجات (${errors.length} أخطاء)` });
        }
        res.json({
            success: true, count: createdCount,
            errors: errors.length > 0 ? errors : undefined,
            products: allProducts,
            message: errors.length > 0 ? `تم إضافة ${createdCount} منتج، فشل ${errors.length} منتج` : `تم إضافة ${createdCount} منتج بنجاح`
        });
    }
    catch (error) {
        console.error('Upload products error:', error);
        res.status(500).json({ error: error.message || 'خطأ في رفع الملف' });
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
    }
    catch (error) {
        res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' });
    }
});
router.get('/:productId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, productId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const product = await index_1.prisma.product.findFirst({
            where: { id: productId, branchId },
            include: { sizes: true, extras: true, category: true },
        });
        if (!product)
            return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
        res.json(product);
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
        const { name, nameAr, description, descriptionAr, categoryId, type, isActive, isAvailable, cost, sizes, extraIds } = req.body;
        if (!nameAr || !categoryId)
            return res.status(400).json({ error: 'الاسم والفئة مطلوبان' });
        const catExists = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
        if (!catExists)
            return res.status(400).json({ error: 'الفئة لا تنتمي لهذا الفرع' });
        const product = await index_1.prisma.product.create({
            data: {
                branchId, name: name || nameAr, nameAr,
                description: description || null,
                descriptionAr: descriptionAr || null,
                categoryId, type: type || 'FIXED',
                basePrice: sizes?.length ? Number(sizes[0].price) : 0,
                isActive: isActive ?? true,
                isAvailable: isAvailable ?? true,
                cost: cost ?? 0,
                sizes: sizes?.length ? { create: sizes.map((s) => ({
                        name: s.name || s.nameAr, nameAr: s.nameAr,
                        price: Number(s.price), cost: Number(s.cost || 0),
                        sku: s.sku || '', prepTime: s.prepTime ?? 15, isDefault: s.isDefault ?? false,
                    })) } : undefined,
                extras: extraIds?.length ? { connect: extraIds.map((id) => ({ id })) } : undefined,
            },
            include: { sizes: true, extras: true, category: true },
        });
        console.log(`✅ Product created in branch ${branchId}: ${product.nameAr}`);
        res.status(201).json(product);
    }
    catch (e) {
        console.error('Create product error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.put('/:productId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, productId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const existing = await index_1.prisma.product.findFirst({ where: { id: productId, branchId } });
        if (!existing)
            return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
        const { name, nameAr, description, descriptionAr, categoryId, type, isActive, isAvailable, cost, sizes, extraIds } = req.body;
        if (categoryId) {
            const catExists = await index_1.prisma.category.findFirst({ where: { id: categoryId, branchId } });
            if (!catExists)
                return res.status(400).json({ error: 'الفئة لا تنتمي لهذا الفرع' });
        }
        if (sizes !== undefined) {
            await index_1.prisma.productSize.deleteMany({ where: { productId } });
        }
        const product = await index_1.prisma.product.update({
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
                ...(sizes?.length && { sizes: { create: sizes.map((s) => ({
                            name: s.name || s.nameAr, nameAr: s.nameAr,
                            price: Number(s.price), cost: Number(s.cost || 0),
                            sku: s.sku || '', prepTime: s.prepTime ?? 15, isDefault: s.isDefault ?? false,
                        })) } }),
                ...(extraIds !== undefined && { extras: { set: extraIds.map((id) => ({ id })) } }),
            },
            include: { sizes: true, extras: true, category: true },
        });
        console.log(`✅ Product updated in branch ${branchId}: ${product.nameAr}`);
        res.json(product);
    }
    catch (e) {
        console.error('Update product error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:productId', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, productId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const product = await index_1.prisma.product.findFirst({ where: { id: productId, branchId } });
        if (!product)
            return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
        const orderItemCount = await index_1.prisma.orderItem.count({ where: { productId } });
        if (orderItemCount > 0) {
            await index_1.prisma.product.update({
                where: { id: productId },
                data: { isActive: false, isAvailable: false },
            });
            console.log(`⚠️ Product deactivated (has ${orderItemCount} orders) in branch ${branchId}: ${product.nameAr}`);
            return res.json({ success: true, softDelete: true, message: 'تم تعطيل المنتج لوجود طلبات مرتبطة به' });
        }
        await index_1.prisma.product.delete({ where: { id: productId } });
        console.log(`🗑️ Product hard deleted from branch ${branchId}: ${product.nameAr}`);
        res.json({ success: true, hardDelete: true, message: 'تم حذف المنتج بنجاح' });
    }
    catch (e) {
        console.error('Delete product error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.post('/:productId/reactivate', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, productId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const product = await index_1.prisma.product.findFirst({ where: { id: productId, branchId } });
        if (!product)
            return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
        const updated = await index_1.prisma.product.update({
            where: { id: productId },
            data: { isActive: true, isAvailable: true },
            include: { sizes: true, extras: true, category: true },
        });
        console.log(`✅ Product reactivated in branch ${branchId}: ${product.nameAr}`);
        res.json(updated);
    }
    catch (e) {
        console.error('Reactivate product error:', e);
        res.status(500).json({ error: e.message });
    }
});
router.delete('/:productId/force', auth_1.requireAdmin, async (req, res) => {
    try {
        const { branchId, productId } = req.params;
        if (!await (0, _branchGuard_1.guardBranch)(req, res, branchId))
            return;
        const product = await index_1.prisma.product.findFirst({ where: { id: productId, branchId } });
        if (!product)
            return res.status(404).json({ error: 'المنتج غير موجود في هذا الفرع' });
        const orderCount = await index_1.prisma.orderItem.count({ where: { productId } });
        // ProductSizes cascade-delete; OrderItem.productId/sizeId → NULL via onDelete: SetNull
        await index_1.prisma.product.delete({ where: { id: productId } });
        console.log(`💥 Product FORCE DELETED from branch ${branchId}: ${product.nameAr} (${orderCount} orders preserved)`);
        res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للمنتج', orderCount });
    }
    catch (e) {
        console.error('Force delete product error:', e);
        res.status(500).json({ error: e.message });
    }
});
exports.default = router;
//# sourceMappingURL=products.js.map