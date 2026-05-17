# QuickServe POS — UI/UX Specification

> **Document type:** Reference specification for implementation  
> **Applies to:** `restaurant_system/` (Windows desktop), `shared/lib/` (shared widgets & themes)  
> **App architecture:** Flutter + Provider + Material 3 + Offline-first local DB  
> **Last updated:** 2026-05-13

---

## Table of Contents

1. [Color Systems](#1-color-systems)
2. [Typography](#2-typography)
3. [Spacing & Layout Grid](#3-spacing--layout-grid)
4. [Admin Panel](#4-admin-panel)
5. [POS Cashier Panel](#5-pos-cashier-panel)
6. [Component Library](#6-component-library)
7. [State & Data Flow](#7-state--data-flow)
8. [Responsive Behavior](#8-responsive-behavior)

---

## 1. Color Systems

### 1.1 Admin Panel — Light Mode

| Role | Token | Hex | Usage |
|------|-------|-----|-------|
| **Primary** | `adminPrimary` | `#3B82F6` | Buttons, active nav item, links, focus borders |
| **Primary Dark** | `adminPrimaryDark` | `#2563EB` | Pressed states |
| **Primary Light** | `adminPrimaryLight` | `#60A5FA` | Dark mode primary replacement |
| **Accent** | `adminAccent` | `#8B5CF6` | Secondary CTAs, special highlights |
| **Background** | — | `#F8F9FA` | Scaffold / page background |
| **Surface** | — | `#FFFFFF` | Cards, dialogs, nav rail, app bar |
| **Text Primary** | — | `#000000` | Headings, body text |
| **Text Secondary** | — | `#666666` | Labels, hints, captions |
| **Border** | — | `#E0E0E0` | Dividers, input borders, card outlines |

### 1.2 Admin Panel — Dark Mode

| Role | Token | Hex | Usage |
|------|-------|-----|-------|
| Primary | `adminPrimaryLight` | `#60A5FA` | Replaces adminPrimary |
| Background | — | `#121212` | Scaffold background |
| Surface | — | `#1E1E1E` | App bar, nav rail |
| Surface Card | — | `#2C2C2C` | Cards, dialogs |
| Text Primary | — | `#FFFFFF` | Headings, body |
| Text Secondary | — | `#A0A0A0` | Labels, hints |
| Border | — | `#3A3A3A` | Dividers, inputs |

### 1.3 POS Cashier — Light Mode

| Role | Token | Hex | Usage |
|------|-------|-----|-------|
| **Primary** | `posPrimary` | `#FF6B35` | Add-to-cart, confirm, active tabs, accent buttons |
| **Primary Dark** | `posPrimaryDark` | `#E55A2B` | Pressed states |
| **Primary Light** | `posPrimaryLight` | `#FF8F66` | Hover states, soft highlights |
| **Secondary** | `posSecondary` | `#4A90D9` | Info badges, secondary actions |
| Background | — | `#F8F9FA` | Page background |
| Surface | — | `#FFFFFF` | Panels, cards |
| Text Primary | — | `#000000` | — |
| Text Secondary | — | `#666666` | — |
| Border | — | `#E0E0E0` | — |

### 1.4 POS Cashier — Dark Mode

Same as Admin dark mode but with `posPrimary` kept at `#FF6B35` (accent stays warm).

### 1.5 Order Status Color Map (shared)

| Status | Color | Hex |
|--------|-------|-----|
| `NEW` / `PENDING` | Orange | `#FF9800` |
| `ACCEPTED` | Blue | `#3B82F6` |
| `PREPARING` | Purple | `#8B5CF6` |
| `READY` | Teal | `#14B8A6` |
| `COMPLETED` | Green | `#22C55E` |
| `CANCELLED` | Red | `#EF4444` |
| `DELIVERY_WITH_DRIVER` | Amber | `#F59E0B` |

### 1.6 Payment & Source Badges

| Badge | Color | Hex |
|-------|-------|-----|
| Paid | Green | `#4CAF50` |
| Unpaid | Orange | `#FF9800` |
| Source: POS | Green | `#4CAF50` |
| Source: WEB | Purple | `#8B5CF6` |

### 1.7 Semantic Colors

| Token | Hex | Usage |
|-------|-----|-------|
| Success | `#4CAF50` | Active status, completed |
| Warning | `#FF9800` | Pending states, alerts |
| Error | `#F44336` | Cancelled, validation |
| Info | `#3B82F6` | Informational badges |

---

## 2. Typography

**Font stack:** Cairo (Arabic), Inter/system (English fallback).  
**Text direction:** Right-to-left (Arabic-first). All layouts use `Directionality.rtl` or `TextDirection.rtl`.  
**Time zone:** Cairo (`UTC+2`) for all displayed timestamps.

### 2.1 Text Styles

| Style | Size | Weight | Line Ht | Letter-spacing | Usage |
|-------|------|--------|---------|----------------|-------|
| `displayLarge` | 28px | Bold 700 | 1.2 | -0.5 | Dashboard stat numbers |
| `displayMedium` | 24px | Bold 700 | 1.2 | -0.25 | Screen titles |
| `headlineLarge` | 22px | SemiBold 600 | 1.3 | 0 | Section headers |
| `headlineMedium` | 20px | SemiBold 600 | 1.3 | 0 | Card group titles |
| `titleLarge` | 18px | SemiBold 600 | 1.4 | 0 | Card titles, dialog titles |
| `titleMedium` | 16px | Medium 500 | 1.4 | 0 | List item titles |
| `bodyLarge` | 16px | Regular 400 | 1.5 | 0 | Primary body text |
| `bodyMedium` | 14px | Regular 400 | 1.5 | 0 | Table cells, secondary text |
| `bodySmall` | 12px | Regular 400 | 1.5 | 0 | Labels, timestamps, hints |
| `labelLarge` | 14px | Medium 500 | 1.2 | 0.5 | Buttons, tab labels |
| Caption | 11px | Regular 400 | 1.4 | 0 | Badge text, footnotes |

---

## 3. Spacing & Layout Grid

### 3.1 Spacing Scale (8px base)

| Token | Value | Usage |
|-------|-------|-------|
| `inset-xs` | 4px | Icon padding inside badges |
| `inset-sm` | 8px | Tight spacing between related elements |
| `inset-md` | 16px | Standard spacing, card padding |
| `inset-lg` | 24px | Page margins, section vertical gaps |
| `inset-xl` | 32px | Heading-below spacing, modal padding |
| `inset-2xl` | 48px | Large section separators |
| `inset-3xl` | 64px | Page top/bottom padding |

### 3.2 Border Radius

| Element | Admin | POS |
|---------|-------|-----|
| Cards | 12px | 16px |
| Buttons | 10px | 12px |
| Input fields | 10px | 12px |
| Chips | 20px | 20px |
| Dialogs | 16px (default) | 16px (default) |
| Badges | 6px | 6px |

### 3.3 Elevation

| Level | Offset | Blur | Opacity | Usage |
|-------|--------|------|---------|-------|
| 0 | — | — | — | Default surface |
| 1 | `(0, 1)` | 2px | 8% black | Admin cards |
| 2 | `(0, 2)` | 4px | 10% black | POS cards, dialogs |
| 3 | `(0, 4)` | 8px | 12% black | Dropdowns, popups |
| 4 | `(0, 8)` | 16px | 15% black | Modals, bottom sheets |

### 3.4 Layout Constraints

- Admin minimum window: **1024×768**
- POS minimum window: **1024×768**
- Content fills available space (no scrolling at page level)
- Individual panels scroll independently

---

## 4. Admin Panel

### 4.1 Overall Layout

```
┌──────────────────────────────────────────────────────────────────────┐
│  APP BAR (56px)                                                       │
│  [Logo] Restaurant Name         [🌓 Theme] [Admin Name] [🚪 Logout] │
├────────┬─────────────────────────────────────────────────────────────┤
│  NAV   │                                                             │
│  RAIL  │         MAIN CONTENT AREA                                   │
│  (72px)│                                                             │
│        │         (Dashboard / Products / Orders / etc.)              │
└────────┴─────────────────────────────────────────────────────────────┘
```

**Window requirements:** Minimum 1024×768. No window resize below minimum. App bar 56px fixed height. Navigation rail 72px fixed width. Content fills remaining space.

### 4.2 Navigation Rail

**Dimensions:** 72px fixed width, full height. No labels visible (icon-only).

**Menu items (11 items, in order):**

| # | Icon | Arabic Label | Widget | Default? |
|---|------|-------------|--------|----------|
| 0 | `dashboard` | الرئيسية | `DashboardScreen` | ✅ Yes |
| 1 | `receipt_long` | الطلبات | `OrdersScreen` | |
| 2 | `restaurant_menu` | المنتجات | `ProductsScreen` | |
| 3 | `category` | التصنيفات | `CategoriesScreen` | |
| 4 | `add_box` | إضافات عامة | `GlobalExtrasScreen` | |
| 5 | `people` | المستخدمين | `UsersScreen` | |
| 6 | `map` | المناطق | `AreasScreen` | |
| 7 | `person` | العملاء | `CustomersScreen` | |
| 8 | `bar_chart` | التقارير | `ReportsScreen` | |
| 9 | `delivery_dining` | السائقين | `DriversScreen` | |
| 10 | `settings` | الإعدادات | `SettingsScreen` | |

**Interactions:**
- **Selected:** Icon colored `adminPrimary` (`#3B82F6`) on subtle tinted background (primary at 10% opacity)
- **Hover:** Background becomes primary at 10% opacity
- **Click:** Switches `_selectedIndex`, content area rebuilds with corresponding screen widget
- **State:** Single-select, persists until user clicks another item

### 4.3 Dashboard Screen

**File:** `admin/dashboard_screen.dart` (StatelessWidget)

**Layout structure:**

```
┌──────────────────────────────────────────────────────────────────┐
│  لوحة التحكم (headlineLarge)                                     │
│                                                                   │
│  ┌──────────────┐  ┌──────────────┐                               │
│  │  📊 طلبات    │  │  💰 إيرادات  │                               │
│  │    اليوم     │  │   اليوم      │                               │
│  │    45        │  │  12,450 ج.م  │                               │
│  └──────────────┘  └──────────────┘                               │
│                                                                   │
│  ┌──────────────┐  ┌──────────────┐                               │
│  │  ⏳ بانتظار  │  │  🍕 المنتجات │                               │
│  │   القبول     │  │              │                               │
│  │     8        │  │     156      │                               │
│  └──────────────┘  └──────────────┘                               │
│                                                                   │
│  آخر الطلبات (titleLarge)                                         │
│  ┌──────────────────────────────────────────────────────────┐    │
│  │ 🧾 #1234  أحمد محمد - توصيل        150 ج.م  🟢 مكتمل    │    │
│  ├──────────────────────────────────────────────────────────┤    │
│  │ 🧾 #1233  سارة علي - استلام         95 ج.م  🟠 جاهز     │    │
│  └──────────────────────────────────────────────────────────┘    │
└──────────────────────────────────────────────────────────────────┘
```

**Stat Cards (2×2 grid):**
- Background: `surface` (white), 12px radius, elevation 1
- Leading: 32px icon in colored container (12px padding, 12px radius)
- Title: `bodySmall` (`#666666`)
- Value: `displayLarge` bold
- Margin between cards: 16px horizontal, 16px vertical

**Recent Orders List:**
- Max 10 most recent `todayOrders`
- Each row: Card with 8px bottom margin
- Leading: `CircleAvatar` with status color at 10% alpha
- Title: `#orderNumber` bold
- Subtitle: `customerName - typeLabel`
- Trailing: `total` in primary color bold

**Data flow:**
- `OrdersProvider.todayOrders` → filtered for today's date by provider
- `OrdersProvider.todayRevenue` → calculated by provider
- `ProductsProvider.products.length` → total count

**Pull-to-refresh:** `RefreshIndicator` wrapping `ListView`, calls `ordersProvider.loadOrders()` + `productsProvider.loadData(forceApi: true)`.

**Empty state:** "لا توجد طلبات اليوم" in `textSecondary` when no orders today.

### 4.4 Products Screen

**File:** `admin/products_screen.dart`

**Layout:**

```
┌──────────────────────────────────────────────────────────────────┐
│  المنتجات (headlineMedium)            [+ إضافة منتج] (button)    │
│                                                                   │
│  [🔍 بحث...]  [▾ القسم: الكل]  [📥 تصدير]                       │
│                                                                   │
│  📁 بيتزا (Pizza) — 15 منتج          [△]                         │
│  ┌───┬────────────────────┬──────┬──────┬──────────┐             │
│  │ # │ المنتج             │ السعر│ حالة │ إجراءات  │             │
│  ├───┼────────────────────┼──────┼──────┼──────────┤             │
│  │ 1 │ بيتزا مارجريتا    │ 65-100│ 🟢   │ ✏️ 🗑️  │             │
│  │ 2 │ بيتزا بالخضار     │ 70-105│ 🔴   │ ✏️ 🗑️  │             │
│  └───┴────────────────────┴──────┴──────┴──────────┘             │
│                                                                   │
│  📁 مقبلات (Appetizers) — 8 منتج         [▽]                     │
│  ...                                                              │
└──────────────────────────────────────────────────────────────────┘
```

**Toolbar components:**
- **Search field:** `TextField` with search icon, filters products by name (Arabic or English)
- **Category filter:** `DropdownButtonFormField` with "All" + each category name
- **Export button:** `OutlinedButton` with download icon (placeholder for future CSV export)
- **Add product:** `ElevatedButton` with `+` icon → opens Product Form Dialog

**Category accordion groups:**
- Header row: folder icon + Arabic name + "(English)" + product count badge
- Expand/collapse chevron (initially all expanded)
- Animated cross-fade on toggle

**Product table (per category):**
- **#** — auto-increment within group
- **Product name** — emoji + Arabic name (bold), English name below (bodySmall, gray)
- **Price** — range "min-max" for multiple sizes, single value for fixed
- **Status** — green "نشط" or red "غير نشط" chip
- **Actions** — Edit (`✏️`), Delete (`🗑️`), Duplicate (`📋`) icon buttons

**Product Form Dialog:**
- Full-screen on narrow windows, centered modal (max-width 700px) on wider
- **Create mode:** empty fields | **Edit mode:** pre-filled from existing product
- **Fields:** Arabic name (required), English name, category dropdown (required), type (fixed price / by weight), description (multiline)
- **Sizes sub-table:** inline editable rows with size name, price, SKU, prep time. At least one required. "Add size" button adds row.
- **Extras sub-table:** inline editable rows with name, price
- **Status toggles:** Active checkbox, Available checkbox
- **Image:** file picker button (future: camera support)
- **Buttons:** "إلغاء" (close), "💾 حفظ التغييرات" (save)

**Validation:**
- Arabic name: min 2 characters, required
- Category: required (must select one)
- Sizes: at least one, each with price > 0
- On save: calls `ProductsProvider.addProduct()` or `.editProduct()`

### 4.5 Categories Screen

**File:** `admin/categories_screen.dart`

**Layout:** Simple list of category cards.
- Each card: icon/emoji + Arabic name + English name + order index + product count + active toggle switch + edit/delete actions
- "Add category" button at top

**Category form dialog:**
- Arabic name (required), English name (optional)
- Order index (number, determines display order)
- Active toggle

**Delete confirmation:** Alert dialog with "هل أنت متأكد من حذف التصنيف؟" warning about lost category association.

### 4.6 Global Extras Screen

**File:** `admin/global_extras_screen.dart`

Table listing all add-ons shared across products:
- Name (Arabic), Price, Active toggle, Actions (edit/delete)
- Add new extra button

### 4.7 Orders Screen

**File:** `admin/orders_screen.dart`

```
┌──────────────────────────────────────────────────────────────────┐
│  الطلبات (headlineMedium)                 [📥 تصدير]              │
│                                                                   │
│  [🔍 بحث...]  [▾ الحالة: الكل]  [▾ المصدر: الكل]  [📅 تاريخ]   │
│                                                                   │
│  ┌────┬────────────┬──────────┬──────┬──────┬────────┬──────────┐│
│  │ #  │ العميل     │ الوقت    │النوع │المبلغ│ الحالة │ المصدر   ││
│  ├────┼────────────┼──────────┼──────┼──────┼────────┼──────────┤│
│  │1234│ أحمد محمد  │ 10:30    │توصيل │150ج.م│ مكتمل  │ 🖥️     ││
│  │1235│ سارة علي   │ 10:15    │صالة  │95ج.م │ مقبول  │ 🌐      ││
│  └────┴────────────┴──────────┴──────┴──────┴────────┴──────────┘│
│                                            [الصفحة 1 من 15 ▸▸]  │
└──────────────────────────────────────────────────────────────────┘
```

**Filters:**
- **Search:** by order number, customer name, or phone (partial match)
- **Status dropdown:** ALL / PENDING / ACCEPTED / PREPARING / READY / COMPLETED / CANCELLED
- **Source dropdown:** ALL / POS / WEB
- **Date range:** Optional date picker (future in setState)

**Table:**
- Columns: Order #, Customer (name + phone below), Time (Cairo HH:mm), Type, Total, Status (colored chip), Source (POS/WEB icon)
- Row click → Order Detail Dialog

**Order Detail Dialog:**
```
┌──────────────────────────────────────────────────────────────────┐
│  تفاصيل الطلب #1234                                    [✕]      │
├──────────────────────────────────────────────────────────────────┤
│  العميل:    أحمد محمد                                            │
│  الهاتف:    01012345678                                          │
│  العنوان:   المعادي، شارع النيل، عمارة 5                        │
│  النوع:     توصيل          المصدر:  كاشير                       │
│  التاريخ:   2026-05-13 10:30                                     │
│                                                                   │
│  المنتجات:                                                        │
│  2x 🍕 بيتزا مارجريتا (وسط) + جبنة إضافية    = 190 ج.م          │
│  1x 🥤 كولا (زجاجة)                             = 15 ج.م          │
│  ──────────────────────────────────────────────────────────────   │
│  المجموع: 205 ج.م                                                 │
│  الحالة: 🟢 مكتمل    💳 مدفوع (كاش)                              │
│                                                                   │
│              [إغلاق]                    [🖨️ طباعة الفاتورة]      │
└──────────────────────────────────────────────────────────────────┘
```

**Status management buttons (admin):**
- Sequential status advancement: PENDING → ACCEPTED → PREPARING → READY → COMPLETED
- Cancellation allowed from any status (with reason dialog)
- Each status change: `OrdersProvider.updateOrderStatus()` — local-first optimistic update

### 4.8 Drivers Screen

**Table columns:** Name, Phone, Vehicle, Status (متاح/مشغول color badge), Area assignment, Today's deliveries count, Actions (edit/delete)

**Status logic:** Green "🟢 متاح" when no active delivery. Red "🔴 مشغول" when assigned to `DELIVERY_WITH_DRIVER` order.

**Add/Edit Driver Dialog:**
- Name (Arabic, required), Phone (11 digits, required)
- Vehicle type dropdown: Motorcycle / Car / Bicycle
- Vehicle plate number (optional)
- Assigned areas: multi-select checkboxes from Areas list
- Active toggle

### 4.9 Users Screen

**Table columns:** Name, Username, Role badge color-coded, PIN (masked), Active toggle, Last sync timestamp, Actions (edit/delete)

**Roles:**
- **ADMIN** — full system access
- **MANAGER** — all except user management
- **CASHIER** — POS only

**Add/Edit User Dialog:**
- Name (Arabic, required), Username (English, required)
- PIN (4-6 digits, required for cashier login)
- Role dropdown
- Active toggle

**Security note:** PIN stored plaintext in local DB (offline auth requirement). Server stores hashed version.

### 4.10 Areas Screen

**Table columns:** Name (Arabic), Name (English), Delivery fee, Active toggle, Actions

**Purpose:** Define delivery coverage zones with per-zone delivery fees.

### 4.11 Customers Screen

**Table columns:** Name, Phone, Total orders count, Total spent, Last order date, Actions (view detail)

**Search:** By name or phone number.

**Customer Detail Dialog:**
- Info section: name, phone, saved addresses
- Recent orders list (last 10)
- Stats: total orders, total spent, average order value

**Auto-creation:** Customers auto-created on first POS order entry via phone number.

### 4.12 Reports Screen

```
┌──────────────────────────────────────────────────────────────────┐
│  التقارير (headlineMedium)                                       │
│  📅 [من: ________]  [إلى: ________]  [🔄 تحديث]                  │
│                                                                   │
│  ┌──────────────┐ ┌──────────────┐ ┌──────────────┐             │
│  │ إجمالي       │ │ عدد الطلبات  │ │ متوسط الطلب  │             │
│  │ المبيعات     │ │              │ │              │             │
│  │ 45,200 ج.م   │ │   1,234      │ │   36 ج.م     │             │
│  └──────────────┘ └──────────────┘ └──────────────┘             │
│                                                                   │
│  ┌──────────────────────────────────────────────────────┐        │
│  │ المبيعات حسب اليوم (bar chart using containers)      │        │
│  │ ██ ████ ██ █████                                     │        │
│  └──────────────────────────────────────────────────────┘        │
│                                                                   │
│  ┌──────────────────────┐ ┌──────────────────────────────────┐   │
│  │ المبيعات حسب القسم   │ │ أفضل 10 منتجات                   │   │
│  │ Pizza  45%           │ │ 1. بيتزا مارجريتا  1,200        │   │
│  │ Drinks 25%           │ │ 2. شاورما          980          │   │
│  │ Sides  15%           │ │ 3. كولا            450          │   │
│  └──────────────────────┘ └──────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────┘
```

**Filter bar:** Date range picker (start/end date fields), default to current month. "Refresh" button to reload.

**Sections (4):**
1. Summary stat cards (total sales, order count, avg order value)
2. Sales by day chart (simple container-based bars, proportional heights)
3. Sales by category (simple bar/percentage representation)
4. Top-selling products (ranked list with counts)

### 4.13 Settings Screen

**Sections:**
1. **Restaurant info** — Name (Arabic/English), Slug (read-only after setup), Logo upload
2. **Order settings** — Auto-accept web orders toggle, default order type, pending timeout (minutes)
3. **Print settings** — Default printer, auto-print kitchen toggle, receipt footer text
4. **Theme** — 🌓 Light/Dark toggle button

**Persistence:** Local via `SharedPreferences`, server via API save on change.

---

## 5. POS Cashier Panel

### 5.1 Overall 3-Column Layout

```
┌──────────────────────────────────────────────────────────────────────────────────────┐
│  APP BAR (48px)                                                                       │
│  [👤 Cashier Name] [Restaurant Name]     [🌐 Web] [📋 All] [💰 Unpaid] [🌓] [🚪]  │
├──────────────────────┬──────────────────────────────┬───────────────────────────────┤
│                      │                              │                                │
│  WEB ORDERS PANEL    │      MENU PANEL              │      CART PANEL               │
│                      │                              │                                │
│  ┌────────────────┐  │  ┌─────────────┬─────────┐  │  ┌────────────────────────┐   │
│  │ 🌐 متصل        │  │  │ 🔍 Search   │ [🔄]   │  │  | Order Type:           │   │
│  │ 🚚 توصيل (3)   │  │  ├─────────────┴─────────┤  │  | [📦] [👤] [🪑]        │   │
│  │ 🍔 استلام (1)  │  │  │                       │  │  ├────────────────────────┤   │
│  │                │  │  │ [🍕] [🥤] [🍟] [🥗]  │  │  | 📞 Phone: [________]  │   │
│  │ New order card │  │  │ ┌─────┐ ┌─────┐      │  │  | 👤 Name:  [________]  │   │
│  │ (pending)      │  │  │ | 85  | | 15  |      │  │  | 🗺️ Area:  [▾ _____]  │   │
│  │ [✅] [❌]      │  │  │ └─────┘ └─────┘      │  │  | 📍 Address: [______]  │   │
│  │                │  │  │ ┌─────┐ ┌─────┐      │  │  ├────────────────────────┤   │
│  │ ⏳ Order 123   │  │  │ | 25  | | 10  |      │  │  | 🛒 Cart items          │   │
│  │ (preparing)    │  │  │ └─────┘ └─────┘      │  │  | 2x 🍕 Pizza = 170     │   │
│  └────────────────┘  │  │                       │  │  | 1x 🥤 Cola = 15      │   │
│                       │  │ ...more products      │  │  ├────────────────────────┤   │
│  Column 1 ~25%       │  Column 2 ~50%           │  │  | Subtotal: 185        │   │
│  (256px min)         │  (expands when           │  │  | Delivery: 15         │   │
│                       │   col 1 hidden)          │  │  | Total: 200 ج.م      │   │
│                       │                          │  │  ├────────────────────────┤   │
│                       │                          │  │  | [✅ Confirm (F12)]   │   │
│                       │                          │  │  └────────────────────────┘   │
│                       │                          │  Column 3 ~25% (280px min)      │
└───────────────────────┴──────────────────────────┴──────────────────────────────────┘
│                                                                                       │
│  [F2: New]  [F4: Search]  [F9: Refresh]  [F11: Unpaid]  [F12: Confirm]              │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

**Layout engine:** `Row` with 3 children. No page-level scroll. Each panel scrolls independently.
- Column 1: `WebOrdersPanel` — flex 2, min 256px
- Column 2: `MenuPanel` — flex 4 (primary workspace)
- Column 3: `CartPanel` — flex 2, min 280px

**Keyboard shortcuts (displayed in bottom bar):**

| Key | Action |
|-----|--------|
| F2 | New order (clear cart) |
| F4 | Focus search field in Menu Panel |
| F9 | Refresh all panels from server |
| F11 | Open unpaid orders screen |
| F12 | Confirm order and print |

### 5.2 App Bar

**Height:** 48px (compact to maximize content area).

**Left section:** `👤 {cashier name}` + role badge, restaurant name.

**Right section icons (in order):**

| Icon | Action | Badge |
|------|--------|-------|
| 🌐 | Toggle web orders panel visibility | Pending web order count |
| 📋 | Open All Orders full-screen | — |
| 💰 | Open Unpaid Orders full-screen | Unpaid order count |
| 🌓 | Toggle dark/light theme | — |
| 🚪 | Logout (with confirmation) | — |

**Web orders toggle:** Shows/hides Column 1. When hidden, Column 2 expands. State stored in `PosProvider.showWebOrdersPanel`.

### 5.3 Web Orders Panel (Column 1)

**File:** `pos/web_orders_panel.dart`  
**Data source:** `RestaurantApiService.getPendingWebOrders()` (3s polling) + `SocketService` real-time events

**Header:** Connection status dot (🟢 متصل / 🔴 غير متصل) + "طلبات ويب" title + refresh button.

**Tabs:** توصيل (Delivery) / استلام (Pickup) — each with pending count badge. Filters displayed orders.

**Order Card design:**

```
┌──────────────────────────────────────────────────────────┐
│  #124                    منذ 3 دقائق          🌐         │
├──────────────────────────────────────────────────────────┤
│  👤 أحمد محمد                                            │
│  📞 01012345678                                           │
│  📍 المعادي، شارع النيل (delivery only)                  │
│                                                          │
│  2x 🍕 بيتزا مارجريتا (وسط)                             │
│  1x 🥤 كولا (زجاجة)                                     │
│                                                          │
│  💰 الإجمالي: 175 ج.م                                    │
│                                                          │
│              [❌ رفض]    [✅ قبول]                        │
└──────────────────────────────────────────────────────────┘
```

**Card states and visual treatment:**

| State | Background | Actions | Duration |
|-------|-----------|---------|----------|
| `NEW` | Pale yellow (#FFF9E6) | ✅ قبول + ❌ رفض | Until action |
| `ACCEPTED` | Pale green (#F0FFF4) | None (auto-print) | 3s then remove |
| `PREPARING` | Pale purple (#F5F3FF) | None | Until next status |
| `READY` | Pale teal (#F0FDFA) | None | Until completion |

**Interactions:**
- ✅ **قبول** → `RestaurantApiService.acceptWebOrder()` → auto-print kitchen receipt → card shows "ACCEPTED" → auto-removes after 3s
- ❌ **رفض** → confirmation dialog → `RestaurantApiService.rejectWebOrder(id, reason)` → card removes immediately

**Empty state:** "لا توجد طلبات ويب معلقة" with globe illustration.

**Socket events:** Real-time insert/update/delete via SocketService handlers (onNewOrder, onOrderAccepted, onOrderRejected, onOrderCancelled, onOrderExpired).

### 5.4 Menu Panel (Column 2)

**Data source:** `ProductsProvider` (local-first with background server sync)

**Search bar:** `TextField` with search icon, clear button, and manual refresh button. Filters product grid live via `onChanged`.

**Category tabs:** Horizontal scrollable row. Each tab: emoji + category name. Active tab: underline + bold in primary color. Selection filters the product grid.

**Product Grid:** 2 columns (≥1200px window width) or 1 column (<1200px).

**Product Card:**

```
┌──────────────────────────┐
│                          │
│         🍕               │
│                          │
│    بيتزا مارجريتا       │
│    Pizza Margherita     │
│                          │
│    من 65 ج.م            │
│                          │
│     [➕ إضافة]          │
│                          │
└──────────────────────────┘
```

- Emoji/image centered at top (60px height)
- Arabic name (bold, 14px)
- English name (bodySmall, gray)
- Price info: "من X ج.م" for multiple sizes, "X ج.م" for single
- "➕ إضافة" button → opens Product Modal

**Product click → Product Modal:**

```
┌──────────────────────────────────────────────────────────────────┐
│                    بيتزا مارجريتا                       [✕]      │
├──────────────────────────────────────────────────────────────────┤
│  🍕                                                              │
│  وصف المنتج: بيتزا كلاسيكية بجبنة الموزاريلا والريحان            │
│                                                                   │
│  اختر المقاس:                                                     │
│  ○ صغير (65 ج.م)   ● وسط (85 ج.م)   ○ كبير (100 ج.م)           │
│                                                                   │
│  الإضافات:                                                        │
│  ☐ جبنة إضافية              +15 ج.م                              │
│  ☑ زيتون                    +10 ج.م                              │
│                                                                   │
│  ملاحظات: [______________________________]                       │
│                                                                   │
│  ┌────────────┐           ┌────────────────────┐                  │
│  │ [-]  2 [+] │           │ الإجمالي: 230 ج.م │                  │
│  └────────────┘           └────────────────────┘                  │
│                                                                   │
│  ┌────────────────────────────────────────────────────────┐      │
│  │              ➕  أضف إلى السلة                          │      │
│  └────────────────────────────────────────────────────────┘      │
└──────────────────────────────────────────────────────────────────┘
```

**Modal behavior:**
- Opens as dialog overlay
- Size selection: radio buttons, first size pre-selected
- Quantity stepper: `[-] [count] [+]`, min 1, max 99
- Total price updates reactively on size/extras/quantity change
- Notes text field (optional)
- "أضف إلى السلة" → `CartProvider.addItem()` → close modal

**Empty state:** "لا توجد منتجات" when search/filter returns nothing.

**Loading state:** Shimmer skeleton cards (animated gray placeholders).

### 5.5 Cart Panel (Column 3)

**Data source:** `CartProvider` (local state only)

**Order type selector:** Segmented row with 3 choices:
- `📦 توصيل` (Delivery) — shows phone + name + area + address fields
- `👤 استلام` (Pickup) — shows name + phone (optional) fields
- `🪑 صالة` (Dine-In) — shows table number + name (optional) fields

**Customer section (dynamic per order type):**

*Delivery mode (required fields marked):*
```
📞 رقم الهاتف: [____]*    — 11 digits, auto-lookup customer
👤 الاسم:      [____]*    — auto-filled from phone lookup
🗺️ المنطقة:    [▾ ____]* — dropdown from Areas list
📍 العنوان:    [____]*    — free text
🏢 مبنى: [ ] 🪜 دور: [ ] 🚪 شقة: [ ] — optional
```

*Pickup mode:*
```
👤 اسم العميل:  [____]    — required
📞 رقم الهاتف:  [____]    — optional
```

*Dine-In mode:*
```
🪑 رقم التربيزة: [____]   — required, numeric only
👤 اسم العميل:   [____]   — optional
```

**Phone auto-lookup:** When 10+ digits typed → debounce 300ms → query `OfflineDatabaseService` for customer → if found, auto-fill name+address; if not, show "عميل جديد" chip.

**Cart items list:**
```
┌──────────────────────────────────────────────────────────────┐
│  🍕 بيتزا مارجريتا (كبير)                                  │
│     + جبنة إضافية, + زيتون                                 │
│  ┌────────┐                       ┌────────┐     🗑️       │
│  │ [-] 2 [+]│                      │ 170 ج.م│               │
│  └────────┘                       └────────┘               │
├──────────────────────────────────────────────────────────────┤
│  🥤 كولا (زجاجة)                                           │
│  ┌────────┐                       ┌────────┐     🗑️       │
│  │ [-] 1 [+]│                      │ 15 ج.م │               │
│  └────────┘                       └────────┘               │
└──────────────────────────────────────────────────────────────┘
```

Each row:
- Product name + size (bold)
- Extras subtext (bodySmall, gray)
- Quantity stepper (same component as modal)
- Line total (right-aligned, primary color bold)
- Delete icon button (trash)

**Totals section:**
```
┌──────────────────────────────────────────────────────────────┐
│  المجموع الفرعي:                         185 ج.م            │
│  رسوم التوصيل:                            15 ج.م            │
│  ──────────────────────────────────────────────────────────  │
│  الإجمالي:                               200 ج.م            │
└──────────────────────────────────────────────────────────────┘
```
- Delivery fee: only when order type is `DELIVERY`, value from selected Area's `delivery_fee`

**Confirm button:**
```
┌──────────────────────────────────────────────────────────────┐
│              ✅  تأكيد وطباعة (F12)                          │
└──────────────────────────────────────────────────────────────┘
```
- Full width, 48px height, primary color
- Disabled when: cart empty, delivery missing required fields, dine-in missing table number
- On click:
  1. Save order to local DB (`OfflineDatabaseService.saveOrder`)
  2. Insert into `OrdersProvider._orders`
  3. Fire-and-forget server sync (`RestaurantApiService.createOrder`)
  4. Auto-print kitchen receipt + customer invoice
  5. Clear cart → show snackbar "✅ تم تأكيد الطلب #1234"

**Empty cart state:** "🛒 سلة المشتريات فارغة" centered with helper text "اختر المنتجات من القائمة".

### 5.6 All Orders Screen

**File:** `pos/all_orders_screen.dart`  
**Access:** Click 📋 icon in AppBar

```
┌──────────────────────────────────────────────────────────────────┐
│  📋 جميع الطلبات                                      [✕]      │
├──────────────────────────────────────────────────────────────────┤
│  [🔍 بحث...]  [🖥️ الكل]  [🖥️ كاشير]  [🌐 ويب]                 │
├──────────────────────────────────────────────────────────────────┤
│  ┌───┬────────────┬──────────┬──────┬───────┬───────┬────────┐ │
│  │ # │ العميل     │ الوقت    │النوع │المبلغ │ الحالة│إجراءات │ │
│  ├───┼────────────┼──────────┼──────┼───────┼───────┼────────┤ │
│  │124│ أحمد محمد  │ 10:30    │توصيل │150ج.م │ مكتمل │ 🖨️ 📝 │ │
│  │123│ سارة علي   │ 10:15    │صالة  │95ج.م  │ جاهز  │ 🖨️ 📝 │ │
│  └───┴────────────┴──────────┴──────┴───────┴───────┴────────┘ │
└──────────────────────────────────────────────────────────────────┘
```

**Data flow:** Local-first (`OfflineDatabaseService.getAllOrders`) then background server sync (`RestaurantApiService.getOrders`). See Section 7.

**Search:** By order number, customer name, or phone via `TextField.onChanged`.

**Filters:** Source chips: ALL / POS / WEB. ChoiceChip row with horizontal scroll.

**Row expand:** Click row → inline expandable detail section showing:
- Full customer info, order items with quantities, totals
- Payment status (مدفوع/غير مدفوع) badge
- Source badge (POS/WEB)

**Row actions:**
- 🖨️ Print → dropdown: kitchen receipt / invoice / delivery receipt
- 📝 Edit → `EditOrderDialog` (only when `_canEdit(order)` is true — not COMPLETED or CANCELLED)

### 5.7 Unpaid Orders Screen

**File:** `pos/unpaid_orders_screen.dart`  
**Access:** Click 💰 icon in AppBar

```
┌──────────────────────────────────────────────────────────────────┐
│  💰 الطلبات غير المدفوعة                              [✕]      │
├──────────────────────────────────────────────────────────────────┤
│  [🪑 صالة (3)]  [🚚 توصيل (2)]  [🍔 استلام (1)]               │
├──────────────────────────────────────────────────────────────────┤
│                                                                   │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │ 🪑 #1234  |  تربيزة 5  |  منذ 25 دقيقة                  │   │
│  │ 2x شاورما, 1x كولا                                     │   │
│  │ الإجمالي: 175 ج.م  |  مدفعوش                            │   │
│  │ [🖨️ طباعة]  [💰 تم الدفع]                              │   │
│  └──────────────────────────────────────────────────────────┘   │
│                                                                   │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │ 🚚 #1235  |  أحمد محمد  |  المعادي                      │   │
│  │ 3x بيتزا, 2x مشروبات                                    │   │
│  │ الإجمالي: 320 ج.م  |  السواق: -                          │   │
│  │ [🛵 تعيين سواق]                                          │   │
│  └──────────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────┘
```

**Tabs:** Dine-in / Delivery / Pickup with count badges. `TabBar` with `TabBarView`.

**Data source:** `RestaurantApiService.getUnpaidOrders()` — polls every 5 seconds.

**Card actions:**
- **Dine-in:** "💰 تم الدفع" → payment method dialog (cash/card) → mark paid → local save + server sync
- **Delivery:** "🛵 تعيين سواق" → driver selection dialog → assign driver → server sync
- **All:** "🖨️ طباعة" → re-print invoice

**Badge sync:** Updates `PosProvider.unpaidOrderCount` → AppBar badge reflects changes.

### 5.8 Web Orders Full Screen

No separate screen. WebOrdersPanel (Column 1) is toggled via the 🌐 icon in AppBar. When hidden, Menu Panel (Column 2) expands to fill the gap.

---

## 6. Component Library

### 6.1 Shared Components (inline, no dedicated widget files)

| Component | Description | Props |
|-----------|-------------|-------|
| `StatusBadge` | Colored chip for order status | `status: String`, `small: bool` |
| `OrderTypeBadge` | Chip with type icon + label | `type: String` (DELIVERY/PICKUP/DINE_IN) |
| `SourceBadge` | Chip with POS/WEB label + icon | `source: String` |
| `PriceDisplay` | Formatted price with ج.م suffix | `amount: double`, `style: TextStyle?` |
| `QuantityStepper` | [-] [count] [+] row | `value: int`, `min: int`, `max: int`, `onChanged` |
| `SearchField` | TextField with search icon + clear | `controller`, `onChanged`, `hint: String` |
| `EmptyState` | Icon + message + optional action button | `icon: IconData`, `message: String`, `action: Widget?` |
| `LoadingShimmer` | Gray placeholder animation | `width`, `height`, `borderRadius` |
| `ConfirmDialog` | Yes/no confirmation | `title`, `message`, `onConfirm`, `onCancel` |

### 6.2 Admin-Specific Components (in screen files)

| Component | Location | Description |
|-----------|----------|-------------|
| `StatCard` | `dashboard_screen.dart` | Metric display card with icon, value, label |
| `ProductFormDialog` | `products_screen.dart` | Full product form (create/edit) |
| `OrderDetailDialog` | `orders_screen.dart` | Full order detail with items, payment, print |
| `UserFormDialog` | `users_screen.dart` | User create/edit form |
| `DriverFormDialog` | `drivers_screen.dart` | Driver create/edit form |
| `AreaFormDialog` | `areas_screen.dart` | Area create/edit form |

### 6.3 POS-Specific Components (dedicated or inline)

| Component | File / Location | Description |
|-----------|-----------------|-------------|
| `WebOrderCard` | `web_orders_panel.dart` | Pending web order card with accept/reject |
| `ProductCard` | inline in `PosLayout` (future: dedicated) | Grid product display card |
| `ProductModal` | inline in `PosLayout` (future: dedicated) | Full product detail + add to cart |
| `CartItemRow` | inline in `PosLayout` (future: dedicated) | Cart item with stepper + line total |
| `CustomerSection` | inline in `PosLayout` | Dynamic customer form fields |
| `EditOrderDialog` | `edit_order_dialog.dart` | Edit existing order items/prices |
| `KeyButton` | `login_screen.dart` | Animated press-scale keypad button |
| `PressButton` | `shared/login_screen.dart` | Press-scale animated button |

---

## 7. State & Data Flow

### 7.1 Provider Architecture

```
MultiProvider
├── AdminThemeProvider          toggleTheme(), isDarkMode, themeMode
├── PosThemeProvider            toggleTheme(), isDarkMode, themeMode
├── AuthProvider                login(), logout(), currentUser, token, isLoggedIn
├── ChangeNotifierProxyProvider<AuthProvider, ProductsProvider>
│     loadData({forceApi}), products, categories, isLoading
│     getProductsByCategory(), addProduct(), editProduct(), removeProduct()
│     ← OfflineDatabaseService (local-first + background _syncFromServer)
├── OrdersProvider
│     loadOrders(), loadWebOrders(), orders, webOrders, isLoading
│     createOrder(), updateOrderStatus(), acceptOrder(), rejectOrder()
│     ← OfflineDatabaseService (local-first + background sync)
├── CartProvider                items, orderType, customer, total, deliveryFee
│     addItem(), removeItem(), updateQuantity(), clear(), setCustomer()
├── MenuProvider                (future: customer-facing menu)
├── CustomersProvider           search(), getCustomer(), customers list
├── SettingsProvider            get/set settings via SharedPreferences
├── GlobalExtrasProvider        extras list, CRUD
├── PosProvider                 showWebOrdersPanel, unpaidOrderCount
├── SessionProvider             current session, shift management
├── UsersProvider               users list, CRUD
└── ConnectionProvider          online/offline status, connectivity stream
```

### 7.2 Offline-First Data Flow (all reads)

```
User Action → Screen/Widget
  → Provider.loadData()
    → OfflineDatabaseService.query()     ← IMMEDIATE, from local SQLite
      → Show data in UI
    → (background) ApiService.fetch()    ← ASYNC, fire-and-forget
      → OfflineDatabaseService.save()    ← Update local cache
      → Provider._data = newData          ← Update in-memory
      → notifyListeners()                 ← UI updates
```

**Key principle:** UI never waits for network. Local DB is the primary data source. Server is a background refresh mechanism.

### 7.3 Offline-First Data Flow (writes)

```
User Action (e.g., create order)
  → OfflineDatabaseService.save(data)    ← IMMEDIATE, local save
  → Provider._data.insert(0, newOrder)    ← Immediate UI update
  → notifyListeners()
  → (background) ApiService.create(data)  ← ASYNC, best-effort
    → On success: update local record with server ID
    → On failure: leave as pending (BackgroundSyncService retries)
```

### 7.4 Auth Flow

```
App Start
  → LocalDatabase.init() (SQLite FFI for desktop)
  → LocalAuthService.tryAutoLogin()        ← Check persisted session
    → If valid: skip login, go to PosLayout or AdminLayout
    → If invalid: show LoginScreen

Login
  → Cashier role: LocalAuthService.login(pin, slug)  ← Offline-first
    → If found in local DB: navigate immediately
    → If not found: fall through to online auth
  → Admin role: AuthProvider.login(pin, slug)        ← Always online
  → After navigation: _loadDataInBackground()         ← Fire-and-forget
    → ProductsProvider.loadData()
    → OrdersProvider.loadOrders() + loadWebOrders()
```

### 7.5 Background Sync Service

Runs every 5 minutes and on connectivity changes:

1. **Pending orders** → Push locally-saved orders to server
2. **New web orders** → Pull new web orders from server into local DB
3. **Catalog updates** → Sync products and categories from server

---

## 8. Responsive Behavior

### 8.1 Window Breakpoints

| Range | Behavior |
|-------|----------|
| < 1024px | Not supported (min window 1024×768 enforced) |
| 1024-1200px | POS: Product grid 1 column. Admin: no change |
| 1200-1440px | POS: Product grid 2 columns. |
| > 1440px | POS: Product grid 2 columns with more whitespace |

### 8.2 Admin Panel Responsive

| Element | Normal (>1024) | Notes |
|---------|---------------|-------|
| Navigation Rail | 72px icon-only | Fixed, no collapse |
| Content area | Remaining width | Fills after nav rail |
| Dashboard stat cards | 2×2 grid | Always 2-col layout |
| Product grid | Category accordion | Full-width tables |
| Dialogs | Centered modal, max 700px | Full-screen on narrow |

### 8.3 POS Layout Responsive

| Element | Normal (>1024) | Notes |
|---------|---------------|-------|
| Column 1 (Web Orders) | 256px min, flex 2 | Toggleable via 🌐 icon |
| Column 2 (Menu) | flex 4 (expands when col 1 hidden) | Primary workspace |
| Column 3 (Cart) | 280px min, flex 2 | Fixed right panel |
| Product grid | 2 columns (≥1200px), 1 column (<1200px) | Auto-adapt |

### 8.4 Dark Mode Switching

Both Admin and POS have independent theme toggles stored in `SharedPreferences`:
- Admin: `admin_theme_mode` key, controlled by `AdminThemeProvider`
- POS: `pos_theme_mode` key, controlled by `PosThemeProvider`

Theme switch is instantaneous (no page reload needed). All components rebuild with new theme via Provider's `notifyListeners`.

---

## Appendix A: File Reference

| File | Role |
|------|------|
| `restaurant_system/lib/main.dart` | App entry, provider tree, AdminLayout, PosLayout |
| `restaurant_system/lib/screens/login_screen.dart` | POS PIN login screen |
| `shared/lib/widgets/login_screen.dart` | Shared restaurant-select login screen |
| `restaurant_system/lib/screens/setup_screen.dart` | First-time data download screen |
| `restaurant_system/lib/screens/admin/dashboard_screen.dart` | Admin dashboard |
| `restaurant_system/lib/screens/admin/products_screen.dart` | Admin product management |
| `restaurant_system/lib/screens/admin/orders_screen.dart` | Admin order management |
| `restaurant_system/lib/screens/admin/categories_screen.dart` | Admin categories |
| `restaurant_system/lib/screens/admin/users_screen.dart` | Admin user management |
| `restaurant_system/lib/screens/admin/areas_screen.dart` | Admin area management |
| `restaurant_system/lib/screens/admin/customers_screen.dart` | Admin customer list |
| `restaurant_system/lib/screens/admin/drivers_screen.dart` | Admin driver management |
| `restaurant_system/lib/screens/admin/reports_screen.dart` | Admin reports |
| `restaurant_system/lib/screens/admin/settings_screen.dart` | Admin settings |
| `restaurant_system/lib/screens/admin/global_extras_screen.dart` | Admin global extras |
| `restaurant_system/lib/screens/pos/all_orders_screen.dart` | POS all orders list |
| `restaurant_system/lib/screens/pos/unpaid_orders_screen.dart` | POS unpaid orders |
| `restaurant_system/lib/screens/pos/web_orders_panel.dart` | POS pending web orders panel |
| `restaurant_system/lib/widgets/pos/edit_order_dialog.dart` | POS order edit dialog |
| `restaurant_system/lib/widgets/pos/cart_panel.dart` | POS cart panel (future) |
| `shared/lib/providers/products_provider.dart` | Products state + offline-first |
| `shared/lib/providers/orders_provider.dart` | Orders state + offline-first |
| `shared/lib/services/offline_database_service.dart` | Local SQLite database |
| `restaurant_system/lib/services/local_database.dart` | Sync queue layer |
| `restaurant_system/lib/services/background_sync_service.dart` | Periodic background sync |
| `restaurant_system/lib/services/local_auth_service.dart` | Offline PIN auth |
| `restaurant_system/lib/services/pos_local_storage.dart` | POS local persistence |
| `restaurant_system/lib/themes/admin_theme.dart` | Admin theme + colors |
| `restaurant_system/lib/themes/pos_theme.dart` | POS theme + colors |
