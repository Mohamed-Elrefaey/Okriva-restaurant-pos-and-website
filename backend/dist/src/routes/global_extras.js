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
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const XLSX = __importStar(require("xlsx"));
const index_1 = require("../index");
const auth_1 = require("../middleware/auth");
const router = (0, express_1.Router)();
router.get('/', async (req, res) => {
    try {
        const restaurantSlug = req.query.restaurantSlug || req.restaurantSlug;
        let branchId = req.query.restaurantId || req.branchId;
        if (!branchId && restaurantSlug) {
            const restaurant = await index_1.prisma.branch.findUnique({ where: { slug: restaurantSlug } });
            if (restaurant)
                branchId = restaurant.id;
        }
        const where = { isActive: true };
        if (branchId) {
            where.branchId = branchId;
        }
        const extras = await index_1.prisma.globalExtra.findMany({
            where,
            orderBy: { nameAr: 'asc' },
        });
        res.json(extras);
    }
    catch (error) {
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
    }
    catch (error) {
        res.status(500).json({ error: error.message || 'خطأ في تحميل القالب' });
    }
});
router.get('/:id', async (req, res) => {
    try {
        const restaurantSlug = req.query.restaurantSlug || req.restaurantSlug;
        let rid = req.query.restaurantId || req.branchId;
        if (!rid && restaurantSlug) {
            const restaurant = await index_1.prisma.branch.findUnique({ where: { slug: restaurantSlug } });
            if (restaurant)
                rid = restaurant.id;
        }
        if (!rid) {
            return res.status(400).json({ error: 'معرف المطعم مطلوب' });
        }
        const extra = await index_1.prisma.globalExtra.findFirst({
            where: { id: req.params.id, branchId: rid },
        });
        if (!extra) {
            return res.status(404).json({ error: 'الإضافة غير موجودة' });
        }
        res.json(extra);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الإضافة' });
    }
});
router.post('/', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, price, description } = req.body;
        if (!nameAr || price == null) {
            return res.status(400).json({ error: 'الاسم والسعر مطلوبان' });
        }
        const extra = await index_1.prisma.globalExtra.create({
            data: {
                name: name || nameAr,
                nameAr,
                price,
                description,
                branchId: req.branchId,
            },
        });
        res.status(201).json(extra);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في إنشاء الإضافة' });
    }
});
router.put('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const { name, nameAr, price, description, isActive } = req.body;
        const result = await index_1.prisma.globalExtra.updateMany({
            where: { id: req.params.id, branchId: req.branchId },
            data: { name, nameAr, price, description, isActive },
        });
        if (result.count === 0) {
            return res.status(404).json({ error: 'الإضافة غير موجودة' });
        }
        const updated = await index_1.prisma.globalExtra.findUnique({ where: { id: req.params.id } });
        res.json(updated);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث الإضافة' });
    }
});
router.delete('/:id', auth_1.requireAdmin, async (req, res) => {
    try {
        const result = await index_1.prisma.globalExtra.deleteMany({
            where: { id: req.params.id, branchId: req.branchId },
        });
        if (result.count === 0) {
            return res.status(404).json({ error: 'الإضافة غير موجودة' });
        }
        res.json({ message: 'Extra deleted' });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في حذف الإضافة' });
    }
});
exports.default = router;
//# sourceMappingURL=global_extras.js.map