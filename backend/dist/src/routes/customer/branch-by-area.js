"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const router = (0, express_1.Router)();
router.get('/branch/by-area', async (req, res) => {
    try {
        const { areaId } = req.query;
        if (!areaId) {
            return res.status(400).json({ error: 'areaId مطلوب' });
        }
        const area = await index_1.prisma.area.findUnique({
            where: { id: areaId },
            include: {
                branch: {
                    select: {
                        id: true,
                        name: true,
                        nameAr: true,
                        slug: true,
                        isActive: true,
                        acceptingWebOrders: true,
                    },
                },
            },
        });
        if (!area) {
            return res.status(404).json({ error: 'المنطقة غير موجودة' });
        }
        if (!area.isActive) {
            return res.status(400).json({ error: 'هذه المنطقة غير متاحة حالياً' });
        }
        if (!area.branch.isActive) {
            return res.status(400).json({ error: 'الفرع غير نشط' });
        }
        res.json({
            branchId: area.branchId,
            branchName: area.branch.nameAr || area.branch.name,
            deliveryFee: area.deliveryFee,
            estimatedTime: area.estimatedTime,
            acceptingWebOrders: area.branch.acceptingWebOrders,
        });
    }
    catch (error) {
        console.error('Get branch by area error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=branch-by-area.js.map