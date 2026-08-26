import express from 'express';
import cors from 'cors';
import path from 'path';
import fs from 'fs';
import cookieParser from 'cookie-parser';
import bcrypt from 'bcryptjs';
import { hashSecret } from './password';

import { SERVER_START_TIME }    from './constants';
import { isPosSocketConnected } from './socket';
import { getSession, createSession, revokeSession, inspectSession } from './session';

import authRoutes        from './routes/auth';
import restaurantsRoutes from './routes/restaurants';
import branchesRoutes    from './routes/branches';
import categoriesRoutes  from './routes/categories';
import productsRoutes    from './routes/products';
import extrasRoutes      from './routes/extras';
import areasRoutes       from './routes/areas';
import driversRoutes     from './routes/drivers';
import webOrdersRoutes   from './routes/web-orders';
import customerCompat    from './routes/customer-compat';
import posCatalogRoutes  from './routes/pos/catalog';
import posStatusRoutes   from './routes/pos/status';
import posAreasRoutes    from './routes/pos/areas';
import posDriversRoutes  from './routes/pos/drivers';
import posWebOrdersRoutes from './routes/pos/web-orders';
import posPrintersRoutes  from './routes/pos/printers';
import posRestaurantsRoutes from './routes/pos/restaurants';
import posUsersRoutes       from './routes/pos/users';
import posBranchCustomersRoutes from './routes/pos/branch-customers';
import publicRoutes      from './routes/public';
import adminRoutes            from './routes/admin';
import adminUsersRoutes       from './routes/admin/users';
import adminCustomersRoutes   from './routes/admin/customers';
import adminOrdersRoutes      from './routes/admin/orders';
import adminShiftsRoutes      from './routes/admin/shifts';
import adminBranchesRoutes    from './routes/admin/branches';
import adminWebVisibilityRoutes from './routes/admin/web-visibility';
import setupRoutes         from './routes/setup';
import developerUsersRoutes from './routes/developer/users';
import developerAuthRoutes  from './routes/developer/auth';
import usersRoutes          from './routes/users';
import uploadsRoutes        from './routes/uploads';
import { uploadsRootDir }   from './config/uploadPaths';
import { posOrApiKey, requireRoles } from './middleware/auth';
import { createRateLimiter } from './middleware/rateLimit';
import { prisma } from './db';
import { fail } from './http-errors';

export function buildApp(): express.Express {
  const app = express();
  const authRateLimit = createRateLimiter({ windowMs: 60_000, maxRequests: 10 });
  const uploadRateLimit = createRateLimiter({ windowMs: 60_000, maxRequests: 20 });
  const webOrderRateLimit = createRateLimiter({ windowMs: 60_000, maxRequests: 30 });

  // Railway (and most PaaS) terminate TLS at their edge and forward plain
  // HTTP internally — without this, req.protocol always reports 'http' even
  // though the real request was HTTPS, which broke the SERVER_URL fallback
  // in routes/uploads.ts (image URLs came back as http://, tripping CSP's
  // connect-src and the browser's mixed-content check).
  app.set('trust proxy', 1);

  // ── CORS ────────────────────────────────────────────────────────────────
  // Same-origin (no Origin header) always allowed.  Any localhost / 127.0.0.1
  // port is allowed for Flutter Web's random dev port.  Other origins follow
  // CORS_ORIGIN.
  const rawCors = (process.env.CORS_ORIGIN ?? '').trim();
  // Wildcard origins are never safe with credentialed requests.
  const allowAll = false;
  const allowList = rawCors.split(',').map((o) => o.trim()).filter(Boolean);

  app.use(cors({
    origin: (origin, cb) => {
      if (!origin) return cb(null, true);
      if (allowAll) return cb(null, true);
      if (allowList.includes(origin)) return cb(null, true);
      if (/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) {
        return cb(null, true);
      }
      return cb(null, false);
    },
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'X-Api-Key', 'X-Branch-Id', 'Cache-Control', 'Pragma'],
  }));

  // ── Security headers ───────────────────────────────────────────────────
  // Deliberately permissive on script/style/img/connect so the Flutter Web
  // build (inline bootstrap script, Google Fonts, base64 data-URI slide
  // images, same-origin Socket.IO over wss) keeps working unmodified.
  app.use((req, res, next) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('X-Frame-Options', 'SAMEORIGIN');
    res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
    res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains; preload');
    // "same-origin-allow-popups" (not the stricter "same-origin") so any
    // future OAuth/share popups aren't silently severed from window.opener.
    res.setHeader('Cross-Origin-Opener-Policy', 'same-origin-allow-popups');
    res.setHeader(
      'Content-Security-Policy',
      "default-src 'self'; " +
      "script-src 'self' 'unsafe-inline' 'unsafe-eval'; " +
      "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; " +
      "font-src 'self' https://fonts.gstatic.com data:; " +
      "img-src 'self' data: blob: https:; " +
      "connect-src 'self' https: wss: ws:;",
    );
    next();
  });

  app.use(express.json({ limit: '20mb' }));
  app.use(express.urlencoded({ extended: true, limit: '20mb' }));
  app.use(cookieParser());

  // ── Image upload (no auth — accessible from POS and web admin) ──────────
  app.use('/api/uploads', uploadRateLimit, posOrApiKey, uploadsRoutes);

  // ── Public routes (web customer — no auth required to read) ─────────────
  app.use('/api/auth',        authRateLimit, authRoutes);
  app.use('/api/restaurants', restaurantsRoutes);
  app.use('/api/branches',    branchesRoutes);
  app.use('/api/categories',  categoriesRoutes);
  app.use('/api/products',    productsRoutes);
  app.use('/api/extras',      extrasRoutes);
  app.use('/api/areas',       areasRoutes);
  app.use('/api/drivers',     driversRoutes);
  app.use('/api/web-orders',  webOrderRateLimit, webOrdersRoutes);
  // Menu and restaurant data change whenever the operator edits them, so the
  // customer site must never be served a stale copy. Express already sets an
  // ETag, but with no Cache-Control at all an intermediary is free to hand out
  // its own cached body — which is how a switched-off announcement kept
  // appearing on the site long after the server had stopped sending it.
  // `no-cache` still allows storage; it just forces revalidation first.
  app.use('/api/customer', (_req, res, next) => {
    res.set('Cache-Control', 'no-cache');
    next();
  }, customerCompat);

  // ── POS routes (JWT required) ──────────────────────────────────────────
  app.use('/api/pos', posOrApiKey);
  app.use('/api/pos/catalog',  posCatalogRoutes);
  app.use('/api/pos/branches', posStatusRoutes);
  app.use('/api/pos/branches', posBranchCustomersRoutes);
  app.use('/api/pos/areas',    posAreasRoutes);
  app.use('/api/pos/drivers',  posDriversRoutes);
  app.use('/api/pos/web-orders', posWebOrdersRoutes);
  // Branch-scoped catalog visibility, reachable from the cashier screen.
  //
  // Deliberately NOT role-gated: this is the counter-staff workflow for marking
  // a dish as unavailable on the website the moment it runs out, and gating it
  // to ADMIN/MANAGER left the cashier screen showing a 403. The admin copy at
  // /api/admin/web-visibility keeps its role gate for the admin panel; anyone
  // reaching this route has already authenticated as the branch through
  // posOrApiKey, so it is branch-scoped either way.
  app.use('/api/pos/web-visibility', adminWebVisibilityRoutes);
  app.use('/api/pos/printers', posPrintersRoutes);
  app.use('/api/pos/restaurants', posRestaurantsRoutes);
  app.use('/api/pos/users',       posUsersRoutes);

  // ── Simplified public routes (no auth) ─────────────────────────────────
  app.use('/api/public', publicRoutes);

  // ── Simplified admin routes ───────────────────────────────────────────
  app.use('/api/admin', posOrApiKey, requireRoles('ADMIN', 'DEVELOPER', 'MANAGER'));
  app.use('/api/admin/customers', adminCustomersRoutes);
  app.use('/api/admin/orders', adminOrdersRoutes);
  app.use('/api/admin/web-visibility', adminWebVisibilityRoutes);
  app.use('/api/admin', adminRoutes);
  app.use('/api/admin/users', adminUsersRoutes);
  app.use('/api/admin/shifts', adminShiftsRoutes);
  app.use('/api/admin/branches', adminBranchesRoutes);

  // ── Setup routes (no auth — only works when User table is empty) ─────────
  app.use('/api/setup', setupRoutes);

  // ── Developer routes (requires DEVELOPER JWT) ───────────────────────────
  app.use('/api/developer/users', developerUsersRoutes);
  app.use('/api/developer',       developerAuthRoutes);

  // ── User self-status route (JWT required) ─────────────────────────────
  app.use('/api/users', usersRoutes);

  // ── Debug routes (no auth — TEMPORARY) ─────────────────────────────────
  // Debug routes intentionally remain unmounted in normal deployments.

  // ── Health check ───────────────────────────────────────────────────────
  app.get('/health', (_req, res) => res.json({ status: 'ok', time: new Date().toISOString() }));
  app.get('/api/health', (_req, res) => res.json({ status: 'ok' }));

  // ── Developer dashboard (password protected) ──────────────────────────
  const ADMIN_DEV_PASSWORD = process.env.ADMIN_DEV_PASSWORD ?? '';

  /**
   * Issue (or renew) the dashboard cookie.
   *
   * No `maxAge`, on purpose: this is a browser-session cookie, so closing the
   * browser discards it and the next visit asks for the password again. The
   * previous one-hour `maxAge` survived a restart of the browser, which is
   * exactly the "it lets me straight in" behaviour we are removing.
   */
  function issueDevCookie(res: express.Response, userId: string) {
    res.cookie('admin_session', createSession(userId), {
      httpOnly: true,
      sameSite: 'strict',
      secure: process.env.NODE_ENV === 'production',
    });
  }

  async function renderDashboard(req: express.Request, res: express.Response) {
    try {
      const [restaurant, branches, productCount, categoryCount, customerCount,
        orderCount, areaCount, driverCount, extraCount, offerCount,
        slideCount, printerCount, users, shiftCount, addressCount] = await Promise.all([
        prisma.restaurant.findFirst(),
        prisma.branch.findMany({ include: { status: true }, orderBy: { name: 'asc' } }),
        prisma.product.count(),
        prisma.category.count(),
        prisma.customer.count(),
        prisma.order.count(),
        prisma.area.count(),
        prisma.driver.count(),
        prisma.globalExtra.count(),
        prisma.offer.count(),
        prisma.slide.count(),
        prisma.printer.count(),
        prisma.user.findMany({ orderBy: [{ role: 'asc' }, { name: 'asc' }] }),
        prisma.shift.count(),
        prisma.customerAddress.count(),
      ]);

      const resetTotal = productCount + categoryCount + customerCount +
        orderCount + areaCount + driverCount + extraCount + offerCount +
        slideCount + shiftCount + addressCount;

      // Uptime using Date.now() - startup timestamp
      const uptimeMs = Date.now() - SERVER_START_TIME;
      const uDays = Math.floor(uptimeMs / 86400000);
      const uHours = Math.floor((uptimeMs % 86400000) / 3600000);
      const uMins = Math.floor((uptimeMs % 3600000) / 60000);
      const uptimeStr = `${uDays}يوم ${uHours}ساعة ${uMins}دقيقة`;

      // Real POS socket connection status
      const posLive = isPosSocketConnected();

      // Branch name lookup for user table
      const branchMap = new Map(branches.map((b: any) => [b.id, b.nameAr]));
      const currentUserId = getSession(req.cookies?.admin_session)?.userId || '';

      /**
       * A single-quoted JS string literal that is safe inside a double-quoted
       * HTML attribute.
       *
       * The delete buttons previously interpolated `JSON.stringify(name)`,
       * which emits double quotes — dropped into `onclick="…"` those closed the
       * attribute early, so the handler never parsed and clicking the button
       * did nothing at all, silently.
       */
      const jsArg = (value: unknown) =>
        "'" +
        String(value ?? '')
          .replace(/\\/g, '\\\\')
          .replace(/'/g, "\\'")
          .replace(/\r?\n/g, ' ')
          .replace(/&/g, '&amp;')
          .replace(/"/g, '&quot;')
          .replace(/</g, '&lt;') +
        "'";

      // Logo display
      const logoHtml = restaurant?.logoUrl
        ? `<img src="${restaurant.logoUrl}" alt="Logo" style="max-height:60px;max-width:200px;border-radius:6px;vertical-align:middle">`
        : '<span style="color:#999;">— بدون شعار —</span>';

      const html = `<!DOCTYPE html>
<html dir="rtl" lang="ar">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>لوحة تحكم المطور - RestoPOS</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body { font-family: system-ui, 'Segoe UI', sans-serif; margin: 0; padding: 20px; background: #e8ecf1; color: #333; }
    .container { max-width: 1200px; margin: auto; }
    h1 { color: #1a1a2e; border-bottom: 3px solid #4CAF50; padding-bottom: 10px; margin-bottom: 24px; font-size: 24px; display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
    h2 { color: #1a1a2e; margin: 0 0 16px 0; font-size: 18px; display: flex; align-items: center; gap: 8px; }
    .card { background: white; border-radius: 12px; padding: 20px; margin-bottom: 20px; box-shadow: 0 2px 8px rgba(0,0,0,0.08); }
    .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; }
    .stat { text-align: center; padding: 20px; background: #f8f9fa; border-radius: 10px; }
    .stat-value { font-size: 28px; font-weight: bold; color: #4CAF50; }
    .stat-label { font-size: 13px; color: #666; margin-top: 4px; }
    table { width: 100%; border-collapse: collapse; }
    th, td { padding: 10px 12px; text-align: right; border-bottom: 1px solid #e8e8e8; font-size: 14px; }
    th { background: #4CAF50; color: white; font-weight: 600; }
    th:first-child { border-radius: 0 8px 8px 0; }
    th:last-child { border-radius: 8px 0 0 8px; }
    tr:hover { background: #f5f5f5; }
    .status-online { color: #2e7d32; font-weight: bold; }
    .badge { display: inline-block; padding: 2px 10px; border-radius: 20px; font-size: 12px; font-weight: 600; }
    .badge-admin { background: #ff9800; color: white; }
    .badge-cashier { background: #2196F3; color: white; }
    .badge-active { background: #4CAF50; color: white; }
    .badge-inactive { background: #9e9e9e; color: white; }
    .mono { font-family: 'Courier New', monospace; background: #f5f5f5; padding: 2px 6px; border-radius: 4px; font-size: 13px; direction: ltr; display: inline-block; }
    .pin { font-family: monospace; background: #fff3e0; padding: 2px 8px; border-radius: 4px; font-weight: bold; font-size: 14px; letter-spacing: 2px; }
    .footer { text-align: center; color: #999; font-size: 12px; padding: 20px 0; }
    .logout { float: left; color: #c62828; text-decoration: none; font-size: 14px; }
    .btn { display:inline-block; padding:4px 12px; border:none; border-radius:6px; cursor:pointer; font-size:12px; font-weight:600; text-decoration:none; }
    .btn-sm { padding:3px 8px; font-size:11px; }
    .btn-add { background:#4CAF50; color:white; }
    .btn-add:hover { background:#388e3c; }
    .btn-edit { background:#ff9800; color:white; }
    .btn-edit:hover { background:#e68900; }
    .btn-danger { background:#c62828; color:white; }
    .btn-danger:hover { background:#b71c1c; }
    .btn-warning { background:#e65100; color:white; }
    .btn-warning:hover { background:#bf360c; }
    .btn-success { background:#2e7d32; color:white; }
    .btn-success:hover { background:#1b5e20; }
    .btn-cancel { background:#9e9e9e; color:white; }
    .btn-cancel:hover { background:#757575; }
    .toast { position:fixed; bottom:20px; left:50%; transform:translateX(-50%); background:#333; color:white; padding:12px 24px; border-radius:8px; font-size:14px; z-index:999; display:none; }
    .form-input { width:100%; padding:8px 10px; border:1px solid #ddd; border-radius:6px; font-size:13px; }
    .form-input:focus { border-color:#4CAF50; outline:none; box-shadow:0 0 0 2px rgba(76,175,80,0.2); }
    .form-error { background:#ffebee; color:#c62828; padding:8px 12px; border-radius:6px; font-size:13px; }
    .pin-mask { font-family:monospace; color:#999; letter-spacing:3px; }
    .modal-overlay { position:fixed; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.5); z-index:1000; display:flex; align-items:center; justify-content:center; }
    .modal-content { background:white; border-radius:12px; padding:24px; width:520px; max-width:95vw; max-height:90vh; overflow-y:auto; box-shadow:0 5px 30px rgba(0,0,0,0.2); }
    @media (max-width: 600px) {
      body { padding: 10px; }
      .card { padding: 14px; }
      th, td { padding: 6px 8px; font-size: 12px; }
    }
  </style>
</head>
<body>
  <div id="toast" class="toast"></div>
  <div class="container">
    <h1><span>&#x1f6e0;</span> لوحة تحكم المطور - RestoPOS <a href="/admindev/logout" class="logout">&#x1f6aa; خروج</a></h1>

    <div class="card">
      <h2><span>&#x1f3ea;</span> معلومات المطعم</h2>
      <table>
        <tr><td style="width:180px"><strong>الاسم (عربي)</strong></td><td>${restaurant?.nameAr || '—'}</td></tr>
        <tr><td><strong>الاسم (إنجليزي)</strong></td><td>${restaurant?.name || '—'}</td></tr>
        <tr><td><strong>الرابط المختصر</strong></td><td><span class="mono">${restaurant?.slug || '—'}</span></td></tr>
        <tr><td><strong>الشعار</strong></td><td>${logoHtml}</td></tr>
        <tr><td><strong>حالة السيرفر</strong></td><td><span class="status-online">&#x1f7e2; ONLINE</span></td></tr>
        <tr><td><strong>وقت التشغيل</strong></td><td>${uptimeStr}</td></tr>
        <tr><td><strong>المنفذ</strong></td><td><span class="mono">${process.env.PORT || '5000'}</span></td></tr>
      </table>
    </div>

    <div class="card">
      <h2><span>&#x2795;</span> إضافة مستخدم جديد</h2>
      <form id="addUserForm" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;align-items:end">
        <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الاسم</label><input type="text" name="name" class="form-input" required placeholder="الاسم"></div>
        <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الرقم السري (4-6 أرقام)</label><input type="password" name="pin" class="form-input" required placeholder="PIN" pattern="\\d{4,6}" inputmode="numeric"></div>
        <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الدور</label><select name="role" class="form-input"><option value="ADMIN">أدمن</option><option value="CASHIER" selected>كاشير</option></select></div>
        <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الفرع</label><select name="branchId" class="form-input"><option value="">— بدون —</option>${branches.map((b: any) => `<option value="${b.id}">${b.nameAr}</option>`).join('')}</select></div>
        <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الهاتف</label><input type="text" name="phone" class="form-input" placeholder="رقم الهاتف (اختياري)"></div>
        <div style="display:flex;align-items:center;gap:8px;padding:8px 0"><input type="checkbox" name="isActive" id="addIsActive" checked><label for="addIsActive" style="font-size:13px">نشط</label></div>
        <div><button type="submit" class="btn btn-add" style="padding:10px 20px;width:100%">&#x2795; إضافة</button></div>
      </form>
      <div id="addError" class="form-error" style="display:none;margin-top:10px"></div>
    </div>

    <div class="card" id="users-card">
      <h2><span>&#x1f465;</span> جميع المستخدمين <span style="font-size:13px;color:#999;font-weight:400">(${users.length})</span></h2>
      <table>
        <thead>
          <tr><th>#</th><th>الاسم</th><th>PIN</th><th>الدور</th><th>الفرع</th><th>الهاتف</th><th>الحالة</th><th>الإجراءات</th></tr>
        </thead>
        <tbody>
          ${users.map((u: any, i: number) => {
            const isSelf = u.id === currentUserId;
            return `<tr>
              <td>${i + 1}</td>
              <td><strong>${u.name}</strong>${isSelf ? ' <span style="font-size:11px;color:#999">(أنت)</span>' : ''}</td>
              <td><span class="pin-mask">••••••</span></td>
              <td><span class="badge ${u.role === 'ADMIN' ? 'badge-admin' : 'badge-cashier'}">${u.role === 'ADMIN' ? 'أدمن' : 'كاشير'}</span></td>
              <td>${u.branchId ? (branchMap.get(u.branchId) || u.branchId.substring(0, 8) + '…') : '<span style="color:#999;">—</span>'}</td>
              <td>${u.phone || '<span style="color:#999;">—</span>'}</td>
              <td><span class="badge ${u.isActive ? 'badge-active' : 'badge-inactive'}">${u.isActive ? 'نشط' : 'معطل'}</span></td>
              <td style="white-space:nowrap">
                <button class="btn btn-edit btn-sm" onclick="openEditModal('${u.id}')">&#x270F; تعديل</button>
                <button class="btn ${u.isActive ? 'btn-warning' : 'btn-success'} btn-sm" onclick="toggleActive('${u.id}', ${u.isActive})">${u.isActive ? '&#x1f4a4; تعطيل' : '&#x2705; تفعيل'}</button>
                <button class="btn btn-danger btn-sm" onclick="deleteUser(${jsArg(u.id)}, ${jsArg(u.name)})">&#x1f5d1; حذف</button>
              </td>
            </tr>`;
          }).join('')}
        </tbody>
      </table>
    </div>

    <div class="card">
      <h2><span>&#x1f3e2;</span> الفروع</h2>
      <table>
        <tr><th>#</th><th>الاسم (عربي)</th><th>الاسم (إنجليزي)</th><th>حالة الطلب</th><th>الاتصال (مباشر)</th><th>الكاشير</th><th>الشيفت</th><th>الإجراءات</th></tr>
        ${branches.map((b: any, i: number) => {
          const s = b.status;
          const connLive = posLive;
          return `<tr>
            <td>${i + 1}</td>
            <td>${b.nameAr}</td>
            <td>${b.name}</td>
            <td><span class="badge ${b.acceptingWebOrders ? 'badge-active' : 'badge-inactive'}">${b.acceptingWebOrders ? 'مفعل' : 'معطل'}</span></td>
            <td><span class="badge ${connLive ? 'badge-active' : 'badge-inactive'}">${connLive ? '&#x1f7e2; متصل' : '&#x1f534; منفصل'}</span></td>
            <td>${s ? `<span class="badge ${s.hasActiveCashier ? 'badge-active' : 'badge-inactive'}">${s.hasActiveCashier ? '&#x1f7e2; نشط' : '&#x1f534; غير نشط'}</span>` : '<span class="badge badge-inactive">—</span>'}</td>
            <td>${s ? `<span class="badge ${s.hasActiveShift ? 'badge-active' : 'badge-inactive'}">${s.hasActiveShift ? '&#x1f7e2; مفتوح' : '&#x1f534; مغلق'}</span>` : '<span class="badge badge-inactive">—</span>'}</td>
            <td style="white-space:nowrap"><button class="btn btn-danger btn-sm" onclick="deleteBranch(${jsArg(b.id)}, ${jsArg(b.nameAr || b.name)})">&#x1f5d1; حذف</button></td>
          </tr>`;
        }).join('')}
      </table>
    </div>

    <div class="card">
      <h2><span>&#x1f4ca;</span> إحصائيات النظام</h2>
      <div class="grid">
        <div class="stat"><div class="stat-value">${productCount}</div><div class="stat-label">&#x1f4e6; المنتجات</div></div>
        <div class="stat"><div class="stat-value">${categoryCount}</div><div class="stat-label">&#x1f4c2; الفئات</div></div>
        <div class="stat"><div class="stat-value">${customerCount}</div><div class="stat-label">&#x1f465; العملاء</div></div>
        <div class="stat"><div class="stat-value">${orderCount}</div><div class="stat-label">&#x1f4cb; الطلبات</div></div>
        <div class="stat"><div class="stat-value">${areaCount}</div><div class="stat-label">&#x1f4cd; المناطق</div></div>
        <div class="stat"><div class="stat-value">${driverCount}</div><div class="stat-label">&#x1f69a; السائقين</div></div>
        <div class="stat"><div class="stat-value">${extraCount}</div><div class="stat-label">&#x2795; الإضافات</div></div>
        <div class="stat"><div class="stat-value">${offerCount}</div><div class="stat-label">&#x1f3f7; العروض</div></div>
        <div class="stat"><div class="stat-value">${slideCount}</div><div class="stat-label">&#x1f5bc; الشرائح</div></div>
        <div class="stat"><div class="stat-value">${printerCount}</div><div class="stat-label">&#x1f5a8; الطابعات</div></div>
      </div>
    </div>

    <div class="card" style="border:2px solid #c62828;background:#fff5f5">
      <h2 style="color:#c62828"><span>&#x26a0;&#xfe0f;</span> منطقة الخطر — إعادة ضبط البيانات</h2>
      <p style="font-size:13px;color:#b71c1c;margin-bottom:16px">
        هذا الإجراء سيقوم بحذف <strong>جميع</strong> البيانات التشغيلية (الطلبات، العملاء، المنتجات، الفئات، المناطق، السائقين، الإضافات، العروض، الشرائح، الشيفتات).
        <br>البيانات التالية <strong>لن</strong> تتأثر: المطعم، الفروع، المستخدمون، الطابعات.
      </p>
      <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr));gap:10px;margin-bottom:16px">
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${productCount}</div><div class="stat-label">&#x1f4e6; المنتجات</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${categoryCount}</div><div class="stat-label">&#x1f4c2; الفئات</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${customerCount}</div><div class="stat-label">&#x1f465; العملاء</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${orderCount}</div><div class="stat-label">&#x1f4cb; الطلبات</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${areaCount}</div><div class="stat-label">&#x1f4cd; المناطق</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${driverCount}</div><div class="stat-label">&#x1f69a; السائقين</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${extraCount}</div><div class="stat-label">&#x2795; الإضافات</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${offerCount}</div><div class="stat-label">&#x1f3f7; العروض</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${slideCount}</div><div class="stat-label">&#x1f5bc; الشرائح</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${shiftCount}</div><div class="stat-label">&#x1f4c5; الشيفتات</div></div>
        <div class="stat" style="background:#ffebee"><div class="stat-value" style="color:#c62828">${addressCount}</div><div class="stat-label">&#x1f4cd; العناوين</div></div>
      </div>
      <div style="text-align:center;padding:12px;background:#ffebee;border-radius:8px;margin-bottom:16px">
        <span style="font-size:18px;font-weight:bold;color:#c62828">المجموع: ${resetTotal} سجل</span>
      </div>
      <div style="text-align:center">
        <button class="btn btn-danger" style="padding:14px 32px;font-size:16px" onclick="openResetModal()">
          &#x1f5d1; إعادة ضبط النظام بالكامل
        </button>
      </div>
    </div>

    <div class="footer">RestoPOS v2.0 — لوحة تحكم المطور &copy; ${new Date().getFullYear()}</div>
  </div>

  <div id="resetModal" class="modal-overlay" style="display:none" onclick="if(event.target===this)closeResetModal()">
    <div class="modal-content" onclick="event.stopPropagation()">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:16px">
        <h3 style="margin:0;color:#c62828">&#x26a0;&#xfe0f; تأكيد إعادة ضبط النظام</h3>
        <button onclick="closeResetModal()" style="background:none;border:none;font-size:22px;cursor:pointer;color:#999">&times;</button>
      </div>
      <div style="background:#ffebee;border-radius:8px;padding:16px;margin-bottom:16px;font-size:14px">
        <p style="margin-bottom:8px"><strong>&#x1f6a8; تحذير:</strong> هذا الإجراء <u>لا يمكن التراجع عنه</u>.</p>
        <p style="margin-bottom:4px">سيتم حذف ما يلي نهائياً:</p>
        <ul style="margin:8px 0;padding-right:20px">
          <li>جميع الطلبات وعناصرها (${orderCount})</li>
          <li>جميع الشيفتات (${shiftCount})</li>
          <li>جميع العملاء والعناوين (${customerCount + addressCount})</li>
          <li>جميع المنتجات والفئات (${productCount + categoryCount})</li>
          <li>جميع المناطق (${areaCount})</li>
          <li>جميع السائقين (${driverCount})</li>
          <li>جميع الإضافات والعروض (${extraCount + offerCount})</li>
          <li>جميع الشرائح (${slideCount})</li>
        </ul>
        <p style="color:#b71c1c;font-weight:bold">البيانات المحفوظة: المطعم، الفروع، المستخدمون، الطابعات.</p>
      </div>
      <div style="margin-bottom:12px">
        <label style="display:block;font-size:13px;color:#666;margin-bottom:6px">
          اكتب "<strong style="color:#c62828">تأكيد</strong>" للموافقة:
        </label>
        <input type="text" id="resetConfirmInput" class="form-input" placeholder="اكتب كلمة تأكيد هنا" style="text-align:center;font-size:18px;font-weight:bold;letter-spacing:4px" autocomplete="off">
      </div>
      <div style="display:flex;gap:10px;justify-content:flex-start">
        <button id="resetExecBtn" class="btn btn-danger" style="padding:12px 24px;font-size:15px;opacity:0.5" disabled onclick="executeReset()">
          &#x1f5d1; نعم، إعادة الضبط
        </button>
        <button class="btn btn-cancel" style="padding:12px 24px;font-size:15px" onclick="closeResetModal()">إلغاء</button>
      </div>
      <div id="resetError" class="form-error" style="display:none;margin-top:10px"></div>
    </div>
  </div>

  <div id="editModal" class="modal-overlay" style="display:none" onclick="if(event.target===this)closeEditModal()">
    <div class="modal-content" onclick="event.stopPropagation()">
      <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:16px">
        <h3 style="margin:0">&#x270F; تعديل المستخدم</h3>
        <button onclick="closeEditModal()" style="background:none;border:none;font-size:22px;cursor:pointer;color:#999">&times;</button>
      </div>
      <form id="editUserForm" onsubmit="event.preventDefault();saveEdit()">
        <input type="hidden" name="id" id="editId">
        <div style="display:grid;grid-template-columns:1fr 1fr;gap:12px">
          <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الاسم</label><input type="text" name="name" id="editName" class="form-input" required></div>
          <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">PIN جديد (اتركه فارغاً إذا لا تريد التغيير)</label><input type="password" name="pin" id="editPin" class="form-input" placeholder="4-6 أرقام" pattern="\\d{4,6}" inputmode="numeric"></div>
          <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الدور</label><select name="role" id="editRole" class="form-input"><option value="ADMIN">أدمن</option><option value="CASHIER">كاشير</option></select></div>
          <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الفرع</label><select name="branchId" id="editBranchId" class="form-input"><option value="">— بدون —</option>${branches.map((b: any) => `<option value="${b.id}">${b.nameAr}</option>`).join('')}</select></div>
          <div><label style="display:block;font-size:12px;color:#666;margin-bottom:4px">الهاتف</label><input type="text" name="phone" id="editPhone" class="form-input" placeholder="رقم الهاتف"></div>
          <div style="display:flex;align-items:center;gap:8px;padding-top:18px"><input type="checkbox" name="isActive" id="editIsActive"><label for="editIsActive" style="font-size:13px">نشط</label></div>
        </div>
        <div style="margin-top:16px;display:flex;gap:10px;justify-content:flex-start">
          <button type="submit" class="btn btn-add" style="padding:10px 24px">&#x1f4be; حفظ التغييرات</button>
          <button type="button" class="btn btn-cancel" style="padding:10px 24px" onclick="closeEditModal()">إلغاء</button>
        </div>
      </form>
      <div id="editError" class="form-error" style="display:none;margin-top:10px"></div>
    </div>
  </div>

  <script>
    var USERS = ${JSON.stringify(users.map((u: any) => ({ id: u.id, name: u.name, role: u.role, branchId: u.branchId, phone: u.phone, isActive: u.isActive })))};

    // A dead session used to surface as a bare "غير مصرح" toast on a page that
    // still looked signed in. Send the operator back to the login form instead.
    function handleUnauthorized(status) {
      if (status !== 401) return false;
      showToast('انتهت الجلسة — جارٍ إعادة تسجيل الدخول', true);
      setTimeout(function(){ location.href = '/admindev'; }, 1200);
      return true;
    }

    function showToast(msg, isError) {
      var t = document.getElementById('toast');
      t.textContent = msg;
      t.style.background = isError ? '#c62828' : '#333';
      t.style.display = 'block';
      setTimeout(function(){ t.style.display = 'none'; }, 3000);
    }

    // Add User
    document.getElementById('addUserForm').addEventListener('submit', function(e) {
      e.preventDefault();
      var fd = new FormData(this);
      var data = { name: fd.get('name'), pin: fd.get('pin'), role: fd.get('role'), branchId: fd.get('branchId') || null, phone: fd.get('phone') || null, isActive: fd.get('isActive') === 'on' };
      if (!/^\\d{4,6}$/.test(data.pin)) { showToast('PIN يجب أن يكون 4-6 أرقام', true); return; }
      fetch('/admindev/users', { method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data) })
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'خطأ في الإضافة', true); return; }
          showToast('\\u2705 تم إضافة المستخدم بنجاح');
          setTimeout(function(){ location.reload(); }, 800);
        })
        .catch(function(err){ showToast('خطأ: ' + err.message, true); });
    });

    // Edit User
    function openEditModal(id) {
      var u = USERS.find(function(x){ return x.id === id; });
      if (!u) return;
      document.getElementById('editId').value = u.id;
      document.getElementById('editName').value = u.name;
      document.getElementById('editPin').value = '';
      document.getElementById('editRole').value = u.role;
      document.getElementById('editBranchId').value = u.branchId || '';
      document.getElementById('editPhone').value = u.phone || '';
      document.getElementById('editIsActive').checked = u.isActive;
      document.getElementById('editError').style.display = 'none';
      document.getElementById('editModal').style.display = 'flex';
    }

    function closeEditModal() {
      document.getElementById('editModal').style.display = 'none';
    }

    function saveEdit() {
      var id = document.getElementById('editId').value;
      var data = {
        name: document.getElementById('editName').value,
        role: document.getElementById('editRole').value,
        branchId: document.getElementById('editBranchId').value || null,
        phone: document.getElementById('editPhone').value || null,
        isActive: document.getElementById('editIsActive').checked,
      };
      var newPin = document.getElementById('editPin').value;
      if (newPin) {
        if (!/^\\d{4,6}$/.test(newPin)) { showToast('PIN يجب أن يكون 4-6 أرقام', true); return; }
        data.pin = newPin;
      }
      fetch('/admindev/users/' + id, { method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data) })
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'خطأ في التحديث', true); return; }
          showToast('\\u2705 تم تحديث المستخدم');
          closeEditModal();
          setTimeout(function(){ location.reload(); }, 800);
        })
        .catch(function(err){ showToast('خطأ: ' + err.message, true); });
    }

    // Toggle Active
    function toggleActive(id, current) {
      fetch('/admindev/users/' + id, { method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ isActive: !current }) })
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'خطأ في التحديث', true); return; }
          location.reload();
        })
        .catch(function(err){ showToast('خطأ: ' + err.message, true); });
    }

    // ── Delete user ───────────────────────────────────────────────────────
    function deleteUser(id, name) {
      if (!confirm('حذف المستخدم "' + name + '" نهائياً؟\\n\\nلا يمكن التراجع عن هذا الإجراء.')) return;
      fetch('/admindev/users/' + id, { method:'DELETE' })
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'تعذر الحذف', true); return; }
          location.reload();
        })
        .catch(function(err){ showToast('خطأ: ' + err.message, true); });
    }

    // ── Delete branch ─────────────────────────────────────────────────────
    // A branch delete cascades across ten tables, so the confirmation lists
    // exactly what goes with it and asks the operator to type the branch name.
    function deleteBranch(id, name) {
      fetch('/admindev/branches/' + id + '/impact')
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'تعذر قراءة بيانات الفرع', true); return; }
          var d = res.json;
          var lines = [
            'حذف الفرع "' + name + '" سيحذف نهائياً:',
            '',
            '• ' + d.categories + ' صنف',
            '• ' + d.products + ' منتج',
            '• ' + d.areas + ' منطقة توصيل',
            '• ' + d.drivers + ' سائق',
            '• ' + d.extras + ' إضافة',
            '• ' + d.customers + ' عميل',
            '• ' + d.orders + ' طلب',
            '• ' + d.users + ' مستخدم مرتبط بالفرع',
            '',
            'لا يمكن التراجع. اكتب اسم الفرع للتأكيد:'
          ].join('\\n');
          var typed = prompt(lines, '');
          if (typed === null) return;
          if (typed.trim() !== String(name).trim()) {
            showToast('الاسم غير مطابق — تم إلغاء الحذف', true);
            return;
          }
          return fetch('/admindev/branches/' + id, { method:'DELETE' })
            .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
            .then(function(out){
              if (!out.ok) { if (handleUnauthorized(out.status)) return; showToast(out.json.error || 'تعذر الحذف', true); return; }
              location.reload();
            });
        })
        .catch(function(err){ showToast('خطأ: ' + err.message, true); });
    }

    // ── Reset Data ────────────────────────────────────────────────────────
    var resetInProgress = false;

    function openResetModal() {
      document.getElementById('resetConfirmInput').value = '';
      document.getElementById('resetError').style.display = 'none';
      document.getElementById('resetExecBtn').disabled = true;
      document.getElementById('resetExecBtn').style.opacity = '0.5';
      document.getElementById('resetModal').style.display = 'flex';
      document.getElementById('resetConfirmInput').focus();
    }

    function closeResetModal() {
      document.getElementById('resetModal').style.display = 'none';
      resetInProgress = false;
    }

    document.getElementById('resetConfirmInput').addEventListener('input', function() {
      var val = this.value.trim();
      var btn = document.getElementById('resetExecBtn');
      if (val === 'تأكيد') {
        btn.disabled = false;
        btn.style.opacity = '1';
      } else {
        btn.disabled = true;
        btn.style.opacity = '0.5';
      }
    });

    document.getElementById('resetConfirmInput').addEventListener('keydown', function(e) {
      if (e.key === 'Enter' && this.value.trim() === 'تأكيد') {
        executeReset();
      }
    });

    function clearBrowserStorage() {
      // 1. Clear localStorage
      try { localStorage.clear(); } catch(e) {}
      // 2. Clear sessionStorage
      try { sessionStorage.clear(); } catch(e) {}
      // 3. Clear IndexedDB databases
      if (window.indexedDB && window.indexedDB.databases) {
        window.indexedDB.databases().then(function(dbs) {
          dbs.forEach(function(db) {
            if (db.name) window.indexedDB.deleteDatabase(db.name);
          });
        }).catch(function(){});
      }
      // 4. Clear all cookies (optional — kept minimal to keep session intact)
      //    Only clear non-session cookies that are app-specific
      var cookies = document.cookie.split(';');
      for (var i = 0; i < cookies.length; i++) {
        var c = cookies[i].trim().split('=')[0];
        if (c !== 'admin_session') {
          document.cookie = c + '=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/;';
        }
      }
    }

    function executeReset() {
      if (resetInProgress) return;
      resetInProgress = true;
      var btn = document.getElementById('resetExecBtn');
      btn.textContent = '&#x23f3; جاري الحذف...';
      btn.disabled = true;
      document.getElementById('resetError').style.display = 'none';
      showToast('&#x23f3; جاري حذف البيانات...');

      fetch('/admindev/reset-data', { method:'POST' })
        .then(function(r){ return r.json().then(function(j){ return {ok:r.ok, status:r.status, json:j}; }); })
        .then(function(res){
          if (!res.ok) { if (handleUnauthorized(res.status)) return; showToast(res.json.error || 'خطأ في إعادة الضبط', true); return; }
          var d = res.json.deleted;
          var msg = '\\u2705 تم إعادة ضبط النظام بنجاح! \\n' +
            'تم حذف: ' + d.orders + ' طلب، ' + d.customers + ' عميل، ' + d.products + ' منتج، ' +
            d.categories + ' فئة، ' + d.areas + ' منطقة، ' + d.drivers + ' سائق، ' +
            d.extras + ' إضافة، ' + d.offers + ' عرض، ' + d.slides + ' شريحة، ' +
            d.shifts + ' شيفت — المجموع ' + d.total + ' سجل';
          showToast(msg);
          // Clear browser-side storage
          clearBrowserStorage();
          closeResetModal();
          setTimeout(function(){ location.reload(); }, 2000);
        })
        .catch(function(err){
          showToast('خطأ: ' + err.message, true);
          resetInProgress = false;
          btn.textContent = '&#x1f5d1; نعم، إعادة الضبط';
          btn.disabled = false;
          btn.style.opacity = '1';
        });
    }
  </script>
</body>
</html>`;

      await prisma.$disconnect();
      res.send(html);
    } catch (err: any) {
      res.status(500).send(`<h1>500 Error</h1><pre>${err.message}</pre>`);
    }
  }

  // GET /admindev — show login or dashboard
  app.get('/admindev', (req, res) => {
    const probe = inspectSession(req.cookies?.admin_session);
    if (!probe.data) {
      // A cookie that was presented but no longer verifies means the visit was
      // interrupted — the idle window ran out, the operator signed out, or the
      // dashboard password was rotated out from under it. Say so, instead of
      // showing a bare form that reads as "your password was wrong".
      const reason = probe.reason;
      const endedNotice = reason === 'missing'
        ? ''
        : '<div class="notice">انتهت الجلسة. أدخل كلمة المرور للمتابعة.</div>';
      if (reason !== 'missing') res.clearCookie('admin_session');
      // Surface the misconfiguration up-front instead of letting the operator
      // type a password and hit an opaque 503 from the POST handler. This is
      // a deployment setting (an env var), not something the app can fix
      // itself — deliberately no default password, since this dashboard is
      // publicly reachable.
      if (!ADMIN_DEV_PASSWORD) {
        return res.status(503).send(`<!DOCTYPE html>
<html dir="rtl" lang="ar">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>لوحة المطور غير مفعّلة</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body { font-family: system-ui, 'Segoe UI', sans-serif; background: #e8ecf1; display: flex; justify-content: center; align-items: center; min-height: 100vh; padding: 20px; }
    .box { background: white; padding: 40px; border-radius: 15px; box-shadow: 0 5px 20px rgba(0,0,0,0.1); max-width: 560px; line-height: 1.9; }
    h2 { color: #c62828; margin-bottom: 16px; }
    p { color: #444; margin-bottom: 12px; }
    code { background: #f1f3f5; padding: 3px 8px; border-radius: 5px; font-family: Consolas, monospace; direction: ltr; display: inline-block; }
    ol { margin: 12px 24px 0; color: #444; }
    li { margin-bottom: 8px; }
  </style>
</head>
<body>
  <div class="box">
    <h2>&#x26a0;&#xfe0f; لوحة المطور غير مفعّلة</h2>
    <p>لم يتم ضبط كلمة مرور لوحة المطور على هذا السيرفر، لذلك لا يمكن تسجيل الدخول.</p>
    <p><strong>لتفعيلها:</strong></p>
    <ol>
      <li>افتح لوحة تحكم Railway واختر مشروع السيرفر.</li>
      <li>ادخل على تبويب <code>Variables</code>.</li>
      <li>أضف متغيراً جديداً باسم <code>ADMIN_DEV_PASSWORD</code> وضع فيه كلمة المرور التي تريدها.</li>
      <li>احفظ — سيعيد Railway تشغيل السيرفر تلقائياً، ثم حدّث هذه الصفحة.</li>
    </ol>
  </div>
</body>
</html>`);
      }
      return res.send(`<!DOCTYPE html>
<html dir="rtl" lang="ar">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>تسجيل الدخول - لوحة المطور</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body { font-family: system-ui, 'Segoe UI', sans-serif; background: #e8ecf1; display: flex; justify-content: center; align-items: center; height: 100vh; margin: 0; }
    .login-box { background: white; padding: 40px; border-radius: 15px; box-shadow: 0 5px 20px rgba(0,0,0,0.1); text-align: center; width: 320px; }
    h2 { color: #1a1a2e; margin-bottom: 24px; }
    input { width: 100%; padding: 12px; margin: 10px 0; border: 1px solid #ddd; border-radius: 8px; font-size: 16px; text-align: center; direction: ltr; }
    button { background: #4CAF50; color: white; border: none; padding: 12px 20px; border-radius: 8px; cursor: pointer; font-size: 16px; width: 100%; font-weight: 600; }
    button:hover { background: #45a049; }
    .hint { color: #999; font-size: 12px; margin-top: 16px; direction: ltr; }
    .notice { background: #fff4e5; color: #8a5300; border: 1px solid #ffd8a8; border-radius: 8px; padding: 10px 12px; margin-bottom: 18px; font-size: 14px; line-height: 1.7; }
  </style>
</head>
<body>
  <div class="login-box">
    <h2>&#x1f512; لوحة تحكم المطور</h2>
    ${endedNotice}
    <form method="POST" action="/admindev/login">
      <input type="password" name="password" placeholder="كلمة المرور" autocomplete="off" required>
      <button type="submit">دخول</button>
    </form>
    <div class="hint">RestoPOS v2.0</div>
  </div>
</body>
</html>`);
    }
    renderDashboard(req, res);
  });

  // POST /admindev/login — authenticate
  app.post('/admindev/login', async (req, res) => {
    const { password } = req.body || {};
    if (!ADMIN_DEV_PASSWORD) {
      return res.status(503).send('Developer dashboard is not configured.');
    }
    if (password === ADMIN_DEV_PASSWORD) {
      let userId = '';
      try {
        const adminUser = await prisma.user.findFirst({ where: { role: 'ADMIN', isActive: true }, orderBy: { createdAt: 'asc' } });
        if (adminUser) userId = adminUser.id;
      } catch {}
      // Signed token rather than a server-side Map entry, so the session
      // outlives a restart or redeploy.
      issueDevCookie(res, userId);
      return res.redirect('/admindev');
    }
    res.send(`<!DOCTYPE html>
<html dir="rtl" lang="ar">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>خطأ في الدخول</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body { font-family: system-ui, 'Segoe UI', sans-serif; background: #e8ecf1; display: flex; justify-content: center; align-items: center; height: 100vh; }
    .box { background: white; padding: 40px; border-radius: 15px; box-shadow: 0 5px 20px rgba(0,0,0,0.1); text-align: center; max-width: 400px; }
    h2 { color: #c62828; margin-bottom: 16px; }
    p { color: #666; margin-bottom: 20px; }
    a { color: #4CAF50; text-decoration: none; font-weight: 600; }
    a:hover { text-decoration: underline; }
  </style>
</head>
<body>
  <div class="box">
    <h2>&#x274c; كلمة المرور غير صحيحة</h2>
    <p>يرجى المحاولة مرة أخرى</p>
    <a href="/admindev">&#x2194; العودة إلى صفحة تسجيل الدخول</a>
  </div>
</body>
</html>`);
  });

  // GET /admindev/logout — clear session
  app.get('/admindev/logout', (req, res) => {
    revokeSession(req.cookies?.admin_session);
    res.clearCookie('admin_session');
    res.redirect('/admindev');
  });

  // ── Developer panel: destructive actions ───────────────────────────────
  // These live under /admindev rather than /api/admin on purpose. The panel is
  // a plain browser page authenticated by the admin_session cookie, while
  // /api/admin is gated by posOrApiKey + requireRoles — so a cookie-only fetch
  // from this page is rejected before it ever reaches the route. Hanging the
  // actions off /admindev keeps one consistent auth story for the panel.

  /**
   * Shared guard: only a logged-in developer session may call these.
   *
   * Pass `res` to slide the idle window forward. Every authenticated action
   * re-issues the cookie, so someone working continuously is never logged out
   * mid-task while an abandoned tab still expires five minutes after its last
   * action.
   */
  function devSession(req: express.Request, res?: express.Response) {
    const session = getSession(req.cookies?.admin_session);
    if (session && res) issueDevCookie(res, session.userId);
    return session;
  }

  // POST /admindev/users — create
  app.post('/admindev/users', async (req, res) => {
    if (!devSession(req, res)) return res.status(401).json({ error: 'غير مصرح' });
    try {
      const { name, pin, role, branchId, phone } = req.body ?? {};
      if (!name || !String(name).trim()) {
        return res.status(400).json({ error: 'الاسم مطلوب' });
      }
      if (!pin || !/^\d{4,6}$/.test(String(pin))) {
        return res.status(400).json({ error: 'PIN يجب أن يكون 4-6 أرقام' });
      }
      const role_ = String(role ?? 'CASHIER').toUpperCase();
      if (role_ === 'DEVELOPER') {
        return res.status(403).json({ error: 'لا يمكن إنشاء حساب مطور من هنا' });
      }
      // PINs are how users sign in, so a duplicate would make logins ambiguous.
      const all = await prisma.user.findMany({ select: { pin: true } });
      for (const u of all) {
        if (await bcrypt.compare(String(pin), u.pin)) {
          return res.status(400).json({ error: 'هذا الـPIN مستخدم بالفعل' });
        }
      }
      const created = await prisma.user.create({
        data: {
          name: String(name).trim(),
          pin: await hashSecret(String(pin)),
          role: role_,
          branchId: branchId || null,
          phone: phone || null,
          isActive: true,
        },
      });
      return res.json({ success: true, id: created.id });
    } catch (err: any) {
      return fail(res, err, 'admindev POST /users');
    }
  });

  // PUT /admindev/users/:id — edit and enable/disable
  app.put('/admindev/users/:id', async (req, res) => {
    const session = devSession(req, res);
    if (!session) return res.status(401).json({ error: 'غير مصرح' });
    try {
      const { name, pin, role, branchId, phone, isActive } = req.body ?? {};
      const user = await prisma.user.findUnique({ where: { id: req.params.id } });
      if (!user) return res.status(404).json({ error: 'المستخدم غير موجود' });
      if (user.role === 'DEVELOPER') {
        return res.status(403).json({ error: 'لا يمكن تعديل حساب المطور من هنا' });
      }

      // Don't let the panel disable or demote the last remaining admin, and
      // don't let the signed-in developer lock themselves out.
      const losingAdmin =
        String(user.role).toUpperCase() === 'ADMIN' &&
        ((typeof role === 'string' && role.toUpperCase() !== 'ADMIN') ||
          isActive === false);
      if (losingAdmin) {
        const activeAdmins = await prisma.user.count({
          where: { role: 'ADMIN', isActive: true },
        });
        if (activeAdmins <= 1) {
          return res
            .status(400)
            .json({ error: 'لا يمكن تعطيل أو تغيير دور آخر أدمن نشط' });
        }
      }
      if (isActive === false && req.params.id === session.userId) {
        return res.status(400).json({ error: 'لا يمكن تعطيل حسابك الخاص' });
      }

      const data: Record<string, unknown> = {};
      if (typeof name === 'string' && name.trim()) data.name = name.trim();
      if (typeof role === 'string' && role.trim()) {
        const r = role.toUpperCase();
        if (r === 'DEVELOPER') {
          return res.status(403).json({ error: 'لا يمكن الترقية إلى مطور من هنا' });
        }
        data.role = r;
      }
      if (branchId !== undefined) data.branchId = branchId || null;
      if (phone !== undefined) data.phone = phone || null;
      if (typeof isActive === 'boolean') data.isActive = isActive;
      if (pin !== undefined && String(pin).trim() !== '') {
        if (!/^\d{4,6}$/.test(String(pin))) {
          return res.status(400).json({ error: 'PIN يجب أن يكون 4-6 أرقام' });
        }
        const others = await prisma.user.findMany({
          where: { id: { not: req.params.id } },
          select: { pin: true },
        });
        for (const u of others) {
          if (await bcrypt.compare(String(pin), u.pin)) {
            return res.status(400).json({ error: 'هذا الـPIN مستخدم بالفعل' });
          }
        }
        data.pin = await hashSecret(String(pin));
      }

      await prisma.user.update({ where: { id: req.params.id }, data });
      return res.json({ success: true });
    } catch (err: any) {
      return fail(res, err, 'admindev PUT /users/:id');
    }
  });

  // DELETE /admindev/users/:id
  app.delete('/admindev/users/:id', async (req, res) => {
    const session = devSession(req, res);
    if (!session) return res.status(401).json({ error: 'غير مصرح' });
    try {
      const user = await prisma.user.findUnique({ where: { id: req.params.id } });
      if (!user) return res.status(404).json({ error: 'المستخدم غير موجود' });

      // The developer panel is the highest authority in the system, so it may
      // delete any account — including the last admin or a developer. The
      // browser asks for confirmation first; the server does not second-guess
      // it. (Deleting every admin does leave the POS with no one to sign in
      // as, which is why the confirmation spells that out.)
      void session;
      await prisma.user.delete({ where: { id: req.params.id } });
      return res.json({ success: true });
    } catch (err: any) {
      return fail(res, err, 'admindev DELETE /users/:id');
    }
  });

  // POST /admindev/reset-data — proxies the developer-only reset.
  // The panel used to call /api/admin/reset-data directly and got
  // "Missing Authorization header" for the same cookie-vs-token reason.
  app.post('/admindev/reset-data', async (req, res, next) => {
    if (!devSession(req, res)) return res.status(401).json({ error: 'غير مصرح' });
    // Re-enter the API router with a developer identity attached, so the
    // reset logic itself stays in one place rather than being duplicated.
    (req as any).user = { name: 'admindev', role: 'DEVELOPER' };
    req.url = '/reset-data';
    return adminRoutes(req, res, next);
  });

  // GET /admindev/branches/:id/impact — what a delete would destroy.
  // Deleting a branch cascades across ten tables, so the panel shows these
  // numbers before asking for confirmation rather than after.
  app.get('/admindev/branches/:id/impact', async (req, res) => {
    if (!devSession(req, res)) return res.status(401).json({ error: 'غير مصرح' });
    try {
      const branchId = req.params.id;
      const branch = await prisma.branch.findUnique({ where: { id: branchId } });
      if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });
      const [categories, products, areas, drivers, extras, customers, orders, users] =
        await Promise.all([
          prisma.category.count({ where: { branchId } }),
          prisma.product.count({ where: { branchId } }),
          prisma.area.count({ where: { branchId } }),
          prisma.driver.count({ where: { branchId } }),
          prisma.globalExtra.count({ where: { branchId } }),
          prisma.customer.count({ where: { branchId } }),
          prisma.order.count({ where: { branchId } }),
          prisma.user.count({ where: { branchId } }),
        ]);
      return res.json({
        branchName: branch.nameAr || branch.name,
        categories, products, areas, drivers, extras, customers, orders, users,
      });
    } catch (err: any) {
      return fail(res, err, 'admindev GET /branches/:id/impact');
    }
  });

  // DELETE /admindev/branches/:id
  app.delete('/admindev/branches/:id', async (req, res) => {
    if (!devSession(req, res)) return res.status(401).json({ error: 'غير مصرح' });
    try {
      const branch = await prisma.branch.findUnique({ where: { id: req.params.id } });
      if (!branch) return res.status(404).json({ error: 'الفرع غير موجود' });
      // No last-branch guard: the developer panel is allowed to delete any
      // branch. The confirmation dialog lists everything that goes with it and
      // requires the branch name to be typed.
      // Cascades to categories, products, areas, drivers, extras, customers,
      // orders, shifts, printers and offers by the schema's onDelete rules.
      await prisma.branch.delete({ where: { id: req.params.id } });
      return res.json({ success: true });
    } catch (err: any) {
      return fail(res, err, 'admindev DELETE /branches/:id');
    }
  });

  // ── Static: serve uploaded product images ─────────────────────────────
  const uploadsPath = uploadsRootDir;
  app.use('/uploads', (req, res, next) => {
    // Allow mobile browsers on any LAN origin to load product images
    res.setHeader('Access-Control-Allow-Origin', '*');
    // Upload filenames are unique, so a new image never replaces a previous
    // URL. Browsers can safely cache them for a year instead of downloading or
    // validating every catalogue picture again on each site visit.
    res.setHeader('Cache-Control', 'public, max-age=31536000, immutable');
    next();
  }, express.static(uploadsPath, {
    maxAge: '1y',
    etag: true,
    setHeaders: (res, filePath) => {
      const ext = path.extname(filePath).toLowerCase();
      const mimeMap: Record<string, string> = {
        '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg',
        '.png': 'image/png', '.webp': 'image/webp', '.gif': 'image/gif',
      };
      const contentType = mimeMap[ext];
      if (contentType) res.setHeader('Content-Type', contentType);
    },
  }));

  // ── Static: serve the Flutter customer web build, same-origin ──────────
  // Prefer the build bundled inside this repo (backend/web — used on Railway,
  // where only the backend folder is deployed). Fall back to the sibling
  // customer_Web build used in the local monorepo during development.
  const webBuildCandidates = [
    path.join(__dirname, '../web'),          // dist sibling (Railway: /app/web)
    path.join(process.cwd(), 'web'),         // cwd-based  (Railway: /app/web)
    path.join(__dirname, 'web'),             // server.js next to web/
    path.join(__dirname, '../../customer_Web/build/web'), // local monorepo
  ];
  const webBuildPath =
    webBuildCandidates.find((p) => fs.existsSync(path.join(p, 'index.html')))
    ?? webBuildCandidates[0];
  console.log(
    `🌐 Web build: ${webBuildPath} ` +
    `(found: ${fs.existsSync(path.join(webBuildPath, 'index.html'))})`,
  );
  app.use(express.static(webBuildPath));
  app.get('*', (req, res, next) => {
    if (
      req.path.startsWith('/api/') ||
      req.path.startsWith('/socket.io/') ||
      req.path.startsWith('/uploads/')
    ) return next();
    res.sendFile(path.join(webBuildPath, 'index.html'), (err) => {
      if (err) {
        res.status(404).send('Web app not built. Run: cd customer_Web && flutter build web');
      }
    });
  });

  // ── Last-resort error handler ──────────────────────────────────────────
  // Routes normally catch their own errors and call fail(); this covers what
  // escapes them (bad JSON bodies, thrown middleware, etc). It used to echo
  // err.message straight back to the client — fail() logs that instead.
  app.use((err: any, req: express.Request, res: express.Response, _next: express.NextFunction) => {
    fail(res, err, `unhandled ${req.method} ${req.path}`);
  });

  return app;
}
