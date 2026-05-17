"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../index");
const router = (0, express_1.Router)();
const startTime = Date.now();
router.get('/', async (_req, res) => {
    try {
        const [restaurants, totalOrders, totalRevenue] = await Promise.all([
            index_1.prisma.restaurant.findMany({
                include: { _count: { select: { branches: true } } },
                orderBy: { createdAt: 'desc' },
            }),
            index_1.prisma.order.count(),
            index_1.prisma.order.aggregate({ _sum: { total: true }, where: { isPaid: true } }),
        ]);
        const totalRestaurants = restaurants.length;
        const totalUsers = await index_1.prisma.user.count();
        const revenue = totalRevenue._sum.total || 0;
        const uptime = Math.floor((Date.now() - startTime) / 1000);
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        res.send(renderDashboard({ restaurants, totalRestaurants, totalUsers, totalOrders, revenue, uptime }));
    }
    catch (error) {
        console.error('Dashboard error:', error);
        res.status(500).json({ message: 'خطأ في تحميل لوحة التحكم' });
    }
});
router.get('/health', (_req, res) => {
    res.json({ status: 'ok', uptime: Date.now() - startTime, timestamp: new Date().toISOString(), database: 'connected' });
});
function renderDashboard(data) {
    const { restaurants, totalRestaurants, totalUsers, totalOrders, revenue, uptime } = data;
    const h = (uptime) => { const s = uptime % 60; const m = Math.floor(uptime / 60) % 60; const h = Math.floor(uptime / 3600); return `${h}h ${m}m ${s}s`; };
    return `<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1.0">
<title>QuickServe Dev Dashboard</title>
<link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.5.1/css/all.min.css">
<script src="https://cdn.jsdelivr.net/npm/chart.js@4.4.7/dist/chart.umd.min.js"></script>
<style>
:root {
  --bg: #0f0f23; --bg2: #1a1a3e; --bg3: #252550; --text: #e0e0ff; --text2: #9898cc;
  --primary: #6c5ce7; --primary-light: #a29bfe; --success: #00b894; --danger: #ff6b6b;
  --warning: #fdcb6e; --info: #74b9ff; --border: #2d2d5e; --shadow: 0 4px 24px rgba(0,0,0,0.3);
  --radius: 12px; --radius-sm: 8px; --transition: all 0.3s cubic-bezier(0.4,0,0.2,1);
}
.light { --bg: #f0f2f5; --bg2: #ffffff; --bg3: #f8f9fa; --text: #1a1a2e; --text2: #666;
  --primary: #6c5ce7; --primary-light: #a29bfe; --border: #e0e0e0; --shadow: 0 4px 24px rgba(0,0,0,0.08); }
* { margin: 0; padding: 0; box-sizing: border-box; }
body { font-family: 'Segoe UI', system-ui, -apple-system, sans-serif; background: var(--bg); color: var(--text); min-height: 100vh; transition: var(--transition); }
::-webkit-scrollbar { width: 6px; }
::-webkit-scrollbar-track { background: var(--bg2); }
::-webkit-scrollbar-thumb { background: var(--primary); border-radius: 3px; }

.layout { display: flex; min-height: 100vh; }
.sidebar { width: 250px; background: var(--bg2); border-left: 1px solid var(--border); padding: 24px 16px; display: flex; flex-direction: column; position: fixed; right: 0; top: 0; bottom: 0; z-index: 100; transition: var(--transition); }
.sidebar-logo { display: flex; align-items: center; gap: 12px; padding: 0 8px 24px; border-bottom: 1px solid var(--border); margin-bottom: 24px; }
.sidebar-logo i { font-size: 28px; color: var(--primary); }
.sidebar-logo span { font-size: 18px; font-weight: 700; }
.sidebar-nav { flex: 1; display: flex; flex-direction: column; gap: 4px; }
.sidebar-nav a { display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-radius: var(--radius-sm); color: var(--text2); text-decoration: none; transition: var(--transition); font-size: 14px; }
.sidebar-nav a:hover, .sidebar-nav a.active { background: var(--primary); color: #fff; }
.sidebar-nav a i { width: 20px; text-align: center; }
.sidebar-footer { padding-top: 16px; border-top: 1px solid var(--border); }
.main { flex: 1; margin-right: 250px; padding: 24px 32px; }

.header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 28px; flex-wrap: wrap; gap: 16px; }
.header h1 { font-size: 24px; display: flex; align-items: center; gap: 12px; }
.header h1 i { color: var(--primary); }
.header-actions { display: flex; align-items: center; gap: 12px; }
.header-actions button, .btn-icon { width: 40px; height: 40px; border-radius: var(--radius-sm); border: 1px solid var(--border); background: var(--bg2); color: var(--text2); cursor: pointer; display: flex; align-items: center; justify-content: center; transition: var(--transition); font-size: 16px; }
.header-actions button:hover { background: var(--primary); color: #fff; border-color: var(--primary); }

.stats-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; margin-bottom: 28px; }
.stat-card { background: var(--bg2); border-radius: var(--radius); padding: 20px 24px; border: 1px solid var(--border); transition: var(--transition); position: relative; overflow: hidden; }
.stat-card:hover { transform: translateY(-2px); box-shadow: var(--shadow); }
.stat-card .stat-icon { position: absolute; left: 16px; top: 50%; transform: translateY(-50%); font-size: 48px; opacity: 0.08; }
.stat-card .stat-label { font-size: 13px; color: var(--text2); margin-bottom: 4px; }
.stat-card .stat-value { font-size: 28px; font-weight: 700; }
.stat-card .stat-sub { font-size: 12px; color: var(--text2); margin-top: 4px; }
.stat-card .stat-change { font-size: 12px; margin-top: 4px; }
.stat-card .stat-change.up { color: var(--success); }
.stat-card .stat-change.down { color: var(--danger); }
.stat-card:nth-child(1) { border-right: 3px solid var(--primary); }
.stat-card:nth-child(2) { border-right: 3px solid var(--success); }
.stat-card:nth-child(3) { border-right: 3px solid var(--warning); }
.stat-card:nth-child(4) { border-right: 3px solid var(--info); }
.stat-card:nth-child(5) { border-right: 3px solid var(--danger); }

.card { background: var(--bg2); border-radius: var(--radius); border: 1px solid var(--border); margin-bottom: 24px; overflow: hidden; transition: var(--transition); }
.card:hover { box-shadow: var(--shadow); }
.card-header { display: flex; justify-content: space-between; align-items: center; padding: 16px 20px; border-bottom: 1px solid var(--border); flex-wrap: wrap; gap: 12px; }
.card-header h3 { font-size: 16px; display: flex; align-items: center; gap: 8px; }
.card-body { padding: 20px; }

.toolbar { display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 12px; }
.toolbar-left { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
.toolbar-right { display: flex; gap: 8px; align-items: center; }
.search-box { position: relative; }
.search-box i { position: absolute; right: 12px; top: 50%; transform: translateY(-50%); color: var(--text2); font-size: 14px; }
.search-box input { padding: 8px 36px 8px 12px; border-radius: var(--radius-sm); border: 1px solid var(--border); background: var(--bg3); color: var(--text); font-size: 13px; width: 250px; outline: none; transition: var(--transition); }
.search-box input:focus { border-color: var(--primary); box-shadow: 0 0 0 3px rgba(108,92,231,0.15); }
.search-box input::placeholder { color: var(--text2); }
.btn { padding: 8px 16px; border-radius: var(--radius-sm); border: none; cursor: pointer; font-size: 13px; display: inline-flex; align-items: center; gap: 6px; transition: var(--transition); text-decoration: none; }
.btn-primary { background: var(--primary); color: #fff; }
.btn-primary:hover { background: var(--primary-light); }
.btn-success { background: var(--success); color: #fff; }
.btn-success:hover { opacity: 0.85; }
.btn-danger { background: var(--danger); color: #fff; }
.btn-danger:hover { opacity: 0.85; }
.btn-warning { background: var(--warning); color: #1a1a2e; }
.btn-warning:hover { opacity: 0.85; }
.btn-outline { background: transparent; color: var(--text2); border: 1px solid var(--border); }
.btn-outline:hover { background: var(--bg3); }
.btn-sm { padding: 5px 10px; font-size: 12px; }
.btn-xs { padding: 3px 8px; font-size: 11px; border-radius: 4px; }

.table-wrap { overflow-x: auto; }
table { width: 100%; border-collapse: collapse; font-size: 13px; }
thead th { padding: 12px 16px; text-align: right; border-bottom: 2px solid var(--border); color: var(--text2); font-weight: 600; font-size: 12px; text-transform: uppercase; letter-spacing: 0.5px; white-space: nowrap; cursor: pointer; user-select: none; }
thead th:hover { color: var(--primary); }
thead th i { margin-right: 4px; font-size: 10px; opacity: 0.5; }
thead th.sorted i { opacity: 1; color: var(--primary); }
tbody tr { border-bottom: 1px solid var(--border); transition: var(--transition); }
tbody tr:hover { background: var(--bg3); }
tbody td { padding: 12px 16px; vertical-align: middle; }
.badge { display: inline-block; padding: 3px 10px; border-radius: 20px; font-size: 11px; font-weight: 600; }
.badge-active { background: rgba(0,184,148,0.15); color: var(--success); }
.badge-inactive { background: rgba(255,107,107,0.15); color: var(--danger); }
.actions-cell { display: flex; gap: 4px; }
.toggle { position: relative; width: 40px; height: 22px; background: var(--danger); border-radius: 11px; cursor: pointer; transition: var(--transition); border: none; padding: 0; }
.toggle.active { background: var(--success); }
.toggle::after { content: ''; position: absolute; top: 2px; right: 2px; width: 18px; height: 18px; background: #fff; border-radius: 50%; transition: var(--transition); }
.toggle.active::after { right: 20px; }
.restaurant-name { font-weight: 600; color: var(--primary-light); cursor: pointer; }
.restaurant-name:hover { text-decoration: underline; }
.pagination { display: flex; justify-content: center; align-items: center; gap: 8px; padding: 16px 0 0; }
.pagination button { padding: 6px 12px; border-radius: var(--radius-sm); border: 1px solid var(--border); background: var(--bg3); color: var(--text); cursor: pointer; transition: var(--transition); font-size: 12px; }
.pagination button:hover { background: var(--primary); color: #fff; border-color: var(--primary); }
.pagination button.active { background: var(--primary); color: #fff; border-color: var(--primary); }
.pagination button:disabled { opacity: 0.4; cursor: not-allowed; }

.form-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; }
.form-group { display: flex; flex-direction: column; gap: 4px; }
.form-group.full { grid-column: 1 / -1; }
.form-group label { font-size: 12px; color: var(--text2); font-weight: 600; }
.form-group input, .form-group select { padding: 10px 12px; border-radius: var(--radius-sm); border: 1px solid var(--border); background: var(--bg3); color: var(--text); font-size: 13px; outline: none; transition: var(--transition); }
.form-group input:focus, .form-group select:focus { border-color: var(--primary); box-shadow: 0 0 0 3px rgba(108,92,231,0.15); }
.form-group input::placeholder { color: var(--text2); }
.form-group .char-counter { font-size: 11px; color: var(--text2); text-align: left; margin-top: 2px; }
.form-group .char-counter.warning { color: var(--warning); }
.form-group .char-counter.danger { color: var(--danger); }
.form-group .error-text { font-size: 11px; color: var(--danger); margin-top: 2px; display: none; }
.form-group.invalid input { border-color: var(--danger); }
.form-group.invalid .error-text { display: block; }
.form-group .pin-strength { height: 4px; border-radius: 2px; background: var(--border); margin-top: 4px; overflow: hidden; }
.form-group .pin-strength-bar { height: 100%; width: 0; border-radius: 2px; transition: var(--transition); }
.form-group .pin-strength-bar.weak { width: 33%; background: var(--danger); }
.form-group .pin-strength-bar.medium { width: 66%; background: var(--warning); }
.form-group .pin-strength-bar.strong { width: 100%; background: var(--success); }

.modal-overlay { display: none; position: fixed; top: 0; left: 0; right: 0; bottom: 0; background: rgba(0,0,0,0.6); z-index: 1000; justify-content: center; align-items: center; padding: 20px; backdrop-filter: blur(4px); animation: fadeIn 0.2s; }
.modal-overlay.open { display: flex; }
.modal { background: var(--bg2); border-radius: var(--radius); width: 100%; max-width: 700px; max-height: 85vh; overflow: hidden; box-shadow: 0 24px 48px rgba(0,0,0,0.4); animation: slideUp 0.3s; }
.modal-header { display: flex; justify-content: space-between; align-items: center; padding: 16px 20px; border-bottom: 1px solid var(--border); }
.modal-header h3 { font-size: 16px; gap: 8px; display: flex; align-items: center; }
.modal-close { width: 32px; height: 32px; border-radius: 8px; border: none; background: var(--bg3); color: var(--text2); cursor: pointer; display: flex; align-items: center; justify-content: center; transition: var(--transition); font-size: 16px; }
.modal-close:hover { background: var(--danger); color: #fff; }
.modal-body { padding: 20px; overflow-y: auto; max-height: calc(85vh - 130px); }

.tabs { display: flex; border-bottom: 2px solid var(--border); margin-bottom: 20px; gap: 0; }
.tab { padding: 10px 20px; cursor: pointer; border-bottom: 2px solid transparent; margin-bottom: -2px; color: var(--text2); font-size: 13px; font-weight: 600; transition: var(--transition); display: flex; align-items: center; gap: 6px; }
.tab:hover { color: var(--text); }
.tab.active { color: var(--primary); border-bottom-color: var(--primary); }
.tab-content { display: none; }
.tab-content.active { display: block; }

.info-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.info-item { padding: 12px; background: var(--bg3); border-radius: var(--radius-sm); }
.info-item .label { font-size: 11px; color: var(--text2); text-transform: uppercase; letter-spacing: 0.5px; }
.info-item .value { font-size: 16px; font-weight: 600; margin-top: 4px; }
.info-item .value.code { font-family: 'Courier New', monospace; font-size: 14px; letter-spacing: 2px; color: var(--primary-light); }

.link-row { display: flex; justify-content: space-between; align-items: center; padding: 8px 12px; background: var(--bg3); border-radius: var(--radius-sm); margin-bottom: 8px; }
.link-row code { font-size: 12px; color: var(--text2); word-break: break-all; flex: 1; margin: 0 12px; }
.copy-btn { background: var(--primary); color: #fff; border: none; padding: 6px 12px; border-radius: 4px; cursor: pointer; font-size: 11px; transition: var(--transition); }
.copy-btn:hover { background: var(--primary-light); }
.copy-all-btn { background: var(--success); color: #fff; border: none; padding: 8px 16px; border-radius: var(--radius-sm); cursor: pointer; font-size: 12px; transition: var(--transition); margin-top: 8px; }
.copy-all-btn:hover { opacity: 0.85; }

.user-row { display: flex; justify-content: space-between; align-items: center; padding: 10px 12px; background: var(--bg3); border-radius: var(--radius-sm); margin-bottom: 8px; }
.user-row .user-info { display: flex; align-items: center; gap: 10px; }
.user-row .user-avatar { width: 32px; height: 32px; border-radius: 50%; background: var(--primary); display: flex; align-items: center; justify-content: center; color: #fff; font-size: 13px; font-weight: 600; }
.reset-pin-btn { background: var(--warning); color: #1a1a2e; border: none; padding: 4px 10px; border-radius: 4px; cursor: pointer; font-size: 11px; transition: var(--transition); }
.reset-pin-btn:hover { opacity: 0.85; }
.add-user-form { display: flex; gap: 8px; margin-top: 12px; flex-wrap: wrap; }
.add-user-form input { padding: 6px 10px; border-radius: 4px; border: 1px solid var(--border); background: var(--bg3); color: var(--text); font-size: 12px; outline: none; flex: 1; min-width: 100px; }
.add-user-form input:focus { border-color: var(--primary); }
.stats-mini { display: grid; grid-template-columns: repeat(auto-fit, minmax(100px, 1fr)); gap: 8px; margin-top: 12px; }
.stat-mini-item { text-align: center; padding: 12px; background: var(--bg3); border-radius: var(--radius-sm); }
.stat-mini-item .num { font-size: 20px; font-weight: 700; }
.stat-mini-item .lbl { font-size: 11px; color: var(--text2); margin-top: 2px; }

.toast-container { position: fixed; bottom: 24px; left: 24px; z-index: 9999; display: flex; flex-direction: column; gap: 8px; }
.toast { display: flex; align-items: center; gap: 10px; padding: 12px 20px; border-radius: var(--radius-sm); background: var(--bg2); border: 1px solid var(--border); box-shadow: var(--shadow); animation: slideIn 0.3s; font-size: 13px; min-width: 280px; }
.toast.success { border-right: 3px solid var(--success); }
.toast.error { border-right: 3px solid var(--danger); }
.toast.info { border-right: 3px solid var(--info); }
.toast i { font-size: 18px; }
.toast.success i { color: var(--success); }
.toast.error i { color: var(--danger); }
.toast.info i { color: var(--info); }

@keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }
@keyframes slideUp { from { transform: translateY(20px); opacity: 0; } to { transform: translateY(0); opacity: 1; } }
@keyframes slideIn { from { transform: translateX(-20px); opacity: 0; } to { transform: translateX(0); opacity: 1; } }
@keyframes spin { to { transform: rotate(360deg); } }
.loading { display: inline-block; width: 18px; height: 18px; border: 2px solid var(--border); border-radius: 50%; border-top-color: var(--primary); animation: spin 0.6s linear infinite; }

.empty-state { text-align: center; padding: 48px 20px; color: var(--text2); }
.empty-state i { font-size: 48px; margin-bottom: 12px; opacity: 0.3; }
.empty-state p { font-size: 14px; }

@media(max-width:1024px) {
  .sidebar { width: 60px; padding: 16px 8px; }
  .sidebar-logo span, .sidebar-nav a span, .sidebar-nav a i:last-child, .sidebar-footer span { display: none; }
  .sidebar-logo { padding: 0 4px 16px; justify-content: center; }
  .sidebar-nav a { justify-content: center; padding: 12px; }
  .main { margin-right: 60px; padding: 16px; }
  .form-grid { grid-template-columns: 1fr; }
  .info-grid { grid-template-columns: 1fr; }
}
@media(max-width:600px) {
  .stats-grid { grid-template-columns: 1fr 1fr; }
  .header { flex-direction: column; align-items: flex-start; }
  .search-box input { width: 180px; }
}
</style>
</head>
<body>
<div class="layout">
  <aside class="sidebar">
    <div class="sidebar-logo"><i class="fas fa-crown"></i><span>QuickServe Dev</span></div>
    <nav class="sidebar-nav">
      <a href="/" class="active"><i class="fas fa-home"></i><span>الرئيسية</span></a>
      <a href="/health"><i class="fas fa-heartbeat"></i><span>حالة السيرفر</span></a>
    </nav>
    <div class="sidebar-footer">
      <a href="#" onclick="toggleTheme()"><i class="fas fa-moon"></i><span>الوضع الليلي</span></a>
    </div>
  </aside>
  <div class="main">
    <div class="header">
      <h1><i class="fas fa-tachometer-alt"></i>لوحة تحكم المطور</h1>
      <div class="header-actions">
        <button onclick="location.reload()" title="تحديث"><i class="fas fa-sync-alt"></i></button>
        <button onclick="toggleTheme()" title="تبديل السمة"><i class="fas fa-palette"></i></button>
      </div>
    </div>

    <div class="stats-grid">
      <div class="stat-card">
        <i class="fas fa-store stat-icon"></i>
        <div class="stat-label">إجمالي المطاعم</div>
        <div class="stat-value" id="statRestaurants">${totalRestaurants}</div>
        <div class="stat-sub">مطعم نشط</div>
      </div>
      <div class="stat-card">
        <i class="fas fa-users stat-icon"></i>
        <div class="stat-label">المستخدمين</div>
        <div class="stat-value" id="statUsers">${totalUsers}</div>
        <div class="stat-sub">أدمن - كاشير</div>
      </div>
      <div class="stat-card">
        <i class="fas fa-receipt stat-icon"></i>
        <div class="stat-label">إجمالي الطلبات</div>
        <div class="stat-value" id="statOrders">${totalOrders}</div>
        <div class="stat-sub">منذ بداية التشغيل</div>
      </div>
      <div class="stat-card">
        <i class="fas fa-dollar-sign stat-icon"></i>
        <div class="stat-label">الإيرادات</div>
        <div class="stat-value" id="statRevenue">${revenue.toLocaleString()} <span style="font-size:14px;color:var(--text2)">ج.م</span></div>
        <div class="stat-sub">المدفوع فقط</div>
      </div>
      <div class="stat-card">
        <i class="fas fa-clock stat-icon"></i>
        <div class="stat-label">وقت التشغيل</div>
        <div class="stat-value" id="statUptime">${h(uptime)}</div>
        <div class="stat-sub" id="uptimeSub">منذ بدء التشغيل</div>
      </div>
    </div>

    <div class="card">
      <div class="card-header">
        <h3><i class="fas fa-store"></i>المطاعم</h3>
        <div class="toolbar">
          <div class="toolbar-left">
            <div class="search-box">
              <i class="fas fa-search"></i>
              <input type="text" id="searchInput" placeholder="بحث بالاسم..." oninput="filterTable()">
            </div>
            <select id="sortSelect" class="btn btn-outline btn-sm" onchange="sortTable()" style="padding:8px 12px;border-radius:var(--radius-sm);border:1px solid var(--border);background:var(--bg3);color:var(--text);font-size:13px;outline:none;cursor:pointer">
              <option value="name">الاسم</option>
              <option value="date" selected>تاريخ الإنشاء</option>
              <option value="status">الحالة</option>
            </select>
          </div>
          <div class="toolbar-right">
            <button class="btn btn-success btn-sm" onclick="exportCSV()"><i class="fas fa-download"></i>CSV</button>
            <button class="btn btn-primary btn-sm" onclick="openAddModal()"><i class="fas fa-plus"></i>إضافة مطعم</button>
          </div>
        </div>
      </div>
      <div class="card-body">
        <div class="table-wrap">
          <table>
            <thead>
              <tr>
                <th onclick="sortByColumn('name')">المطعم <i class="fas fa-sort"></i></th>
                <th onclick="sortByColumn('status')">الحالة <i class="fas fa-sort"></i></th>
                <th>المستخدمين</th>
                <th>الطلبات</th>
                <th>المنتجات</th>
                <th onclick="sortByColumn('date')">تاريخ الإنشاء <i class="fas fa-sort"></i></th>
                <th>إجراءات</th>
              </tr>
            </thead>
            <tbody id="restaurantsBody">
              ${restaurants.map(r => `
              <tr data-id="${r.id}" data-name="${r.name}" data-status="${r.isActive ? 'active' : 'inactive'}" data-date="${r.createdAt}">
                <td><span class="restaurant-name" onclick="openDetailModal('${r.id}')">${r.name}${r.nameAr ? `<br><small style="color:var(--text2)">${r.nameAr}</small>` : ''}</span></td>
                <td><span class="badge ${r.isActive ? 'badge-active' : 'badge-inactive'}">${r.isActive ? 'نشط' : 'موقف'}</span></td>
                <td>${r._count.branches}</td>
                <td>-</td>
                <td>-</td>
                <td>${new Date(r.createdAt).toLocaleDateString('ar-EG')}</td>
                <td>
                  <div class="actions-cell">
                    <button class="toggle ${r.isActive ? 'active' : ''}" onclick="toggleStatus('${r.id}')" title="${r.isActive ? 'إيقاف' : 'تفعيل'}"></button>
                    <button class="btn btn-sm btn-outline" onclick="openEditModal('${r.id}')" title="تعديل"><i class="fas fa-edit"></i></button>
                    <button class="btn btn-sm btn-danger" onclick="deleteRestaurant('${r.id}')" title="حذف"><i class="fas fa-trash"></i></button>
                  </div>
                </td>
              </tr>`).join('')}
            </tbody>
          </table>
          ${restaurants.length === 0 ? '<div class="empty-state"><i class="fas fa-store"></i><p>لا توجد مطاعم بعد</p></div>' : ''}
        </div>
        <div class="pagination" id="pagination"></div>
      </div>
    </div>
  </div>
</div>

<div class="modal-overlay" id="addEditModal">
  <div class="modal" style="max-width:600px">
    <div class="modal-header">
      <h3><i class="fas fa-plus-circle" id="modalFormIcon"></i><span id="modalFormTitle">إضافة مطعم جديد</span></h3>
      <button class="modal-close" onclick="closeModal('addEditModal')"><i class="fas fa-times"></i></button>
    </div>
    <div class="modal-body">
      <form id="restaurantForm" onsubmit="submitForm(event)">
        <div class="form-grid">
          <div class="form-group">
            <label>اسم المطعم (عربي) *</label>
            <input type="text" id="restNameAr" placeholder="مثال: قصر الشام" maxlength="50" oninput="updateCounter(this,'nameArCounter')" required>
            <div class="char-counter" id="nameArCounter">0 / 50</div>
          </div>
          <div class="form-group">
            <label>اسم المطعم (إنجليزي) *</label>
            <input type="text" id="restName" placeholder="مثال: Qasr Alsham" maxlength="50" oninput="updateCounter(this,'nameCounter')" required>
            <div class="char-counter" id="nameCounter">0 / 50</div>
          </div>
          <div class="form-group">
            <label>اسم المدير</label>
            <input type="text" id="adminName" placeholder="مثال: أحمد محمد" value="مدير النظام">
          </div>
          <div class="form-group" id="adminPinGroup">
            <label>الرقم السري للمدير</label>
            <input type="text" id="adminPin" placeholder="4 أرقام" maxlength="4" pattern="\\d{4}" inputmode="numeric" oninput="validatePin(this)" value="1111">
            <div class="char-counter">4 أرقام مطلوبة</div>
            <div class="pin-strength"><div class="pin-strength-bar medium" id="pinBar"></div></div>
            <div class="error-text" id="pinError">يجب أن يكون الرقم السري 4 أرقام</div>
          </div>
        </div>
        <div style="margin-top:16px;display:flex;gap:8px;justify-content:flex-end">
          <button type="button" class="btn btn-outline" onclick="closeModal('addEditModal')">إلغاء</button>
          <button type="submit" class="btn btn-primary" id="formSubmitBtn"><i class="fas fa-check"></i> حفظ</button>
        </div>
      </form>
    </div>
  </div>
</div>

<div class="modal-overlay" id="detailModal">
  <div class="modal">
    <div class="modal-header">
      <h3><i class="fas fa-info-circle"></i><span id="detailModalTitle">تفاصيل المطعم</span></h3>
      <button class="modal-close" onclick="closeModal('detailModal')"><i class="fas fa-times"></i></button>
    </div>
    <div class="modal-body">
      <div class="tabs">
        <div class="tab active" data-tab="general" onclick="switchTab(this,'general')"><i class="fas fa-info"></i> عام</div>
        <div class="tab" data-tab="users" onclick="switchTab(this,'users')"><i class="fas fa-users"></i> المستخدمين</div>
        <div class="tab" data-tab="links" onclick="switchTab(this,'links')"><i class="fas fa-link"></i> الروابط</div>
        <div class="tab" data-tab="stats" onclick="switchTab(this,'stats')"><i class="fas fa-chart-bar"></i> الإحصائيات</div>
      </div>
      <div id="tabGeneral" class="tab-content active"><div id="detailGeneral"></div></div>
      <div id="tabUsers" class="tab-content"><div id="detailUsers"></div></div>
      <div id="tabLinks" class="tab-content"><div id="detailLinks"></div></div>
      <div id="tabStats" class="tab-content"><div id="detailStats"></div></div>
    </div>
  </div>
</div>

<div class="toast-container" id="toastContainer"></div>

<script>
let allRestaurants = ${JSON.stringify(restaurants)};
let currentPage = 1, pageSize = 10;
let sortColumn = '', sortDir = 'asc';
let editingId = null;

function updateCounter(input, id) {
  document.getElementById(id).textContent = input.value.length + ' / ' + (input.maxLength || 50);
}
function validatePin(input) {
  const val = input.value;
  const bar = document.getElementById('pinBar');
  const group = document.getElementById('adminPinGroup');
  if (val.length === 0) { bar.className = 'pin-strength-bar'; group.classList.remove('invalid'); return; }
  if (/^\\d{4}$/.test(val)) { bar.className = 'pin-strength-bar strong'; group.classList.remove('invalid'); }
  else if (/^\\d{1,3}$/.test(val)) { bar.className = 'pin-strength-bar weak'; group.classList.remove('invalid'); }
  else { bar.className = 'pin-strength-bar weak'; group.classList.add('invalid'); }
}

function filterTable() {
  const q = document.getElementById('searchInput').value.toLowerCase();
  const rows = document.querySelectorAll('#restaurantsBody tr');
  let visible = 0;
  rows.forEach(r => {
    const match = r.dataset.name.toLowerCase().includes(q);
    r.style.display = match ? '' : 'none';
    if (match) visible++;
  });
  renderPagination(visible);
}

function sortByColumn(col) {
  if (sortColumn === col) sortDir = sortDir === 'asc' ? 'desc' : 'asc';
  else { sortColumn = col; sortDir = 'asc'; }
  sortTable();
}
function sortTable() {
  const tbody = document.getElementById('restaurantsBody');
  const rows = Array.from(tbody.querySelectorAll('tr'));
  const col = sortColumn || 'date';
  rows.sort((a, b) => {
    let va, vb;
    if (col === 'name') { va = a.dataset.name; vb = b.dataset.name; }
    else if (col === 'status') { va = a.dataset.status; vb = b.dataset.status; }
    else { va = a.dataset.date; vb = b.dataset.date; }
    return sortDir === 'asc' ? va.localeCompare(vb) : vb.localeCompare(va);
  });
  rows.forEach(r => tbody.appendChild(r));
  document.querySelectorAll('thead th i').forEach(i => i.className = 'fas fa-sort');
  const ths = document.querySelectorAll('thead th');
  const idx = col === 'name' ? 0 : col === 'status' ? 1 : 5;
  if (ths[idx]) ths[idx].querySelector('i').className = 'fas fa-sort-' + (sortDir === 'asc' ? 'up' : 'down');
}

function renderPagination(total) {
  const el = document.getElementById('pagination');
  const pages = Math.ceil(total / pageSize);
  if (pages <= 1) { el.innerHTML = ''; return; }
  let html = '<button onclick="goPage('+(currentPage-1)+')" '+(currentPage<=1?'disabled':'')+'><i class="fas fa-chevron-right"></i></button>';
  for (let i=1; i<=pages; i++) html += '<button onclick="goPage('+i+')" class="'+(i===currentPage?'active':'')+'">'+i+'</button>';
  html += '<button onclick="goPage('+(currentPage+1)+')" '+(currentPage>=pages?'disabled':'')+'><i class="fas fa-chevron-left"></i></button>';
  el.innerHTML = html;
}
function goPage(p) { currentPage = p; filterTable(); }

function showToast(msg, type) {
  const c = document.getElementById('toastContainer');
  const t = document.createElement('div');
  t.className = 'toast ' + (type || 'info');
  const icon = type === 'success' ? 'check-circle' : type === 'error' ? 'exclamation-circle' : 'info-circle';
  t.innerHTML = '<i class="fas fa-'+icon+'"></i> '+msg;
  c.appendChild(t);
  setTimeout(() => { t.style.opacity='0'; t.style.transition='opacity 0.3s'; setTimeout(()=>t.remove(),300); }, 3000);
}

function openAddModal() {
  editingId = null;
  document.getElementById('modalFormIcon').className = 'fas fa-plus-circle';
  document.getElementById('modalFormTitle').textContent = 'إضافة مطعم جديد';
  document.getElementById('formSubmitBtn').innerHTML = '<i class="fas fa-check"></i> إضافة';
  document.getElementById('restaurantForm').reset();
  document.getElementById('adminPin').value = '1111';
  document.getElementById('adminName').value = 'مدير النظام';
  document.getElementById('nameArCounter').textContent = '0 / 50';
  document.getElementById('nameCounter').textContent = '0 / 50';
  validatePin(document.getElementById('adminPin'));
  document.getElementById('addEditModal').classList.add('open');
}

function openEditModal(id) {
  const r = allRestaurants.find(x => x.id === id);
  if (!r) return;
  editingId = id;
  document.getElementById('modalFormIcon').className = 'fas fa-edit';
  document.getElementById('modalFormTitle').textContent = 'تعديل المطعم';
  document.getElementById('formSubmitBtn').innerHTML = '<i class="fas fa-save"></i> حفظ';
  document.getElementById('restNameAr').value = r.nameAr || '';
  document.getElementById('restName').value = r.name;
  document.getElementById('adminName').value = '';
  document.getElementById('adminPinGroup').style.display = 'none';
  document.getElementById('nameArCounter').textContent = (r.nameAr||'').length + ' / 50';
  document.getElementById('nameCounter').textContent = r.name.length + ' / 50';
  document.getElementById('addEditModal').classList.add('open');
}

function closeModal(id) { document.getElementById(id).classList.remove('open'); }

async function submitForm(e) {
  e.preventDefault();
  const name = document.getElementById('restName').value.trim();
  const nameAr = document.getElementById('restNameAr').value.trim();
  if (!name || !nameAr) { showToast('يرجى إدخال اسم المطعم بالعربية والإنجليزية', 'error'); return; }
  const btn = document.getElementById('formSubmitBtn');
  btn.innerHTML = '<span class="loading"></span> جاري الحفظ...';
  btn.disabled = true;
  try {
    if (editingId) {
      const res = await fetch('/api/dev/restaurants/'+editingId, { method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ name, nameAr }) });
      if (!res.ok) throw new Error('فشل التحديث');
      showToast('تم تحديث المطعم بنجاح', 'success');
    } else {
      const adminName = document.getElementById('adminName').value.trim() || 'مدير النظام';
      const adminPin = document.getElementById('adminPin').value.trim();
      if (!/^\\d{4}$/.test(adminPin)) { showToast('الرقم السري يجب أن يكون 4 أرقام', 'error'); btn.innerHTML = '<i class="fas fa-check"></i> إضافة'; btn.disabled = false; return; }
      const res = await fetch('/api/dev/restaurants', { method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ name, nameAr, adminName, adminPin }) });
      if (!res.ok) throw new Error('فشل الإنشاء');
      showToast('تم إنشاء المطعم بنجاح', 'success');
    }
    closeModal('addEditModal');
    setTimeout(() => location.reload(), 1000);
  } catch (err) {
    showToast(err.message, 'error');
    btn.innerHTML = editingId ? '<i class="fas fa-save"></i> حفظ' : '<i class="fas fa-check"></i> إضافة';
    btn.disabled = false;
  }
}

async function toggleStatus(id) {
  const r = allRestaurants.find(x => x.id === id);
  if (!r) return;
  const newStatus = !r.isActive;
  try {
    const res = await fetch('/api/dev/restaurants/'+id, { method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ isActive: newStatus }) });
    if (!res.ok) throw new Error('فشل');
    r.isActive = newStatus;
    const row = document.querySelector('tr[data-id="'+id+'"]');
    if (row) {
      const toggle = row.querySelector('.toggle');
      toggle.classList.toggle('active', newStatus);
      toggle.title = newStatus ? 'إيقاف' : 'تفعيل';
      const badge = row.querySelector('.badge');
      badge.className = 'badge ' + (newStatus ? 'badge-active' : 'badge-inactive');
      badge.textContent = newStatus ? 'نشط' : 'موقف';
    }
    showToast(newStatus ? 'تم تفعيل المطعم' : 'تم إيقاف المطعم', 'success');
  } catch (err) { showToast(err.message, 'error'); }
}

async function deleteRestaurant(id) {
  if (!confirm('⚠️ هل أنت متأكد؟ سيتم حذف جميع بيانات هذا المطعم!')) return;
  if (!confirm('❗ تأكيد نهائي؟ لا يمكن التراجع!')) return;
  try {
    const res = await fetch('/api/dev/restaurants/'+id, { method:'DELETE' });
    if (!res.ok) throw new Error('فشل الحذف');
    showToast('تم حذف المطعم وجميع بياناته', 'success');
    setTimeout(() => location.reload(), 1000);
  } catch (err) { showToast(err.message, 'error'); }
}

let detailData = {};
async function openDetailModal(id) {
  const modal = document.getElementById('detailModal');
  modal.classList.add('open');
  document.getElementById('detailModalTitle').textContent = 'جاري التحميل...';
  document.getElementById('detailGeneral').innerHTML = '<div style="text-align:center;padding:20px"><span class="loading"></span></div>';
  document.getElementById('detailUsers').innerHTML = '';
  document.getElementById('detailLinks').innerHTML = '';
  document.getElementById('detailStats').innerHTML = '';
  try {
    const res = await fetch('/api/dev/restaurants/'+id);
    detailData = await res.json();
    if (!res.ok) throw new Error(detailData.error);
    document.getElementById('detailModalTitle').textContent = detailData.restaurant.name + ' ' + (detailData.restaurant.nameAr||'');
    renderGeneralTab(detailData);
    renderUsersTab(detailData);
    renderLinksTab(detailData);
    renderStatsTab(detailData);
  } catch (err) {
    document.getElementById('detailGeneral').innerHTML = '<div style="text-align:center;padding:20px;color:var(--danger)">❌ '+err.message+'</div>';
  }
}

function renderGeneralTab(data) {
  const r = data.restaurant;
  document.getElementById('detailGeneral').innerHTML = '<div class="info-grid">' +
    '<div class="info-item"><div class="label">الاسم</div><div class="value">'+r.name+' ('+(r.nameAr||'')+')</div></div>' +
    '<div class="info-item"><div class="label">الرابط</div><div class="value code">'+r.slug+'</div></div>' +
    '<div class="info-item"><div class="label">الحالة</div><div class="value"><span class="badge '+(r.isActive?'badge-active':'badge-inactive')+'">'+(r.isActive?'نشط':'غير نشط')+'</span></div></div>' +
    '<div class="info-item"><div class="label">تاريخ الإنشاء</div><div class="value">'+new Date(r.createdAt).toLocaleString('ar-EG')+'</div></div>' +
    '</div>';
}
function renderUsersTab(data) {
  const users = data.restaurant.users || [];
  let html = '<div class="info-grid">';
  users.forEach(u => {
    html += '<div class="user-row"><div class="user-info"><div class="user-avatar">'+u.name.charAt(0)+'</div><div><strong>'+u.name+'</strong><br><small style="color:var(--text2)">'+(u.role==='admin'?'مدير':'كاشير')+'</small></div></div><div><button class="reset-pin-btn" onclick="resetPin(\''+u.id+'\',\''+data.restaurant.id+'\')"><i class="fas fa-key"></i> إعادة PIN</button></div></div>';
  });
  html += '</div>';
  html += '<div class="add-user-form"><input type="text" id="newUserName" placeholder="اسم المستخدم"><input type="text" id="newUserPin" placeholder="PIN (4 أرقام)" maxlength="4"><select id="newUserRole" style="padding:6px 10px;border-radius:4px;border:1px solid var(--border);background:var(--bg3);color:var(--text);font-size:12px;outline:none"><option value="cashier">كاشير</option><option value="admin">مدير</option></select><button class="btn btn-primary btn-sm" onclick="addUser(\''+data.restaurant.id+'\')"><i class="fas fa-plus"></i> إضافة</button></div>';
  document.getElementById('detailUsers').innerHTML = html;
}
function renderLinksTab(data) {
  const r = data.restaurant;
  const base = window.location.origin;
  const links = [
    { name: 'لوحة تحكم المدير', url: base+'/admin/'+r.slug, icon: 'crown' },
    { name: 'نظام الكاشير (POS)', url: base+'/pos/'+r.slug, icon: 'cash-register' },
    { name: 'موقع الطلبات', url: base+'/customer/'+r.slug, icon: 'shopping-cart' },
  ];
  let html = '<div id="linksContainer">';
  links.forEach(l => {
    html += '<div class="link-row"><i class="fas fa-'+l.icon+'" style="color:var(--primary)"></i><strong>'+l.name+':</strong> <code>'+l.url+'</code> <button class="copy-btn" onclick="copyText(\''+l.url+'\')">نسخ</button></div>';
  });
  html += '</div><button class="copy-all-btn" onclick="copyAllLinks()"><i class="fas fa-copy"></i> نسخ جميع الروابط</button>';
  document.getElementById('detailLinks').innerHTML = html;
}
function renderStatsTab(data) {
  const c = data._count || {};
  document.getElementById('detailStats').innerHTML = '<div class="stats-mini">' +
    '<div class="stat-mini-item"><div class="num">'+(c.users||0)+'</div><div class="lbl">المستخدمين</div></div>' +
    '<div class="stat-mini-item"><div class="num">'+(c.orders||0)+'</div><div class="lbl">الطلبات</div></div>' +
    '<div class="stat-mini-item"><div class="num">'+(c.products||0)+'</div><div class="lbl">المنتجات</div></div>' +
    '<div class="stat-mini-item"><div class="num">'+(c.categories||0)+'</div><div class="lbl">التصنيفات</div></div>' +
    '<div class="stat-mini-item"><div class="num">'+(c.customers||0)+'</div><div class="lbl">العملاء</div></div>' +
    '<div class="stat-mini-item"><div class="num">'+(c.areas||0)+'</div><div class="lbl">المناطق</div></div>' +
    '</div>';
}

function switchTab(el, tab) {
  document.querySelectorAll('.tab').forEach(t => t.classList.remove('active'));
  document.querySelectorAll('.tab-content').forEach(t => t.classList.remove('active'));
  el.classList.add('active');
  document.getElementById('tab'+tab.charAt(0).toUpperCase()+tab.slice(1)).classList.add('active');
}

async function resetPin(userId, restaurantId) {
  const newPin = prompt('أدخل الرقم السري الجديد (4 أرقام):');
  if (!newPin || !/^\\d{4}$/.test(newPin)) { showToast('الرجاء إدخال 4 أرقام صحيحة', 'error'); return; }
  try {
    const res = await fetch('/api/dev/restaurants/'+restaurantId+'/users/'+userId+'/pin', { method:'PUT', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ pin: newPin }) });
    if (!res.ok) throw new Error('فشل');
    showToast('تم تغيير الرقم السري بنجاح', 'success');
  } catch (err) { showToast(err.message, 'error'); }
}

async function addUser(restaurantId) {
  const name = document.getElementById('newUserName').value.trim();
  const pin = document.getElementById('newUserPin').value.trim();
  const role = document.getElementById('newUserRole').value;
  if (!name) { showToast('يرجى إدخال اسم المستخدم', 'error'); return; }
  if (!/^\\d{4}$/.test(pin)) { showToast('الرقم السري يجب أن يكون 4 أرقام', 'error'); return; }
  try {
    const res = await fetch('/api/dev/restaurants/'+restaurantId+'/users', { method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({ name, pin, role }) });
    if (!res.ok) throw new Error('فشل');
    showToast('تم إضافة المستخدم بنجاح', 'success');
    openDetailModal(restaurantId);
  } catch (err) { showToast(err.message, 'error'); }
}

function copyText(text) {
  navigator.clipboard.writeText(text).then(() => showToast('تم نسخ الرابط', 'success')).catch(() => showToast('فشل النسخ', 'error'));
}
function copyAllLinks() {
  const texts = Array.from(document.querySelectorAll('#linksContainer code')).map(c => c.textContent);
  navigator.clipboard.writeText(texts.join('\\n')).then(() => showToast('تم نسخ جميع الروابط', 'success')).catch(() => showToast('فشل النسخ', 'error'));
}

function exportCSV() {
  const headers = ['الاسم','الاسم بالعربية','الحالة','المستخدمين','الطلبات','المنتجات','تاريخ الإنشاء'];
  const rows = allRestaurants.map(r => [r.name, r.nameAr||'', r.isActive?'نشط':'موقف', r._count.users, r._count.orders, r._count.products, new Date(r.createdAt).toLocaleDateString('ar-EG')]);
  const csv = [headers.join(','), ...rows.map(r => r.map(c => '"'+String(c).replace(/"/g,'""')+'"').join(','))].join('\\n');
  const blob = new Blob(['\\ufeff'+csv], {type:'text/csv;charset=utf-8'});
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = 'restaurants_'+new Date().toISOString().slice(0,10)+'.csv'; a.click();
  showToast('تم تصدير الملف', 'success');
}

function toggleTheme() {
  document.body.classList.toggle('light');
  localStorage.setItem('theme', document.body.classList.contains('light') ? 'light' : 'dark');
}

(function() {
  if (localStorage.getItem('theme') === 'light') document.body.classList.add('light');
  renderPagination(allRestaurants.length);
  // Update uptime every second
  let up = ${uptime};
  setInterval(() => {
    up++;
    document.getElementById('statUptime').textContent = Math.floor(up/3600)+'h '+Math.floor((up%3600)/60)+'m '+(up%60)+'s';
  }, 1000);
})();
</script>
</body>
</html>`;
}
exports.default = router;
//# sourceMappingURL=root.js.map