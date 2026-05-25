"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.requireBranchAuth = requireBranchAuth;
exports.requireBranchAdmin = requireBranchAdmin;
exports.optionalBranchAuth = optionalBranchAuth;
const jsonwebtoken_1 = __importDefault(require("jsonwebtoken"));
const index_1 = require("../index");
const JWT_SECRET = (() => {
    const s = process.env.JWT_SECRET;
    if (!s || s.length < 64) {
        throw new Error('JWT_SECRET is missing or too short (minimum 64 chars). ' +
            'Generate one with: node -e "console.log(require(\'crypto\').randomBytes(64).toString(\'hex\'))"');
    }
    return s;
})();
const JWT_PAYLOAD_KEYS = ['id', 'userId', 'role', 'branchId', 'restaurantId', 'branchSlug', 'restaurantSlug', 'name'];
function extractToken(req) {
    const authHeader = req.headers.authorization;
    if (authHeader) {
        const parts = authHeader.split(' ');
        if (parts.length === 2 && parts[0].toLowerCase() === 'bearer')
            return parts[1];
        return authHeader.replace('Bearer ', '');
    }
    if (req.query?.token && typeof req.query.token === 'string')
        return req.query.token;
    if (req.cookies?.token)
        return req.cookies.token;
    return null;
}
function decodeToken(token) {
    try {
        return jsonwebtoken_1.default.verify(token, JWT_SECRET);
    }
    catch {
        return null;
    }
}
/**
 * Core branch auth middleware.
 * - Decodes JWT → sets req.branchId from token.branchId
 * - Admin role: if X-Branch-ID header is present, validates that the branch
 *   belongs to the same restaurant as the token, then switches req.branchId
 * - Cashier role: branchId is locked to JWT value; X-Branch-ID is ignored
 */
async function requireBranchAuth(req, res, next) {
    const token = extractToken(req);
    if (!token) {
        return res.status(401).json({ error: 'غير مصرح - لا يوجد رمز دخول', code: 'NO_TOKEN' });
    }
    const decoded = decodeToken(token);
    if (!decoded) {
        return res.status(401).json({ error: 'غير مصرح - رمز دخول غير صالح', code: 'INVALID_TOKEN' });
    }
    const userId = decoded.id || decoded.userId || '';
    const role = (decoded.role || '').toLowerCase();
    let branchId = decoded.branchId || '';
    const restaurantId = decoded.restaurantId || '';
    if (!branchId) {
        return res.status(401).json({ error: 'رمز الدخول لا يحتوي على معرف الفرع', code: 'NO_BRANCH_IN_TOKEN' });
    }
    // Admin branch switching via X-Branch-ID header
    if (role === 'admin') {
        const overrideBranchId = req.headers['x-branch-id'];
        if (overrideBranchId && overrideBranchId !== branchId) {
            const targetBranch = await index_1.prisma.branch.findUnique({
                where: { id: overrideBranchId },
                select: { id: true, restaurantId: true, isActive: true },
            });
            if (!targetBranch) {
                return res.status(404).json({ error: 'الفرع المحدد غير موجود', code: 'BRANCH_NOT_FOUND' });
            }
            if (targetBranch.restaurantId !== restaurantId) {
                return res.status(403).json({ error: 'الفرع لا ينتمي لهذا المطعم', code: 'BRANCH_FORBIDDEN' });
            }
            if (!targetBranch.isActive) {
                return res.status(403).json({ error: 'الفرع غير نشط', code: 'BRANCH_INACTIVE' });
            }
            branchId = overrideBranchId;
        }
    }
    // Validate branch is still active
    const branch = await index_1.prisma.branch.findUnique({
        where: { id: branchId },
        select: { isActive: true, restaurantId: true },
    });
    if (!branch || !branch.isActive) {
        return res.status(403).json({ error: 'الفرع متوقف حالياً', code: 'BRANCH_INACTIVE' });
    }
    req.user = {
        id: userId,
        role,
        branchId,
        restaurantId,
        branchSlug: decoded.branchSlug,
        restaurantSlug: decoded.restaurantSlug,
        name: decoded.name,
    };
    req.userId = userId;
    req.userRole = role;
    req.branchId = branchId;
    req.restaurantId = restaurantId;
    req.branchSlug = decoded.branchSlug;
    req.restaurantSlug = decoded.restaurantSlug;
    next();
}
/** Same as requireBranchAuth but also enforces admin role */
async function requireBranchAdmin(req, res, next) {
    await requireBranchAuth(req, res, async () => {
        if ((req.userRole || '').toLowerCase() !== 'admin') {
            return res.status(403).json({ error: 'هذه الميزة متاحة للمدير فقط', code: 'FORBIDDEN' });
        }
        next();
    });
}
/** Optional branch auth — sets req.branchId if token present, does NOT block */
async function optionalBranchAuth(req, res, next) {
    const token = extractToken(req);
    if (token) {
        const decoded = decodeToken(token);
        if (decoded) {
            req.userId = decoded.id || decoded.userId;
            req.userRole = decoded.role;
            req.branchId = decoded.branchId;
            req.restaurantId = decoded.restaurantId;
        }
    }
    next();
}
exports.default = requireBranchAuth;
//# sourceMappingURL=branchAuth.js.map