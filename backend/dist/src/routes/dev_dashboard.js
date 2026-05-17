"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
function slug(name, prefix = '') {
    const base = (prefix ? prefix + '-' + name : name)
        .toLowerCase()
        .replace(/[^\w\s-]/g, '')
        .replace(/[\s_]+/g, '-')
        .replace(/^-+|-+$/g, '')
        .substring(0, 60) || 'branch';
    return base;
}
async function uniqueSlug(base) {
    let s = base;
    while (await index_1.prisma.branch.findUnique({ where: { slug: s } })) {
        s = base + '-' + Date.now().toString(36);
    }
    return s;
}
async function uniqueRestaurantSlug(base) {
    let s = base;
    while (await index_1.prisma.restaurant.findUnique({ where: { slug: s } })) {
        s = base + '-' + Date.now().toString(36);
    }
    return s;
}
// ─── Dashboard HTML ───────────────────────────────────────────────────────────
router.get('/', async (_req, res) => {
    try {
        const restaurants = await index_1.prisma.restaurant.findMany({
            include: {
                branches: {
                    include: {
                        users: { select: { id: true, name: true, role: true, pin: true, isActive: true } },
                        _count: { select: { orders: true } },
                    },
                    orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
                },
            },
            orderBy: { createdAt: 'desc' },
        });
        const totalBranches = restaurants.reduce((s, r) => s + r.branches.length, 0);
        const totalOrders = restaurants.reduce((s, r) => s + r.branches.reduce((bs, b) => bs + (b._count?.orders || 0), 0), 0);
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        res.send(buildHTML(restaurants, { total: restaurants.length, totalBranches, totalOrders }));
    }
    catch (err) {
        res.status(500).send('<h1>Error</h1><pre>' + err.message + '</pre>');
    }
});
// ─── Create restaurant (+ main branch + admin + cashier) ─────────────────────
router.post('/restaurants', async (req, res) => {
    try {
        const { name, nameAr, adminName, adminPin, cashierPin } = req.body;
        if (!name || !nameAr || !adminPin) {
            return res.status(400).json({ message: 'الاسم والاسم العربي والرقم السري مطلوبة' });
        }
        if (!/^\d{4}$/.test(adminPin)) {
            return res.status(400).json({ message: 'الرقم السري يجب أن يكون 4 أرقام' });
        }
        const restaurantSlug = await uniqueRestaurantSlug(slug(name));
        const branchSlug = await uniqueSlug(restaurantSlug + '-main');
        const restaurant = await index_1.prisma.restaurant.create({
            data: {
                name, nameAr, slug: restaurantSlug, isActive: true,
                branches: {
                    create: {
                        name: name + ' - الفرع الرئيسي',
                        nameAr: nameAr + ' - الرئيسي',
                        slug: branchSlug,
                        isMain: true,
                        isActive: true,
                        acceptingWebOrders: true,
                        users: {
                            create: [
                                { name: adminName || 'المدير', username: 'admin', pin: adminPin, role: 'admin', isActive: true },
                                { name: 'كاشير', username: 'cashier', pin: cashierPin || '2222', role: 'cashier', isActive: true },
                            ],
                        },
                        categories: {
                            create: [
                                { name: 'Pizza', nameAr: 'بيتزا', sortOrder: 1 },
                                { name: 'Drinks', nameAr: 'مشروبات', sortOrder: 2 },
                                { name: 'Appetizers', nameAr: 'مقبلات', sortOrder: 3 },
                            ],
                        },
                        areas: {
                            create: [
                                { name: 'Maadi', nameAr: 'المعادي', deliveryFee: 15, estimatedTime: 30, minOrder: 50 },
                                { name: 'Nasr City', nameAr: 'مدينة نصر', deliveryFee: 25, estimatedTime: 45, minOrder: 75 },
                            ],
                        },
                    },
                },
            },
            include: { branches: { include: { users: true } } },
        });
        const mainBranch = restaurant.branches[0];
        const admin = mainBranch.users.find(u => u.role === 'admin');
        const cashier = mainBranch.users.find(u => u.role === 'cashier');
        res.status(201).json({
            success: true,
            restaurant: { id: restaurant.id, slug: restaurant.slug },
            mainBranch: { id: mainBranch.id, slug: mainBranch.slug },
            admin: { pin: admin?.pin },
            cashier: { pin: cashier?.pin },
        });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
router.put('/restaurants/:id', async (req, res) => {
    try {
        const { name, nameAr, isActive } = req.body;
        const restaurant = await index_1.prisma.restaurant.update({
            where: { id: req.params.id },
            data: { ...(name && { name }), ...(nameAr && { nameAr }), ...(isActive !== undefined && { isActive }) },
        });
        if (isActive === false) {
            const io = req.app.get('io');
            if (io) {
                const branches = await index_1.prisma.branch.findMany({ where: { restaurantId: restaurant.id }, select: { id: true } });
                for (const b of branches) {
                    io.to(`pos_${b.id}`).emit('force_logout', { reason: 'تم إيقاف المطعم', isActive: false });
                    io.to(`admin_${b.id}`).emit('force_logout', { reason: 'تم إيقاف المطعم', isActive: false });
                }
            }
        }
        res.json({ success: true, restaurant });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
router.delete('/restaurants/:id', async (req, res) => {
    try {
        const restaurant = await index_1.prisma.restaurant.findUnique({
            where: { id: req.params.id },
            include: { branches: { select: { id: true } } },
        });
        if (!restaurant)
            return res.status(404).json({ message: 'المطعم غير موجود' });
        const io = req.app.get('io');
        for (const b of restaurant.branches) {
            if (io)
                io.to(`pos_${b.id}`).emit('force_logout', { reason: 'تم حذف المطعم', isActive: false });
            await _deleteBranchData(b.id);
        }
        await index_1.prisma.restaurant.delete({ where: { id: req.params.id } });
        res.json({ success: true, message: `تم حذف ${restaurant.name}` });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
// ─── Branch CRUD ──────────────────────────────────────────────────────────────
router.post('/restaurants/:restaurantId/branches', async (req, res) => {
    try {
        const { name, nameAr, address, phone, cashierName, cashierPin } = req.body;
        if (!name)
            return res.status(400).json({ message: 'اسم الفرع مطلوب' });
        const parent = await index_1.prisma.restaurant.findUnique({ where: { id: req.params.restaurantId } });
        if (!parent)
            return res.status(404).json({ message: 'المطعم غير موجود' });
        const branchSlugBase = slug(parent.slug + '-' + name);
        const branchSlug = await uniqueSlug(branchSlugBase);
        const branch = await index_1.prisma.branch.create({
            data: {
                restaurantId: parent.id,
                name,
                nameAr: nameAr || name,
                slug: branchSlug,
                address: address || null,
                phone: phone || null,
                isMain: false,
                isActive: true,
                acceptingWebOrders: true,
                users: {
                    create: [
                        { name: cashierName || 'كاشير', username: 'cashier', pin: cashierPin || '2222', role: 'cashier', isActive: true },
                    ],
                },
            },
            include: { users: true },
        });
        const cashier = branch.users.find(u => u.role === 'cashier');
        res.status(201).json({ success: true, branch: { id: branch.id, slug: branch.slug }, cashier: { pin: cashier?.pin } });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
router.put('/branches/:branchId', async (req, res) => {
    try {
        const { name, nameAr, address, phone, isActive, acceptingWebOrders } = req.body;
        const branch = await index_1.prisma.branch.update({
            where: { id: req.params.branchId },
            data: {
                ...(name !== undefined && { name }),
                ...(nameAr !== undefined && { nameAr }),
                ...(address !== undefined && { address }),
                ...(phone !== undefined && { phone }),
                ...(isActive !== undefined && { isActive }),
                ...(acceptingWebOrders !== undefined && { acceptingWebOrders }),
            },
        });
        if (isActive === false) {
            const io = req.app.get('io');
            if (io)
                io.to(`pos_${branch.id}`).emit('force_logout', { reason: 'تم إيقاف الفرع', isActive: false });
        }
        res.json({ success: true, branch });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
router.delete('/branches/:branchId', async (req, res) => {
    try {
        const branch = await index_1.prisma.branch.findUnique({ where: { id: req.params.branchId } });
        if (!branch)
            return res.status(404).json({ message: 'الفرع غير موجود' });
        if (branch.isMain)
            return res.status(400).json({ message: 'لا يمكن حذف الفرع الرئيسي' });
        const io = req.app.get('io');
        if (io)
            io.to(`pos_${branch.id}`).emit('force_logout', { reason: 'تم حذف الفرع', isActive: false });
        await _deleteBranchData(branch.id);
        res.json({ success: true, message: `تم حذف الفرع "${branch.name}"` });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
// ─── User PIN reset ───────────────────────────────────────────────────────────
router.put('/branches/:branchId/users/:userId/pin', async (req, res) => {
    try {
        const { pin } = req.body;
        if (!pin || !/^\d{4}$/.test(pin))
            return res.status(400).json({ message: 'الرقم السري 4 أرقام' });
        const user = await index_1.prisma.user.update({ where: { id: req.params.userId }, data: { pin }, select: { id: true, name: true } });
        res.json({ success: true, user, pin });
    }
    catch (err) {
        res.status(500).json({ message: err.message });
    }
});
// ─── Public branch list for login screen ─────────────────────────────────────
router.get('/api/dev/restaurants/active', async (_req, res) => {
    try {
        const restaurants = await index_1.prisma.restaurant.findMany({
            where: { isActive: true },
            select: { id: true, name: true, nameAr: true, slug: true, isActive: true },
        });
        res.json(restaurants);
    }
    catch (err) {
        res.status(500).json({ error: err.message });
    }
});
router.get('/api/dev/restaurants/:slug/branches', async (req, res) => {
    try {
        const restaurant = await index_1.prisma.restaurant.findUnique({ where: { slug: req.params.slug } });
        if (!restaurant)
            return res.status(404).json({ error: 'المطعم غير موجود' });
        const branches = await index_1.prisma.branch.findMany({
            where: { restaurantId: restaurant.id, isActive: true },
            select: { id: true, name: true, nameAr: true, slug: true, isMain: true },
            orderBy: [{ isMain: 'desc' }, { name: 'asc' }],
        });
        res.json(branches);
    }
    catch (err) {
        res.status(500).json({ error: err.message });
    }
});
// ─── Helper: delete all branch data ──────────────────────────────────────────
async function _deleteBranchData(branchId) {
    try {
        await index_1.prisma.$executeRaw `DELETE FROM "_ProductToGlobalExtra" WHERE "A" IN (SELECT "id" FROM "Product" WHERE "branchId" = ${branchId})`;
    }
    catch (_) { }
    await index_1.prisma.$transaction([
        index_1.prisma.driverDelivery.deleteMany({ where: { order: { branchId } } }),
        index_1.prisma.orderItemExtra.deleteMany({ where: { orderItem: { order: { branchId } } } }),
        index_1.prisma.orderItem.deleteMany({ where: { order: { branchId } } }),
        index_1.prisma.orderPrint.deleteMany({ where: { order: { branchId } } }),
        index_1.prisma.order.deleteMany({ where: { branchId } }),
        index_1.prisma.webOrder.deleteMany({ where: { branchId } }),
        index_1.prisma.customerAddress.deleteMany({ where: { customer: { branchId } } }),
        index_1.prisma.customer.deleteMany({ where: { branchId } }),
        index_1.prisma.productSize.deleteMany({ where: { product: { branchId } } }),
        index_1.prisma.product.deleteMany({ where: { branchId } }),
        index_1.prisma.category.deleteMany({ where: { branchId } }),
        index_1.prisma.area.deleteMany({ where: { branchId } }),
        index_1.prisma.globalExtra.deleteMany({ where: { branchId } }),
        index_1.prisma.cashierSession.deleteMany({ where: { branchId } }),
        index_1.prisma.syncMetadata.deleteMany({ where: { branchId } }),
        index_1.prisma.driver.deleteMany({ where: { branchId } }),
        index_1.prisma.user.deleteMany({ where: { branchId } }),
        index_1.prisma.branch.delete({ where: { id: branchId } }),
    ]);
}
// ─── HTML builder ─────────────────────────────────────────────────────────────
function buildHTML(restaurants, stats) {
    const restaurantRows = restaurants.map(r => {
        const branchRows = r.branches.map((b) => {
            const userBadges = b.users.map((u) => `<span class="badge ${u.role === 'admin' ? 'badge-admin' : 'badge-cashier'}"
           title="${u.name}: ${u.pin}"
           onclick="copyPin('${u.pin}', this)">${u.role} — ${u.pin}</span>`).join(' ');
            return `
        <tr class="branch-row ${b.isMain ? 'main-branch' : ''}">
          <td style="padding-left:32px">
            ${b.isMain ? '⭐' : '↳'} <strong>${b.name}</strong>
            ${b.isMain ? '<span class="tag">رئيسي</span>' : ''}
          </td>
          <td><code>${b.slug}</code></td>
          <td>${userBadges}</td>
          <td>${b._count?.orders ?? 0} طلب</td>
          <td>
            <span class="status-dot ${b.isActive ? 'active' : 'inactive'}"></span>
            ${b.isActive ? 'نشط' : 'متوقف'}
          </td>
          <td class="actions">
            <button onclick="toggleBranch('${b.id}', ${b.isActive})">${b.isActive ? '⏸ إيقاف' : '▶ تفعيل'}</button>
            ${!b.isMain ? `<button class="danger" onclick="deleteBranch('${b.id}', '${b.name}')">🗑 حذف</button>` : ''}
            <button onclick="resetPinModal('${b.id}')">🔑 تغيير PIN</button>
          </td>
        </tr>`;
        }).join('');
        return `
      <tr class="restaurant-row">
        <td colspan="6">
          <div class="restaurant-header">
            <div>
              <strong>${r.name}</strong>
              <span class="restaurant-slug">${r.slug}</span>
              <span class="tag ${r.isActive ? '' : 'tag-inactive'}">${r.isActive ? 'نشط' : 'متوقف'}</span>
            </div>
            <div class="actions">
              <button onclick="addBranchModal('${r.id}')">➕ إضافة فرع</button>
              <button onclick="toggleRestaurant('${r.id}', ${r.isActive})">${r.isActive ? '⏸ إيقاف' : '▶ تفعيل'}</button>
              <button class="danger" onclick="deleteRestaurant('${r.id}', '${r.name}')">🗑 حذف</button>
            </div>
          </div>
          <table class="branches-table">
            <thead><tr><th>الفرع</th><th>Slug</th><th>مستخدمون</th><th>طلبات</th><th>الحالة</th><th>إجراءات</th></tr></thead>
            <tbody>${branchRows || '<tr><td colspan="6" style="text-align:center;color:#aaa">لا يوجد فروع</td></tr>'}</tbody>
          </table>
        </td>
      </tr>`;
    }).join('');
    return `<!DOCTYPE html>
<html dir="rtl" lang="ar">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>QuickServe — Developer Dashboard</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: 'Segoe UI', sans-serif; background: #0f172a; color: #e2e8f0; min-height: 100vh; }
  .top-bar { background: #1e293b; padding: 16px 32px; display: flex; justify-content: space-between; align-items: center; border-bottom: 1px solid #334155; }
  .top-bar h1 { font-size: 1.4rem; color: #f8fafc; }
  .top-bar h1 span { color: #6366f1; }
  .stats { display: flex; gap: 16px; }
  .stat { background: #0f172a; border: 1px solid #334155; border-radius: 8px; padding: 8px 16px; text-align: center; }
  .stat .num { font-size: 1.5rem; font-weight: 700; color: #818cf8; }
  .stat .lbl { font-size: 0.75rem; color: #94a3b8; }
  .main { max-width: 1200px; margin: 0 auto; padding: 24px; }
  .toolbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 20px; }
  .btn-primary { background: #6366f1; color: white; border: none; padding: 10px 20px; border-radius: 8px; cursor: pointer; font-size: 0.95rem; }
  .btn-primary:hover { background: #4f46e5; }
  table { width: 100%; border-collapse: collapse; }
  .restaurant-row { background: #1e293b; }
  .restaurant-header { display: flex; justify-content: space-between; align-items: center; padding: 12px 16px; }
  .restaurant-slug { color: #64748b; font-size: 0.85rem; margin-right: 8px; }
  .branches-table { width: 100%; margin-top: 4px; border-top: 1px solid #334155; }
  .branches-table th, .branches-table td { padding: 10px 12px; text-align: right; font-size: 0.875rem; }
  .branches-table th { background: #0f172a; color: #64748b; font-weight: 500; }
  .branch-row { border-bottom: 1px solid #1e293b; }
  .branch-row:hover { background: #1a2744; }
  .main-branch { background: #1a2744 !important; }
  .badge { display: inline-block; padding: 3px 8px; border-radius: 12px; font-size: 0.8rem; cursor: pointer; margin: 2px; }
  .badge-admin { background: #312e81; color: #a5b4fc; }
  .badge-cashier { background: #164e63; color: #67e8f9; }
  .badge:hover { opacity: 0.8; }
  .status-dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-left: 4px; }
  .status-dot.active { background: #22c55e; }
  .status-dot.inactive { background: #ef4444; }
  .actions { display: flex; gap: 6px; flex-wrap: wrap; }
  .actions button { padding: 4px 10px; border: none; border-radius: 6px; cursor: pointer; font-size: 0.8rem; background: #334155; color: #e2e8f0; }
  .actions button:hover { background: #475569; }
  .actions button.danger { background: #7f1d1d; color: #fca5a5; }
  .actions button.danger:hover { background: #991b1b; }
  .tag { background: #1d4ed8; color: #93c5fd; border-radius: 4px; padding: 2px 6px; font-size: 0.75rem; margin: 0 4px; }
  .tag-inactive { background: #374151; color: #9ca3af; }
  .modal-overlay { display: none; position: fixed; inset: 0; background: rgba(0,0,0,0.6); z-index: 50; justify-content: center; align-items: center; }
  .modal-overlay.show { display: flex; }
  .modal { background: #1e293b; border: 1px solid #334155; border-radius: 12px; padding: 28px; width: 480px; max-width: 95vw; }
  .modal h2 { margin-bottom: 20px; color: #f1f5f9; }
  .form-row { margin-bottom: 16px; }
  .form-row label { display: block; font-size: 0.85rem; color: #94a3b8; margin-bottom: 6px; }
  .form-row input { width: 100%; background: #0f172a; border: 1px solid #334155; border-radius: 6px; padding: 9px 12px; color: #e2e8f0; font-size: 0.9rem; }
  .form-row input:focus { outline: none; border-color: #6366f1; }
  .modal-actions { display: flex; gap: 10px; justify-content: flex-end; margin-top: 20px; }
  .modal-actions button { padding: 9px 20px; border: none; border-radius: 8px; cursor: pointer; font-size: 0.9rem; }
  .modal-actions .cancel { background: #334155; color: #e2e8f0; }
  .modal-actions .submit { background: #6366f1; color: white; }
  .toast { position: fixed; bottom: 24px; left: 50%; transform: translateX(-50%); background: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 12px 24px; font-size: 0.9rem; z-index: 100; display: none; }
  .toast.show { display: block; animation: fadein 0.3s; }
  @keyframes fadein { from { opacity: 0; transform: translateX(-50%) translateY(10px); } to { opacity: 1; transform: translateX(-50%) translateY(0); } }
  code { background: #0f172a; padding: 2px 6px; border-radius: 4px; color: #818cf8; font-size: 0.85rem; }
</style>
</head>
<body>
<div class="top-bar">
  <h1>QuickServe <span>Developer Dashboard</span></h1>
  <div class="stats">
    <div class="stat"><div class="num">${stats.total}</div><div class="lbl">مطاعم</div></div>
    <div class="stat"><div class="num">${stats.totalBranches}</div><div class="lbl">فروع</div></div>
    <div class="stat"><div class="num">${stats.totalOrders}</div><div class="lbl">طلبات</div></div>
  </div>
</div>

<div class="main">
  <div class="toolbar">
    <h2 style="color:#94a3b8">إدارة المطاعم والفروع</h2>
    <button class="btn-primary" onclick="addRestaurantModal()">➕ مطعم جديد</button>
  </div>
  <table>
    <tbody>${restaurantRows || '<tr><td style="text-align:center;padding:40px;color:#64748b">لا توجد مطاعم بعد</td></tr>'}</tbody>
  </table>
</div>

<!-- Add Restaurant Modal -->
<div id="modalRestaurant" class="modal-overlay">
  <div class="modal">
    <h2>➕ إضافة مطعم جديد</h2>
    <div class="form-row"><label>الاسم بالإنجليزية *</label><input id="r_name" placeholder="My Restaurant"></div>
    <div class="form-row"><label>الاسم بالعربية *</label><input id="r_nameAr" placeholder="مطعمي"></div>
    <div class="form-row"><label>اسم المدير</label><input id="r_adminName" placeholder="المدير"></div>
    <div class="form-row"><label>PIN المدير (4 أرقام) *</label><input id="r_adminPin" type="text" maxlength="4" placeholder="1234"></div>
    <div class="form-row"><label>PIN الكاشير</label><input id="r_cashierPin" type="text" maxlength="4" placeholder="2222"></div>
    <div class="modal-actions">
      <button class="cancel" onclick="closeModal('modalRestaurant')">إلغاء</button>
      <button class="submit" onclick="submitRestaurant()">إنشاء المطعم</button>
    </div>
  </div>
</div>

<!-- Add Branch Modal -->
<div id="modalBranch" class="modal-overlay">
  <div class="modal">
    <h2>➕ إضافة فرع جديد</h2>
    <input type="hidden" id="b_restaurantId">
    <div class="form-row"><label>اسم الفرع *</label><input id="b_name" placeholder="فرع المعادي"></div>
    <div class="form-row"><label>الاسم بالعربية</label><input id="b_nameAr" placeholder="فرع المعادي"></div>
    <div class="form-row"><label>العنوان</label><input id="b_address" placeholder="شارع..."></div>
    <div class="form-row"><label>رقم الهاتف</label><input id="b_phone" placeholder="01XXXXXXXXX"></div>
    <div class="form-row"><label>اسم الكاشير</label><input id="b_cashierName" placeholder="كاشير"></div>
    <div class="form-row"><label>PIN الكاشير</label><input id="b_cashierPin" type="text" maxlength="4" placeholder="2222"></div>
    <div class="modal-actions">
      <button class="cancel" onclick="closeModal('modalBranch')">إلغاء</button>
      <button class="submit" onclick="submitBranch()">إنشاء الفرع</button>
    </div>
  </div>
</div>

<!-- Reset PIN Modal -->
<div id="modalPin" class="modal-overlay">
  <div class="modal">
    <h2>🔑 تغيير PIN</h2>
    <input type="hidden" id="pin_branchId">
    <div id="pin_userList"></div>
    <div class="modal-actions">
      <button class="cancel" onclick="closeModal('modalPin')">إغلاق</button>
    </div>
  </div>
</div>

<div id="toast" class="toast"></div>

<script>
function toast(msg, ok = true) {
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.style.borderColor = ok ? '#22c55e' : '#ef4444';
  t.classList.add('show');
  setTimeout(() => t.classList.remove('show'), 3000);
}

function closeModal(id) { document.getElementById(id).classList.remove('show'); }
function addRestaurantModal() { document.getElementById('modalRestaurant').classList.add('show'); }
function addBranchModal(restaurantId) {
  document.getElementById('b_restaurantId').value = restaurantId;
  document.getElementById('modalBranch').classList.add('show');
}

function copyPin(pin, el) {
  navigator.clipboard.writeText(pin).then(() => {
    el.style.opacity = '0.5';
    setTimeout(() => el.style.opacity = '1', 800);
    toast('تم نسخ الـ PIN: ' + pin);
  });
}

async function submitRestaurant() {
  const body = {
    name: document.getElementById('r_name').value.trim(),
    nameAr: document.getElementById('r_nameAr').value.trim(),
    adminName: document.getElementById('r_adminName').value.trim(),
    adminPin: document.getElementById('r_adminPin').value.trim(),
    cashierPin: document.getElementById('r_cashierPin').value.trim(),
  };
  if (!body.name || !body.nameAr || !body.adminPin) { toast('الحقول المطلوبة غير مكتملة', false); return; }
  const r = await fetch('/restaurants', { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(body) });
  const d = await r.json();
  if (d.success) { toast('تم إنشاء المطعم والفرع الرئيسي ✓'); setTimeout(() => location.reload(), 1000); }
  else { toast(d.message || 'خطأ', false); }
}

async function submitBranch() {
  const restaurantId = document.getElementById('b_restaurantId').value;
  const body = {
    name: document.getElementById('b_name').value.trim(),
    nameAr: document.getElementById('b_nameAr').value.trim(),
    address: document.getElementById('b_address').value.trim(),
    phone: document.getElementById('b_phone').value.trim(),
    cashierName: document.getElementById('b_cashierName').value.trim(),
    cashierPin: document.getElementById('b_cashierPin').value.trim() || '2222',
  };
  if (!body.name) { toast('اسم الفرع مطلوب', false); return; }
  const r = await fetch('/restaurants/' + restaurantId + '/branches', { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(body) });
  const d = await r.json();
  if (d.success) { toast('تم إنشاء الفرع ✓'); setTimeout(() => location.reload(), 1000); }
  else { toast(d.message || 'خطأ', false); }
}

async function toggleRestaurant(id, isActive) {
  if (!confirm(isActive ? 'إيقاف هذا المطعم؟' : 'تفعيل المطعم؟')) return;
  const r = await fetch('/restaurants/' + id, { method: 'PUT', headers: {'Content-Type':'application/json'}, body: JSON.stringify({ isActive: !isActive }) });
  const d = await r.json();
  if (d.success) location.reload();
  else toast(d.message || 'خطأ', false);
}

async function toggleBranch(id, isActive) {
  if (!confirm(isActive ? 'إيقاف هذا الفرع؟' : 'تفعيل الفرع؟')) return;
  const r = await fetch('/branches/' + id, { method: 'PUT', headers: {'Content-Type':'application/json'}, body: JSON.stringify({ isActive: !isActive }) });
  const d = await r.json();
  if (d.success) location.reload();
  else toast(d.message || 'خطأ', false);
}

async function deleteRestaurant(id, name) {
  if (!confirm('حذف "' + name + '"؟ هذا الإجراء لا يمكن التراجع عنه.')) return;
  if (!confirm('تأكيد الحذف النهائي لـ "' + name + '"؟')) return;
  const r = await fetch('/restaurants/' + id, { method: 'DELETE' });
  const d = await r.json();
  if (d.success) { toast('تم الحذف'); setTimeout(() => location.reload(), 1000); }
  else toast(d.message || 'خطأ', false);
}

async function deleteBranch(id, name) {
  if (!confirm('حذف الفرع "' + name + '"؟')) return;
  if (!confirm('تأكيد الحذف النهائي؟')) return;
  const r = await fetch('/branches/' + id, { method: 'DELETE' });
  const d = await r.json();
  if (d.success) { toast('تم حذف الفرع'); setTimeout(() => location.reload(), 1000); }
  else toast(d.message || 'خطأ', false);
}

async function resetPinModal(branchId) {
  document.getElementById('pin_branchId').value = branchId;
  const r = await fetch('/branches/' + branchId + '/users');
  if (!r.ok) { toast('تعذر تحميل المستخدمين', false); return; }
  const users = await r.json();
  const list = users.map(u =>
    '<div class="form-row"><label>' + u.role + ': ' + u.name + '</label>' +
    '<div style="display:flex;gap:8px">' +
    '<input id="pin_' + u.id + '" type="text" maxlength="4" placeholder="PIN جديد" style="flex:1">' +
    '<button onclick="submitPin(\\''+branchId+'\\',\\''+u.id+'\\')" style="padding:9px 14px;background:#6366f1;color:white;border:none;border-radius:6px;cursor:pointer">حفظ</button>' +
    '</div></div>'
  ).join('');
  document.getElementById('pin_userList').innerHTML = list;
  document.getElementById('modalPin').classList.add('show');
}

async function submitPin(branchId, userId) {
  const pin = document.getElementById('pin_' + userId).value.trim();
  if (!/^\\d{4}$/.test(pin)) { toast('PIN يجب أن يكون 4 أرقام', false); return; }
  const r = await fetch('/branches/' + branchId + '/users/' + userId + '/pin', { method: 'PUT', headers: {'Content-Type':'application/json'}, body: JSON.stringify({ pin }) });
  const d = await r.json();
  if (d.success) toast('تم تحديث الـ PIN ✓');
  else toast(d.message || 'خطأ', false);
}

// Branch users endpoint for modal
async function fetchBranchUsers(branchId) {
  const r = await fetch('/api/branches/' + branchId + '/users');
  return r.ok ? r.json() : [];
}

// Override fetch for /branches/:id/users to use correct endpoint
const _origFetch = window.fetch.bind(window);
window.fetch = function(url, opts) {
  if (typeof url === 'string' && url.match(/^\\/branches\\/[^\\/]+\\/users$/)) {
    url = '/api' + url;
  }
  return _origFetch(url, opts);
};
</script>
</body>
</html>`;
}
exports.default = router;
//# sourceMappingURL=dev_dashboard.js.map