"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.requireAuth = requireAuth;
exports.requireAdmin = requireAdmin;
exports.optionalAuth = optionalAuth;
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
const isProduction = process.env.NODE_ENV === 'production';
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
function setUserFromToken(req, token) {
    try {
        const decoded = jsonwebtoken_1.default.verify(token, JWT_SECRET);
        const userId = decoded.id || decoded.userId || '';
        const branchId = decoded.branchId || decoded.restaurantId || ''; // fallback for old tokens
        req.user = {
            id: userId,
            role: decoded.role,
            branchId,
            restaurantId: decoded.restaurantId || branchId,
            branchSlug: decoded.branchSlug || decoded.restaurantSlug,
            restaurantSlug: decoded.restaurantSlug,
            name: decoded.name,
        };
        req.userId = userId;
        req.userRole = decoded.role;
        req.branchId = branchId;
        req.restaurantId = decoded.restaurantId || branchId;
        req.branchSlug = decoded.branchSlug || decoded.restaurantSlug;
        req.restaurantSlug = decoded.restaurantSlug;
        return true;
    }
    catch {
        return false;
    }
}
async function checkBranchActive(branchId) {
    if (!branchId)
        return true;
    try {
        const branch = await index_1.prisma.branch.findUnique({
            where: { id: branchId },
            select: { isActive: true },
        });
        return branch?.isActive !== false;
    }
    catch {
        return true;
    }
}
async function requireAuth(req, res, next) {
    const token = extractToken(req);
    if (!token) {
        if (!isProduction)
            console.log('⚠️ No token provided — returning 401');
        return res.status(401).json({ error: 'غير مصرح - لا يوجد رمز دخول', code: 'NO_TOKEN' });
    }
    const decoded = setUserFromToken(req, token);
    if (!decoded) {
        if (!isProduction)
            console.log('⚠️ Invalid token');
        return res.status(401).json({ error: 'غير مصرح - رمز دخول غير صالح', code: 'INVALID_TOKEN' });
    }
    // Admin can switch branch via X-Branch-ID header
    if ((req.userRole || '').toLowerCase() === 'admin') {
        const overrideBranchId = req.headers['x-branch-id'];
        if (overrideBranchId && overrideBranchId !== req.branchId) {
            const targetBranch = await index_1.prisma.branch.findUnique({
                where: { id: overrideBranchId },
                select: { id: true, restaurantId: true, isActive: true },
            }).catch(() => null);
            if (targetBranch && targetBranch.restaurantId === req.restaurantId && targetBranch.isActive) {
                req.branchId = overrideBranchId;
                if (req.user)
                    req.user.branchId = overrideBranchId;
            }
        }
    }
    const isActive = await checkBranchActive(req.branchId);
    if (!isActive) {
        return res.status(403).json({ error: 'الفرع متوقف حالياً.', code: 'BRANCH_INACTIVE' });
    }
    if (!isProduction) {
        console.log(`✅ Auth OK — user:${req.userId} role:${req.userRole} branch:${req.branchId}`);
    }
    next();
}
async function requireAdmin(req, res, next) {
    const token = extractToken(req);
    if (!token) {
        return res.status(401).json({ error: 'غير مصرح - لا يوجد رمز دخول', code: 'NO_TOKEN' });
    }
    const decoded = setUserFromToken(req, token);
    if (!decoded) {
        return res.status(401).json({ error: 'غير مصرح - رمز دخول غير صالح', code: 'INVALID_TOKEN' });
    }
    const role = (req.userRole || '').toLowerCase();
    if (role !== 'admin') {
        return res.status(403).json({ error: 'هذه الميزة متاحة للمدير فقط' });
    }
    // Admin branch switching via X-Branch-ID header
    const overrideBranchId = req.headers['x-branch-id'];
    if (overrideBranchId && overrideBranchId !== req.branchId) {
        const targetBranch = await index_1.prisma.branch.findUnique({
            where: { id: overrideBranchId },
            select: { id: true, restaurantId: true, isActive: true },
        }).catch(() => null);
        if (targetBranch && targetBranch.restaurantId === req.restaurantId && targetBranch.isActive) {
            req.branchId = overrideBranchId;
            if (req.user)
                req.user.branchId = overrideBranchId;
        }
    }
    const isActive = await checkBranchActive(req.branchId);
    if (!isActive) {
        return res.status(403).json({ error: 'الفرع متوقف حالياً.', code: 'BRANCH_INACTIVE' });
    }
    if (!isProduction) {
        console.log(`✅ Admin OK — user:${req.userId} branch:${req.branchId}`);
    }
    next();
}
async function optionalAuth(req, res, next) {
    const token = extractToken(req);
    if (token)
        setUserFromToken(req, token);
    next();
}
exports.default = requireAuth;
//# sourceMappingURL=auth.js.map