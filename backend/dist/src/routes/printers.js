"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
router.get('/', async (req, res) => {
    try {
        const printers = await index_1.prisma.printer.findMany({
            orderBy: [{ type: 'asc' }, { name: 'asc' }],
        });
        res.json(printers);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في جلب الطابعات' });
    }
});
router.post('/', async (req, res) => {
    try {
        const { name, type, connection, address, isDefault } = req.body;
        if (isDefault) {
            await index_1.prisma.printer.updateMany({
                where: { type },
                data: { isDefault: false },
            });
        }
        const printer = await index_1.prisma.printer.create({
            data: { name, type, connection, address, isDefault: isDefault || false },
        });
        res.json(printer);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في إضافة الطابعة' });
    }
});
router.put('/:id', async (req, res) => {
    try {
        const { name, type, connection, address, isActive, isDefault } = req.body;
        if (isDefault) {
            await index_1.prisma.printer.updateMany({
                where: { type },
                data: { isDefault: false },
            });
        }
        const printer = await index_1.prisma.printer.update({
            where: { id: req.params.id },
            data: { name, type, connection, address, isActive, isDefault },
        });
        res.json(printer);
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في تحديث الطابعة' });
    }
});
router.post('/:id/test', async (req, res) => {
    try {
        const printer = await index_1.prisma.printer.findUnique({
            where: { id: req.params.id },
        });
        if (!printer) {
            return res.status(404).json({ error: 'الطابعة غير موجودة' });
        }
        // Simulate print test - in production, would send to actual printer
        console.log(`🖨️ Test print to ${printer.name} (${printer.connection})`);
        res.json({ success: true, message: `تم إرسال اختبار الطباعة إلى ${printer.name}` });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في اختبار الطابعة' });
    }
});
router.delete('/:id', async (req, res) => {
    try {
        await index_1.prisma.printer.update({
            where: { id: req.params.id },
            data: { isActive: false },
        });
        res.json({ success: true });
    }
    catch (error) {
        res.status(500).json({ error: 'خطأ في حذف الطابعة' });
    }
});
exports.default = router;
//# sourceMappingURL=printers.js.map