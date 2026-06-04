# QuickServe POS System — Complete Technical Reference

## Project Root
`D:\pos resturant\`

---

## 1. PROJECT STRUCTURE (CURRENT — 177 source files)

```
D:\pos resturant\
├── backend/                    Node.js + Express + Prisma + Socket.IO server
│   ├── src/
│   │   ├── index.ts            Main server entry (rate limiters, route mounts, socket)
│   │   ├── healthcheck.ts      Docker health check endpoint
│   │   ├── middleware/auth.ts   JWT auth middleware (requireAuth, requireAdmin, optionalAuth)
│   │   ├── routes/             All HTTP route modules
│   │   │   ├── auth.ts         /api/auth/*
│   │   │   ├── orders.ts       /api/orders/* (core order logic)
│   │   │   ├── sync.ts         /api/sync/*
│   │   │   ├── offline.ts      /api/offline/*
│   │   │   ├── web_orders.ts   /api/web-orders/*
│   │   │   ├── sessions.ts     /api/sessions/*
│   │   │   ├── restaurants.ts  /api/restaurants/*
│   │   │   ├── restaurant.ts   /api/restaurant/* (single branch info/settings)
│   │   │   ├── branches.ts     /api/branches/*
│   │   │   ├── categories.ts   /api/categories/*
│   │   │   ├── products.ts     /api/products/*
│   │   │   ├── products-upload.ts  /api/products (xlsx upload)
│   │   │   ├── categories-upload.ts /api/categories (xlsx upload)
│   │   │   ├── areas.ts        /api/areas/*
│   │   │   ├── customers.ts    /api/customers/*
│   │   │   ├── global_extras.ts /api/global-extras/*
│   │   │   ├── users.ts        /api/users/*
│   │   │   ├── drivers.ts      /api/drivers/*
│   │   │   ├── reports.ts      /api/reports/*
│   │   │   ├── reports_export.ts /api/reports/export/*
│   │   │   ├── printers.ts     /api/printers/*
│   │   │   ├── dev.ts          /api/dev (dev routes)
│   │   │   ├── root.ts         / (root route)
│   │   │   ├── dev_dashboard.ts / (dashboard, mounted at root)
│   │   │   ├── branches/       Branch-scoped CRUD (admin switching)
│   │   │   │   ├── _branchGuard.ts
│   │   │   │   ├── products.ts   /api/branches/:branchId/products/*
│   │   │   │   ├── categories.ts /api/branches/:branchId/categories/*
│   │   │   │   ├── customers.ts  /api/branches/:branchId/customers/*
│   │   │   │   ├── areas.ts      /api/branches/:branchId/areas/*
│   │   │   │   ├── extras.ts     /api/branches/:branchId/extras/*
│   │   │   │   └── drivers.ts    /api/branches/:branchId/drivers/*
│   │   │   └── customer/       Customer-facing (web frontend) endpoints
│   │   │       ├── restaurant.ts   /api/customer/restaurants, /api/customer/restaurant, /api/customer/areas/all
│   │   │       ├── unified-menu.ts /api/customer/unified-menu
│   │   │       ├── branches.ts     /api/customer/branches/*
│   │   │       ├── branch-by-area.ts /api/customer/branch/by-area
│   │   │       └── check-availability.ts /api/customer/check-availability
│   │   ├── services/
│   │   │   ├── orderRouter.ts        getBranchForArea, validateProductsForBranch
│   │   │   ├── serialNumberService.ts Daily serial counter (#N-DDMM, max 1000/day)
│   │   │   └── customerService.ts    Customer lookup/find-or-create
│   │   └── socket/index.ts     Socket.IO room setup and event handlers
│   └── prisma/
│       ├── schema.prisma       Database schema (SQLite for dev)
│       ├── schema.postgres.prisma  Postgres variant (used by Docker build)
│       └── seed.ts             Database seed script
├── restaurant_system/          Flutter Windows desktop POS app
│   ├── lib/
│   │   ├── main.dart           App entry, routing, AdminLayout, PosLayout, MultiProvider setup
│   │   ├── config/app_config.dart  AppConfig (devPassword), StorageKeys, SecureKeys
│   │   ├── providers/
│   │   │   ├── pos_provider.dart          POS state (areas, online, web orders badge, shift active)
│   │   │   ├── connection_provider.dart   Socket connection status stream
│   │   │   ├── session_provider.dart      Cashier session open/close
│   │   │   ├── users_provider.dart        User CRUD (local-first)
│   │   │   └── branch_provider.dart       Re-exports shared BranchProvider
│   │   ├── services/
│   │   │   ├── print_service.dart            PDF printing (pdf + printing packages, Cairo font)
│   │   │   ├── socket_service.dart           Socket.IO client (static class, permanent callbacks)
│   │   │   ├── restaurant_api_service.dart   Dio HTTP client (extends shared ApiService)
│   │   │   ├── local_database.dart           Sync-queue, branch_orders, cashier_shifts, migrations (v11)
│   │   │   ├── local_auth_service.dart       8-hour session (SharedPreferences)
│   │   │   ├── secure_credentials_store.dart 15-day AES-encrypted offline credentials
│   │   │   ├── connectivity_service.dart     GET /health ping (3s timeout)
│   │   │   ├── sync_service.dart             10s push queue + pull from server
│   │   │   ├── background_sync_service.dart  5min background catalog refresh
│   │   │   ├── branch_sync_service.dart      Branch-to-branch socket sync
│   │   │   ├── initial_sync_service.dart     Full data pull on first login
│   │   │   ├── pos_local_storage.dart        SharedPreferences cache for POS data
│   │   │   ├── report_excel_service.dart     Excel report export
│   │   │   ├── report_receipt_builder.dart   PDF receipt builder for reports
│   │   │   ├── shift_receipt_builder.dart    PDF receipt builder for shift-end reports
│   │   │   ├── shift_service.dart            Cashier shift CRUD + order numbering
│   │   │   ├── expense_service.dart          Expense CRUD with shift linking
│   │   │   └── drivers_shift_service.dart    Driver performance within shift ranges
│   │   ├── screens/
│   │   │   ├── setup/
│   │   │   │   ├── restaurant_selection_screen.dart
│   │   │   │   ├── developer_password_screen.dart
│   │   │   │   └── pin_login_screen.dart
│   │   │   ├── pos/
│   │   │   │   ├── all_orders_screen.dart
│   │   │   │   ├── unpaid_orders_screen.dart
│   │   │   │   ├── web_orders_panel.dart
│   │   │   │   └── printer_settings_dialog.dart
│   │   │   └── admin/
│   │   │       ├── dashboard_screen.dart
│   │   │       ├── orders_screen.dart       (shifts/periods view with auto-delete empty shifts)
│   │   │       ├── products_screen.dart
│   │   │       ├── product_form_screen.dart
│   │   │       ├── categories_screen.dart
│   │   │       ├── users_screen.dart
│   │   │       ├── reports_screen.dart
│   │   │       ├── customers_screen.dart
│   │   │       ├── areas_screen.dart
│   │   │       ├── drivers_screen.dart
│   │   │       ├── global_extras_screen.dart
│   │   │       ├── expenses_screen.dart
│   │   │       └── settings_screen.dart
│   │   │       └── widgets/
│   │   │           ├── category_products_section.dart
│   │   │           └── categories_table.dart
│   │   ├── widgets/
│   │   │   ├── branch_tab_wrapper.dart
│   │   │   └── pos/
│   │   │       ├── menu_panel.dart
│   │   │       ├── cart_panel.dart
│   │   │       ├── edit_order_dialog.dart
│   │   │       └── shift_button.dart
│   │   ├── widgets/charts/
│   │   │   ├── sales_chart.dart
│   │   │   └── orders_pie_chart.dart
│   │   └── themes/
│   │       ├── admin_theme.dart
│   │       └── pos_theme.dart
│   └── pubspec.yaml              27 dependencies, Windows desktop only
├── customer_Web/                  Flutter Web customer-facing order app
│   ├── lib/
│   │   ├── main.dart             MaterialApp.router, Arabic locale, providers
│   │   ├── router.dart           GoRouter: /, /restaurant/:slug, /checkout, /order/:orderId
│   │   ├── screens/
│   │   │   ├── restaurants_list_screen.dart
│   │   │   ├── restaurant_menu_screen.dart
│   │   │   ├── checkout_screen.dart
│   │   │   └── order_confirmation_screen.dart
│   │   ├── providers/
│   │   │   ├── restaurants_provider.dart
│   │   │   ├── restaurant_menu_provider.dart
│   │   │   └── checkout_provider.dart
│   │   ├── services/
│   │   │   ├── customer_api_service.dart    Dio HTTP client
│   │   │   └── customer_socket_service.dart  Listens for order status updates
│   │   ├── widgets/
│   │   │   ├── restaurant_card.dart
│   │   │   └── cart_badge_button.dart
│   │   └── utils/customer_theme.dart
│   └── pubspec.yaml              7 dependencies, Flutter Web only
├── shared/                       Dart package shared by POS + customer web
│   ├── lib/
│   │   ├── models/               order_model, product_model, category_model, customer_model,
│   │   │                         user_model, area_model, driver_model, session_model,
│   │   │                         web_order_model, product_size_model, global_extra_model,
│   │   │                         cart_item_model, display_product, models.dart (barrel)
│   │   ├── providers/            auth_provider, branch_provider, products_provider,
│   │   │                         orders_provider, customers_provider, areas_provider,
│   │   │                         categories_provider, cart_provider, menu_provider,
│   │   │                         settings_provider, time_settings_provider,
│   │   │                         global_extras_provider, providers.dart (barrel)
│   │   ├── services/
│   │   │   ├── api_service.dart              Base HTTP service (abstract class)
│   │   │   ├── offline_database_service.dart  SQLite database (v11) — all local tables
│   │   │   ├── offline_storage_service.dart   Offline user cache
│   │   │   └── auth_storage.dart              Token storage
│   │   ├── widgets/              Reusable UI: login_screen, branch_aware_scaffold,
│   │   │                         unified_cart, cart_item_row, order_summary,
│   │   │                         menu_grid, product_grid, product_card, product_modal,
│   │   │                         size_selection_dialog, weight_selection_dialog,
│   │   │                         extras_selection_sheet, branch_selector_dialog,
│   │   │                         stats_card
│   │   └── utils/
│   │       ├── constants.dart     ApiConstants, AppConstants
│   │       ├── url_helper.dart    UrlHelper.getBaseUrl()
│   │       ├── formatters.dart
│   │       ├── app_theme.dart
│   │       └── category_icons.dart
│   └── pubspec.yaml              7 dependencies, pure Dart/Flutter package
├── docker-compose.yml            Production: Postgres 16 + Node API on port 3000
├── docker-compose.dev.yml        Dev override: ts-node-dev with hot reload + inspector port 9229
├── Makefile                      build, up, up-d, dev, down, logs, seed, reset
├── docs/
│   ├── PRINT_SYSTEM_VERIFICATION.md
│   └── UI_UX_SPECIFICATION.md
├── .env.docker                   Docker environment variables
├── .gitignore
└── CLAUDE.md                     (this file)
```

---

## 2. ARCHITECTURE OVERVIEW

**System type:** Multi-branch restaurant POS with offline-first architecture.

**Components:**
- **Backend** — Node.js + Express + TypeScript + Prisma ORM + Socket.IO. Runs on port 4000 (dev). Serves customer web build at `/` (from `customer_web/build/web`). Dev DB: SQLite (`backend/prisma/dev.db`). Production: Postgres via Docker.
- **Flutter POS** — Windows desktop `.exe`. Compiled app; hot reload does NOT work. Stores all data offline in SQLite (`quickserve_offline.db`), syncs with server when online.
- **Flutter Web** — Customer ordering web app. Built with `flutter build web`, served by backend.
- **Shared Dart package** — `quickserve_shared` at `../shared` — models, providers, services, widgets shared between POS and web.

**Key design decisions:**
- Server permanently stores orders in Prisma `Order` table. `WebOrder` table is the transient relay for web orders before POS acceptance.
- POS creates orders locally first (offline-first), then syncs to server via `sync_queue`.
- Two offline auth layers: 8-hour session (SharedPreferences) + 15-day AES-encrypted credentials file.
- Admin can switch branches by sending `X-Branch-ID` HTTP header.
- Serial number format: `#N-DDMM` (daily reset, max 1000/day, atomic transaction).
- Developer password is checked locally in the app; NEVER sent to server.
- Drivers load from local SQLite cache (offline-first, instant), silently warm from server in background.
- Empty shifts auto-delete on the Admin Orders screen.

---

## 3. BACKEND API ENDPOINTS

### Auth (`/api/auth/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/auth/login` | none | PIN + branchSlug → JWT (24h) + user + restaurant. Auto-migrates plain PINs. |
| GET | `/api/auth/info` | required | Branch info |
| POST | `/api/auth/verify` | required | Validate token |
| POST | `/api/auth/offline-login` | none | Stub — returns success |

### Orders (`/api/orders/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET | `/api/orders` | required | List orders (filters: status, type, date, source, limit=500) |
| GET | `/api/orders/pending-pickup` | required | PICKUP_UNPAID + isPaid=false |
| GET | `/api/orders/web/pending` | required | source=WEB + isPrinted=false |
| GET | `/api/orders/unpaid` | required | Grouped by type |
| GET | `/api/orders/:id/action-logs` | required | Order action history |
| GET | `/api/orders/:id` | required | Single order |
| POST | `/api/orders` | required | Create order |
| POST | `/api/orders/:id/accept` | required | NEW/PENDING → ACCEPTED |
| POST | `/api/orders/:id/reject` | required | NEW/PENDING → CANCELLED |
| PATCH | `/api/orders/:id/status` | required | Status transitions |
| PATCH | `/api/orders/:id/pay` | required | PICKUP_UNPAID only |
| POST | `/api/orders/:id/mark-paid` | required | Mark paid + COMPLETED, emit drawer:open + order:paid |
| POST | `/api/orders/:id/assign-driver` | required | Create DriverDelivery, DELIVERY_WITH_DRIVER status |
| POST | `/api/orders/:id/cash-collected` | required | COMPLETED + isPaid=true |
| POST | `/api/orders/:id/collect-cash` | required | → DELIVERY_AWAITING_CASH |
| POST | `/api/orders/:id/complete-collection` | required | → COMPLETED |
| PUT | `/api/orders/:id` | required | Update order |
| PATCH | `/api/orders/:id/print` | required | Mark printed |
| PATCH | `/api/orders/:id/printed` | required | ACCEPTED orders |
| DELETE | `/api/orders/:id` | admin | Delete by id OR offlineId |
| GET | `/api/orders/customer/:phone` | none | Orders for a phone number |
| POST | `/api/orders/web` | none | Create web order |
| POST | `/api/orders/:id/cancel` | none | Cancel order |

### Sync (`/api/sync/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET | `/api/sync/initial` | required | Full data dump: restaurant, categories, products, extras, areas, customers(500), drivers, users |
| GET | `/api/sync/pull` | required | `?table=X&after=ISO` — changed records since timestamp |
| POST | `/api/sync/push` | required | Batch local changes |

### Offline (`/api/offline/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/offline/sync` | required | Batch offline orders, idempotent via offlineId |

### Web Orders (`/api/web-orders/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/web-orders` | none | Create WebOrder (area-based branch routing) |
| GET | `/api/web-orders/pending/:restaurantId` | required | Pending web orders |
| GET | `/api/web-orders/restaurant/:restaurantId` | required | All web orders |
| GET | `/api/web-orders/:id` | none | Single web order |
| PATCH | `/api/web-orders/:id/accept` | required | Atomic: WebOrder→ACCEPTED + create Order |
| PATCH | `/api/web-orders/:id/reject` | required | Atomic: WebOrder→REJECTED + create Order |
| PATCH | `/api/web-orders/:id/complete` | required | WebOrder→COMPLETED |

### Sessions (`/api/sessions/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/sessions/open` | required | Open cashier session |
| GET | `/api/sessions/current` | required | Current open session |
| POST | `/api/sessions/close` | required | Close session |
| GET | `/api/sessions/history` | required | Session history |

### Restaurants (`/api/restaurants/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET/PUT | `/api/restaurants/settings` | admin | Branch + restaurant info |
| GET/PUT | `/api/restaurants/time` | admin | Time/date format settings |
| GET | `/api/restaurants/web-orders-status` | required | Web orders toggle |
| PATCH | `/api/restaurants/settings/web-orders` | admin | Update web orders acceptance |
| PATCH | `/api/restaurants/toggle-web-orders` | required | Toggle web orders |
| POST/DELETE/GET | `/api/restaurants/logo` | admin | Logo management |
| GET | `/api/restaurants/active` | none | Active restaurants list |
| GET | `/api/restaurants/by-slug/:slug` | none | Restaurant by slug |

### Branches (`/api/branches/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET | `/api/branches` | required | All branches |
| GET | `/api/branches/:branchId` | required | Single branch |
| PUT | `/api/branches/:branchId` | admin | Update branch |
| PATCH | `/api/branches/:branchId/toggle-web-orders` | admin | Toggle web orders |
| PUT | `/api/branches/:branchId/users/:userId/pin` | admin | Update user PIN |
| GET | `/api/branches/:branchId/users` | admin | Branch users |
| DELETE | `/api/branches/:branchId` | admin | Delete branch |

### Branch-scoped CRUD (`/api/branches/:branchId/...`) — admin only
- Products, Categories, Customers, Areas, Extras, Drivers — full CRUD (products includes xlsx upload)

### Customer Web (`/api/customer/*`) — no auth
- Restaurants list, restaurant detail, areas, unified-menu, branches by area, availability check

### Reports (`/api/reports/*`) — admin only
- Dashboard, products, customers, employees, areas, products-analytics, CSV/xlsx export

### Printers (`/api/printers/*`) — no auth
- Full CRUD for printer config (KITCHEN/INVOICE/BOTH, USB/TCP/PDF)

---

## 4. SOCKET.IO EVENTS

**Server URL:** `http://localhost:4000`

**Rooms:** `pos_{restaurantId}`, `admin_{restaurantId}`, `restaurant_{slug}`, `customer_{orderId}`, `main_branch_room`, `branch_{branchId}`, `all_branches`

**Server listens for:**
`register_main_branch`, `register_branch`, `branch:order_created`, `catalog:sync`, `refresh_token`, `disconnect`

**Server emits:**
`web_order:new`, `order:push`, `web_order:accepted/rejected/status/completed`,
`web_orders_status_changed`, `order:status_updated`, `order:status:broadcast`,
`order:cancelled`, `order:accepted/rejected`, `order:cancelled_by_customer`,
`order:expired`, `order:paid`, `drawer:open`, `order:cash_collected`,
`force_logout`, `areas:updated`, `branch:order_received`,
`pos_connection_status`, `catalog:sync`

---

## 5. PRISMA SCHEMA (All Models)

**Database:** SQLite (dev), Postgres (prod via Docker)

`Restaurant`, `Branch`, `User`, `Category`, `GlobalExtra`, `Product`, `ProductSize`,
`Customer`, `CustomerAddress`, `Area`, `Order`, `OrderItem`, `OrderItemExtra`,
`OrderPrint`, `CashierSession`, `Printer`, `WebOrder`, `Driver`, `DriverDelivery`,
`BranchStatus`, `OfflineUserCache`, `SyncLog`, `SyncMetadata`, `OrderActionLog`

---

## 6. ARCHITECTURE & EDITING RULES

### Where to edit
- **Flutter POS:** ALL edits inside `D:\pos resturant\restaurant_system\lib\`
- **Backend:** ALL edits inside `D:\pos resturant\backend\src\`
- **Flutter Web:** ALL edits inside `D:\pos resturant\customer_Web\lib\`
- **Shared:** ALL edits inside `D:\pos resturant\shared\lib\`
- **NEVER** edit `D:\pos resturant\restaurant_system\.claude\worktrees\*`
- **NEVER** create temp files or copies

### Before every Flutter POS edit
Confirm file path starts with: `D:\pos resturant\restaurant_system\lib\`

### After editing print/receipt code
A full rebuild is required — hot reload does NOT apply to a compiled .exe:
```
cd D:\pos resturant\restaurant_system
flutter build windows --release
```

### Order type values (exact strings)
`DELIVERY`, `PICKUP`, `PICKUP_UNPAID`, `DINE_IN`, `WEB`

### Order status transitions
```
NEW → ACCEPTED → PREPARING → READY → COMPLETED
DELIVERY_PENDING → ACCEPTED
DINE_IN_PENDING → PREPARING → COMPLETED
DELIVERY_WITH_DRIVER → DELIVERY_AWAITING_CASH → COMPLETED
```

### Web orders status flow
`WebOrder.PENDING` → POS accepts → `WebOrder.ACCEPTED` + creates permanent `Order` (ACCEPTED)
`WebOrder.PENDING` → POS rejects → `WebOrder.REJECTED` + creates `Order` (REJECTED audit)

### Accepting web orders rule
`acceptingWebOrders` is true only when:
1. Admin has enabled it (`Branch.acceptingWebOrders = true`)
2. AND the POS is currently connected (`BranchStatus.isPosConnected = true`)

### Auth middleware
- `requireAuth`: extracts Bearer token, admin can switch branch via `X-Branch-ID`
- `requireAdmin`: same + enforces role = ADMIN
- `optionalAuth`: sets user if token present, doesn't block unauthenticated

---

## 7. COMMON COMMANDS & KNOWN PATTERNS

### Backend
```bash
cd backend
npm run dev          # ts-node-dev, hot reload
npm run build        # tsc compile
npm run start        # run compiled JS
npm run db:generate  # prisma generate
npm run db:migrate   # prisma migrate dev
npm run db:push      # prisma db push (no migration file)
npm run db:seed      # run prisma/seed.ts
npm run db:studio    # Prisma Studio GUI
```

### Flutter POS
```bash
cd restaurant_system
flutter pub get
flutter build windows --release       # required after print/UI code changes
flutter run -d windows                # dev run (hot reload for UI only)
```

### Flutter Web
```bash
cd customer_Web
flutter pub get
flutter build web                     # builds to customer_Web/build/web
# Backend serves this build at http://localhost:4000/
```

### Docker
```bash
make build    # docker compose build
make up       # up -d + follow api logs
make up-d     # up -d silently
make dev      # docker-compose.yml + docker-compose.dev.yml (hot reload + inspector)
make down     # down -v (removes volumes!)
make logs     # follow all logs
make seed     # run prisma seed inside container
make reset    # down -v + up + follow logs
```

### Known patterns and gotchas
- **Server stores orders permanently.** `WebOrder` table is temporary relay only.
- **Print service uses PDF**, not raw ESC/POS (exception: cash drawer kick via PowerShell Win32).
- **Offline order IDs:** UUID v4 generated locally, stored as `offlineId` on server.
- **PIN migration:** Login endpoint auto-upgrades plain-text PINs to bcrypt.
- **CORS:** `CORS_ORIGIN="*"` in dev.
- **Size display:** Sizes named "سعر واحد" / "single price" / "default" are hidden on receipts.
- **Customer placeholder:** Phone `0000000000` and name "عميل نقد" are hidden from receipts.
- **Serial number:** Format `#N-DDMM`, daily reset, max 1000/day, atomic transaction.
- **Arabic font:** Cairo (Regular + Bold) loaded once per session via `PdfGoogleFonts`.
- **Receipt paper:** 80mm thermal roll (`PdfPageFormat(80 * PdfPageFormat.mm, double.infinity)`).
- **Drivers:** Loaded from local SQLite cache in driver selection dialog (offline-first).
- **Empty shifts:** Auto-deleted on Admin Orders screen when all orders are removed.
- **`hallOrderCustomerName = 'اوردر صاله'`** used for DINE_IN orders.
- **`localOrdersVersion`** in `PosProvider` increments immediately after local DB write.
- **`BackgroundSyncService`** runs every 5 min; `SyncService` runs every 10s.
- **`BranchSyncService`** permanent callbacks survive socket disconnect/reconnect.
