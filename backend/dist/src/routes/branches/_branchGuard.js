"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.guardBranch = guardBranch;
const index_1 = require("../../index");
/**
 * Verify that branchId from URL belongs to the authenticated user's restaurant.
 * Returns the branch on success, sends 403 and returns null on failure.
 */
async function guardBranch(req, res, branchId) {
    const restaurantId = req.user?.restaurantId;
    if (!restaurantId) {
        res.status(401).json({ error: 'غير مصرح' });
        return null;
    }
    const branch = await index_1.prisma.branch.findFirst({
        where: { id: branchId, restaurantId, isActive: true },
    });
    if (!branch) {
        res.status(403).json({ error: 'لا يحق لك الوصول إلى هذا الفرع' });
        return null;
    }
    return branch;
}
//# sourceMappingURL=_branchGuard.js.map