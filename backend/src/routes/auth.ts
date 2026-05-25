import { Router } from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcryptjs';
import { prisma } from '../index';

const router = Router();
const JWT_SECRET = (() => {
  const s = process.env.JWT_SECRET;
  if (!s || s.length < 64) {
    throw new Error(
      'JWT_SECRET is missing or too short (minimum 64 chars). ' +
      'Generate one with: node -e "console.log(require(\'crypto\').randomBytes(64).toString(\'hex\'))"'
    );
  }
  return s;
})();
const BCRYPT_ROUNDS = 10;

/**
 * POST /api/auth/login
 * Body: { pin, appType, branchSlug }
 * Backward compat: also accepts restaurantSlug (treated as branchSlug)
 */
router.post('/login', async (req: any, res) => {
  try {
    let { pin, appType, branchSlug, restaurantSlug } = req.body;

    // Backward compat: restaurantSlug is treated as branchSlug
    const slug = branchSlug || restaurantSlug || (req.headers['x-restaurant-slug'] as string) || '';

    console.log(`Login attempt — appType: ${appType}, branch: ${slug}`);

    if (!pin) {
      return res.status(400).json({ success: false, code: 'PIN_REQUIRED', message: 'الرقم السري مطلوب' });
    }

    let branch: any = null;

    if (slug) {
      branch = await prisma.branch.findUnique({
        where: { slug },
        include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
      });
      if (!branch) {
        console.log(`❌ Branch not found for slug: "${slug}"`);
        // Fallback: first active main branch
        branch = await prisma.branch.findFirst({
          where: { isActive: true, isMain: true },
          include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
        });
        if (branch) console.log(`   Fallback to main branch: ${branch.name} (${branch.slug})`);
      }
    } else {
      branch = await prisma.branch.findFirst({
        where: { isActive: true, isMain: true },
        include: { restaurant: { select: { id: true, slug: true, name: true, nameAr: true, isActive: true } } },
      });
      if (branch) console.log(`   No slug provided, using first active main branch: ${branch.name}`);
    }

    if (!branch || !branch.isActive) {
      return res.status(404).json({ success: false, code: 'BRANCH_NOT_FOUND', message: 'الفرع غير موجود أو غير نشط' });
    }

    if (!branch.restaurant?.isActive) {
      return res.status(403).json({ success: false, code: 'RESTAURANT_INACTIVE', message: 'المطعم متوقف حالياً' });
    }

    console.log(`✅ Found branch: ${branch.name} (${branch.slug}) ID: ${branch.id}`);

    const candidates = await prisma.user.findMany({
      where: { branchId: branch.id, isActive: true },
    });

    let user: (typeof candidates)[number] | null = null;
    for (const candidate of candidates) {
      let isMatch = false;
      if (candidate.pin.startsWith('$2')) {
        isMatch = await bcrypt.compare(pin, candidate.pin);
      } else {
        // Plain-text PIN (legacy) — compare then migrate to bcrypt on the fly
        isMatch = candidate.pin === pin;
        if (isMatch) {
          const hashed = await bcrypt.hash(pin, BCRYPT_ROUNDS);
          await prisma.user.update({ where: { id: candidate.id }, data: { pin: hashed } });
          await prisma.offlineUserCache.updateMany({ where: { userId: candidate.id }, data: { pin: hashed } });
          console.log(`🔐 PIN auto-migrated to bcrypt for user: ${candidate.name}`);
        }
      }
      if (isMatch) { user = candidate; break; }
    }

    if (!user) {
      console.log(`❌ Invalid PIN attempt in branch: ${branch.id}`);
      return res.status(401).json({ success: false, code: 'INVALID_PIN', message: 'الرقم السري غير صحيح' });
    }
    console.log(`✅ Found user: ${user.name} (${user.role})`);

    const normalizedRole = user.role.toLowerCase();

    if (appType === 'pos' && normalizedRole !== 'cashier') {
      return res.status(403).json({
        success: false, code: 'WRONG_APP',
        message: normalizedRole === 'admin'
          ? 'هذا الحساب مخصص للأدمن. الرجاء استخدام لوحة التحكم'
          : 'هذا الحساب غير مصرح له باستخدام نظام الكاشير',
      });
    }

    if (appType === 'admin' && normalizedRole !== 'admin') {
      return res.status(403).json({
        success: false, code: 'WRONG_APP',
        message: normalizedRole === 'cashier'
          ? 'هذا الحساب مخصص للكاشير. الرجاء استخدام برنامج الكاشير'
          : 'هذا الحساب غير مصرح له باستخدام لوحة التحكم',
      });
    }

    console.log(`✅ Login successful for ${user.name} (${normalizedRole})`);

    const jwtPayload = {
      id: user.id,
      userId: user.id,
      role: normalizedRole,
      branchId: branch.id,
      restaurantId: branch.restaurantId,
      branchSlug: branch.slug,
      restaurantSlug: branch.restaurant.slug,
      name: user.name,
    };

    const token = jwt.sign(jwtPayload, JWT_SECRET, { expiresIn: '24h' });

    res.json({
      success: true,
      token,
      user: {
        id: user.id,
        name: user.name,
        username: user.username,
        role: user.role,
        phone: user.phone,
        isActive: user.isActive,
        createdAt: user.createdAt,
        restaurantId: branch.id, // backward compat: stores branchId here
        branchId: branch.id,     // explicit branchId for new clients
      },
      restaurant: {
        id: branch.id,
        name: branch.name,
        nameAr: branch.nameAr,
        slug: branch.slug,
        restaurantId: branch.restaurantId,
        restaurantSlug: branch.restaurant.slug,
      },
    });
  } catch (error) {
    console.error('Login error:', error);
    res.status(500).json({ success: false, code: 'SERVER_ERROR', message: 'خطأ في تسجيل الدخول' });
  }
});

router.get('/info', async (req: any, res) => {
  try {
    const slug = req.query.restaurantSlug as string || req.query.branchSlug as string || req.branchSlug;
    let branch: any = null;
    if (slug) {
      branch = await prisma.branch.findUnique({
        where: { slug },
        select: { id: true, name: true, nameAr: true, slug: true },
      });
    }
    if (!branch) {
      branch = await prisma.branch.findFirst({
        where: { isActive: true },
        select: { id: true, name: true, nameAr: true, slug: true },
      });
    }
    res.json({ restaurant: branch || null });
  } catch (error) {
    res.status(500).json({ error: 'خطأ في جلب معلومات الفرع' });
  }
});

router.post('/verify', async (req, res) => {
  try {
    const { token } = req.body;
    const decoded = jwt.verify(token, JWT_SECRET) as any;
    const user = await prisma.user.findUnique({
      where: { id: decoded.userId || decoded.id },
      select: { id: true, name: true, role: true, phone: true, branchId: true },
    });
    res.json({ valid: !!user, user });
  } catch (error) {
    res.json({ valid: false });
  }
});

router.post('/offline-login', async (req, res) => {
  try {
    res.json({ success: true, offlineMode: true, message: 'Offline login accepted' });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

export default router;
