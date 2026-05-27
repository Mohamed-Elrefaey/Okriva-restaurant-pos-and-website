# QuickServe POS System — Complete Technical Reference

## Project Root
`D:\pos resturant\`

---

## 1. PROJECT STRUCTURE

```
D:\pos resturant\
├── backend/                   Node.js + Express + Prisma + Socket.IO server
│   ├── src/
│   │   ├── index.ts           Main server entry (rate limiters, route mounts, socket)
│   │   ├── middleware/auth.ts  JWT auth middleware (requireAuth, requireAdmin, optionalAuth)
│   │   ├── routes/            All HTTP route modules
│   │   │   ├── auth.ts        /api/auth/*
│   │   │   ├── orders.ts      /api/orders/*  (very large — core order logic)
│   │   │   ├── sync.ts        /api/sync/*
│   │   │   ├── offline.ts     /api/offline/*
│   │   │   ├── web_orders.ts  /api/web-orders/*
│   │   │   ├── sessions.ts    /api/sessions/*
│   │   │   ├── restaurants.ts /api/restaurants/*
│   │   │   ├── restaurant.ts  /api/restaurant/* (single branch info/settings)
│   │   │   ├── branches.ts    /api/branches/*
│   │   │   ├── categories.ts  /api/categories/*
│   │   │   ├── products.ts    /api/products/*
│   │   │   ├── areas.ts       /api/areas/*
│   │   │   ├── customers.ts   /api/customers/*
│   │   │   ├── global_extras.ts /api/global-extras/*
│   │   │   ├── users.ts       /api/users/*
│   │   │   ├── drivers.ts     /api/drivers/*
│   │   │   ├── reports.ts     /api/reports/*
│   │   │   ├── printers.ts    /api/printers/*
│   │   │   ├── branches/      Branch-scoped CRUD (admin switching)
│   │   │   │   ├── _branchGuard.ts
│   │   │   │   ├── products.ts   /api/branches/:branchId/products/*
│   │   │   │   ├── categories.ts /api/branches/:branchId/categories/*
│   │   │   │   ├── customers.ts  /api/branches/:branchId/customers/*
│   │   │   │   ├── areas.ts      /api/branches/:branchId/areas/*
│   │   │   │   ├── extras.ts     /api/branches/:branchId/extras/*
│   │   │   │   └── drivers.ts    /api/branches/:branchId/drivers/*
│   │   │   └── customer/      Customer-facing (web frontend) endpoints
│   │   │       ├── restaurant.ts   /api/customer/restaurants, /api/customer/restaurant, /api/customer/areas/all
│   │   │       ├── unified-menu.ts /api/customer/unified-menu
│   │   │       ├── branches.ts     /api/customer/branches/*
│   │   │       ├── branch-by-area.ts /api/customer/branch/by-area
│   │   │       └── check-availability.ts /api/customer/check-availability
│   │   ├── services/
│   │   │   ├── orderRouter.ts        getBranchForArea, validateProductsForBranch
│   │   │   └── serialNumberService.ts Daily serial counter (#N-DDMM, max 1000/day)
│   │   └── socket/index.ts    Socket.IO room setup and event handlers
│   ├── prisma/
│   │   ├── schema.prisma      Database schema (SQLite for dev, Postgres for prod)
│   │   └── dev.db             Development SQLite database
│   └── package.json
├── restaurant_system/          Flutter Windows desktop POS app
│   ├── lib/
│   │   ├── main.dart           App entry point, routing, AdminLayout, PosLayout
│   │   ├── config/app_config.dart  AppConfig, StorageKeys, SecureKeys
│   │   ├── providers/
│   │   │   ├── pos_provider.dart
│   │   │   ├── connection_provider.dart
│   │   │   ├── session_provider.dart
│   │   │   ├── users_provider.dart
│   │   │   └── branch_provider.dart  (re-exports shared BranchProvider)
│   │   ├── services/
│   │   │   ├── print_service.dart         PDF printing (pdf + printing packages)
│   │   │   ├── socket_service.dart        Socket.IO client (static class)
│   │   │   ├── restaurant_api_service.dart Dio HTTP client (extends shared ApiService)
│   │   │   ├── local_database.dart        Sync-queue layer on OfflineDatabaseService
│   │   │   ├── local_auth_service.dart    8-hour session (SharedPreferences)
│   │   │   ├── secure_credentials_store.dart 15-day AES-encrypted offline creds
│   │   │   ├── connectivity_service.dart  GET /health ping
│   │   │   ├── pos_local_storage.dart     SharedPreferences cache for POS data
│   │   │   ├── sync_service.dart          10s push queue + pull from server
│   │   │   ├── background_sync_service.dart 5min background catalog refresh
│   │   │   ├── branch_sync_service.dart   Branch-to-branch socket sync
│   │   │   ├── initial_sync_service.dart  Full data pull on first login
│   │   │   ├── pos_socket_service.dart    POS-specific socket wrapper
│   │   │   ├── report_export_service.dart
│   │   │   ├── report_excel_service.dart
│   │   │   └── report_docx_service.dart
│   │   └── screens/
│   │       ├── setup/
│   │       │   ├── restaurant_selection_screen.dart
│   │       │   ├── developer_password_screen.dart
│   │       │   └── pin_login_screen.dart
│   │       ├── pos/
│   │       │   ├── all_orders_screen.dart
│   │       │   ├── unpaid_orders_screen.dart
│   │       │   ├── web_orders_panel.dart
│   │       │   └── printer_settings_dialog.dart
│   │       └── admin/
│   │           ├── dashboard_screen.dart
│   │           ├── orders_screen.dart
│   │           ├── products_screen.dart
│   │           ├── product_form_screen.dart
│   │           ├── categories_screen.dart
│   │           ├── users_screen.dart
│   │           ├── reports_screen.dart
│   │           ├── customers_screen.dart
│   │           ├── areas_screen.dart
│   │           ├── drivers_screen.dart
│   │           ├── global_extras_screen.dart
│   │           └── settings_screen.dart
│   └── pubspec.yaml
├── customer_Web/               Flutter Web customer-facing order app
│   ├── lib/
│   │   ├── main.dart           MaterialApp.router, Arabic locale, providers
│   │   ├── router.dart         GoRouter: /, /restaurant/:slug, /restaurant/:slug/checkout, /order/:orderId
│   │   ├── screens/
│   │   │   ├── restaurants_list_screen.dart
│   │   │   ├── restaurant_menu_screen.dart
│   │   │   ├── checkout_screen.dart
│   │   │   └── order_confirmation_screen.dart
│   │   ├── providers/
│   │   │   ├── restaurants_provider.dart
│   │   │   ├── restaurant_menu_provider.dart
│   │   │   └── checkout_provider.dart
│   │   └── services/
│   │       ├── customer_api_service.dart  Dio HTTP client
│   │       └── customer_socket_service.dart  Listens for order status updates
│   └── pubspec.yaml
├── shared/                     Dart package shared by POS + customer web
│   ├── lib/
│   │   ├── models/             order_model, product_model, category_model, customer_model,
│   │   │                       user_model, area_model, driver_model, session_model,
│   │   │                       web_order_model, product_size_model, global_extra_model,
│   │   │                       cart_item_model, display_product, models.dart (barrel)
│   │   ├── providers/          auth_provider, branch_provider, products_provider,
│   │   │                       orders_provider, customers_provider, areas_provider,
│   │   │                       categories_provider, drivers_provider, cart_provider,
│   │   │                       global_extras_provider, settings_provider,
│   │   │                       time_settings_provider, menu_provider, theme_provider,
│   │   │                       product_data_source, providers.dart (barrel)
│   │   ├── services/
│   │   │   ├── api_service.dart            Base HTTP service (AuthResponse, RestaurantInfo, etc.)
│   │   │   ├── offline_database_service.dart SQLite database (v11) — all local tables
│   │   │   ├── auth_storage.dart
│   │   │   ├── offline_storage_service.dart
│   │   │   └── session_service.dart
│   │   ├── widgets/            Reusable UI: cart, menu, login_screen, branch_selector
│   │   └── utils/
│   │       ├── constants.dart   ApiConstants, AppConstants
│   │       ├── url_helper.dart  UrlHelper.getBaseUrl()
│   │       ├── formatters.dart
│   │       ├── app_theme.dart
│   │       └── category_icons.dart
│   └── pubspec.yaml
├── docker-compose.yml          Production: Postgres 16 + Node API on port 3000
├── docker-compose.dev.yml      Dev override: ts-node-dev with hot reload + inspector port 9229
├── Makefile                    build, up, up-d, dev, down, logs, seed, reset
└── CLAUDE.md                   (this file)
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
- Server DOES permanently store orders in the Prisma `Order` table. The `WebOrder` table is the transient relay for web orders before the POS accepts them; acceptance creates a permanent `Order` record.
- POS creates orders locally first (offline-first), then syncs to server via `sync_queue`.
- Two offline auth layers: 8-hour session (SharedPreferences) + 15-day AES-encrypted credentials file.
- Admin can switch branches by sending `X-Branch-ID` HTTP header.
- Serial number format: `#N-DDMM` (daily reset, max 1000/day, atomic transaction).
- Developer password `Asdfghjkl123@381672945` is checked locally in the app; NEVER sent to server.

---

## 3. BACKEND API ENDPOINTS

### Auth (`/api/auth/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/auth/login` | none | PIN + branchSlug → JWT (24h) + user + restaurant. Auto-migrates plain PINs. |
| GET | `/api/auth/info` | required | Returns branch info |
| POST | `/api/auth/verify` | required | Validates token |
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
| POST | `/api/orders` | required | Create order. Finds/creates customer, handles DINE_IN as HALL_ORDER, auto-saves delivery address, atomic serial+order transaction, creates print jobs, emits to main branch |
| POST | `/api/orders/:id/accept` | required | NEW/PENDING → ACCEPTED |
| POST | `/api/orders/:id/reject` | required | NEW/PENDING → CANCELLED |
| PATCH | `/api/orders/:id/status` | required | Status transitions (see §17) |
| PATCH | `/api/orders/:id/pay` | required | PICKUP_UNPAID only |
| POST | `/api/orders/:id/mark-paid` | required | Marks paid + COMPLETED, emits `drawer:open` + `order:paid` |
| POST | `/api/orders/:id/assign-driver` | required | Creates DriverDelivery, DELIVERY_WITH_DRIVER status |
| POST | `/api/orders/:id/cash-collected` | required | COMPLETED + isPaid=true, emits `order:cash_collected` |
| POST | `/api/orders/:id/collect-cash` | required | → DELIVERY_AWAITING_CASH |
| POST | `/api/orders/:id/complete-collection` | required | → COMPLETED |
| PUT | `/api/orders/:id` | required | Update order (cannot edit COMPLETED/CANCELLED/REJECTED or driver-dispatched) |
| PATCH | `/api/orders/:id/print` | required | COMPLETED + isPrinted=true |
| PATCH | `/api/orders/:id/printed` | required | ACCEPTED orders only |
| DELETE | `/api/orders/:id` | admin | Accepts id OR offlineId |
| GET | `/api/orders/customer/:phone` | none | Orders for a phone number |
| POST | `/api/orders/web` | none | Create web order (inline endpoint in index.ts) |
| POST | `/api/orders/:id/cancel` | none | Cancel order (inline endpoint) |

### Sync (`/api/sync/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET | `/api/sync/initial` | required | Full data dump: restaurant, categories, products, extras, areas, customers(500), drivers, users |
| GET | `/api/sync/pull` | required | `?table=X&after=ISO` — changed records since timestamp |
| POST | `/api/sync/push` | required | Batch local changes (only `orders` entity processed, others skipped) |

### Offline (`/api/offline/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/offline/sync` | required | Batch offline orders, idempotent via offlineId. Creates customers/addresses, generates order numbers. |

### Web Orders (`/api/web-orders/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/web-orders` | none | Create WebOrder. Area-based branch routing (getBranchForArea). Emits `web_order:new` + `order:push` |
| GET | `/api/web-orders/pending/:restaurantId` | required | Pending web orders |
| GET | `/api/web-orders/restaurant/:restaurantId` | required | All web orders for restaurant |
| GET | `/api/web-orders/:id` | none | Single web order |
| PATCH | `/api/web-orders/:id/accept` | required | Atomic: WebOrder→ACCEPTED + create Order (ACCEPTED) |
| PATCH | `/api/web-orders/:id/reject` | required | Atomic: WebOrder→REJECTED + create Order (REJECTED audit) |
| PATCH | `/api/web-orders/:id/complete` | required | WebOrder→COMPLETED |

### Sessions (`/api/sessions/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| POST | `/api/sessions/open` | required | Open cashier session with opening balance |
| GET | `/api/sessions/current` | required | Current open session |
| POST | `/api/sessions/close` | required | Close session with closing balance + notes |
| GET | `/api/sessions/history` | required | Session history |

### Restaurants (`/api/restaurants/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET/PUT | `/api/restaurants/settings` | admin | Branch + restaurant info |
| GET/PUT | `/api/restaurants/time` | admin | Time/date format settings |
| GET | `/api/restaurants/web-orders-status` | required | Web orders toggle status |
| PATCH | `/api/restaurants/settings/web-orders` | admin | Update web orders acceptance |
| PATCH | `/api/restaurants/toggle-web-orders` | required | Toggle web orders |
| POST/DELETE/GET | `/api/restaurants/logo` | admin | Logo management (base64 or URL, 2MB limit) |
| GET | `/api/restaurants/active` | none | Active restaurants list |
| GET | `/api/restaurants/by-slug/:slug` | none | Restaurant by slug |
| GET | `/api/dev/restaurants/:slug/branches` | none | Branches for slug (dev) |

### Branches (`/api/branches/*`)
| Method | Path | Auth | Description |
|--------|------|------|-------------|
| GET | `/api/branches` | required | All branches |
| GET | `/api/branches/:branchId` | required | Single branch |
| PUT | `/api/branches/:branchId` | admin | Update branch |
| PATCH | `/api/branches/:branchId/toggle-web-orders` | admin | Toggle web orders |
| PUT | `/api/branches/:branchId/users/:userId/pin` | admin | Update user PIN |
| GET | `/api/branches/:branchId/users` | admin | Branch users |
| DELETE | `/api/branches/:branchId` | admin | Delete branch (cannot delete main) |

### Branch-scoped CRUD (`/api/branches/:branchId/...`) — admin only, guarded by `guardBranch`
- `/products` — GET, POST (including bulk `/upload` with xlsx)
- `/categories` — GET, POST, PUT, DELETE
- `/customers` — GET, POST
- `/areas` — GET, POST, PUT, DELETE
- `/extras` — GET, POST, PUT, DELETE
- `/drivers` — GET, POST, PUT, DELETE

### Catalog (`/api/categories`, `/api/products`, `/api/areas`, `/api/customers`, `/api/global-extras`, `/api/users`, `/api/drivers`)
All support full CRUD. Key notes:
- Categories: soft-delete (isActive=false)
- Products: PATCH `/availability`; validates category belongs to same branch; deletes sizes on update
- Areas: soft-delete if has orders/addresses
- Customers: GET `/phone/:phone`, GET `/by-phone/:phone` (enriched), GET `/:id/orders`, POST `/find-or-create`, address CRUD
- Global Extras: GET `/download-template` (xlsx)
- Users: POST `/:id/reset-pin`, GET `/offline-sync` (syncs OfflineUserCache); PIN uniqueness enforced across restaurant
- Drivers: soft-delete (isActive=false), GET `/:id/deliveries`

### Reports (`/api/reports/*`) — admin only
- GET `/dashboard`, `/products`, `/customers`, `/employees`, `/areas`, `/products-analytics`
- GET `/export/:type` — CSV or xlsx download

### Printers (`/api/printers/*`) — no auth required
- GET `/` — List active printers
- POST `/` — Create printer (name, type: KITCHEN/INVOICE/BOTH, connection: USB/TCP/PDF, address)
- PUT `/:id` — Update printer
- POST `/:id/test` — Log test print (print itself done client-side)
- DELETE `/:id` — Delete printer

### Customer Web Endpoints (`/api/customer/*`) — no auth required
| Method | Path | Description |
|--------|------|-------------|
| GET | `/api/customer/restaurants` | Active restaurants with web-orders status (based on POS connected + admin toggle) |
| GET | `/api/customer/restaurant?slug=X` | Restaurant detail + branches |
| GET | `/api/customer/areas/all?restaurantSlug=X` | All active areas across accepting branches |
| GET | `/api/customer/unified-menu?restaurantSlug=X` | Deduped products + categories across all branches |
| GET | `/api/customer/branches/accepting?restaurantSlug=X` | Branches accepting web orders with their areas |
| GET | `/api/customer/branches/by-area?areaId=X` | Branch that owns the area |
| GET | `/api/customer/branch/by-area?areaId=X` | Branch info for an area (delivery fee, estimated time) |
| GET | `/api/customer/check-availability` | Product availability check |

---

## 4. SOCKET.IO EVENTS

**Server URL:** `http://localhost:4000`

**Rooms:**
- `pos_{restaurantId}` — POS clients
- `admin_{restaurantId}` — Admin clients
- `restaurant_{slug}` — All POS for a restaurant by slug
- `customer_{orderId}` — Customer tracking a specific order
- `main_branch_room` — Main branch only (receives forwarded branch orders)
- `branch_{branchId}` — Specific branch (receives catalog sync)
- `all_branches` — All branches

**POS Socket connection query params:** `restaurantId`, `type='pos'`, `token`, `deviceId`

**Events server listens to (client → server):**
| Event | Description |
|-------|-------------|
| `register_main_branch` | Register as main branch HQ |
| `register_branch` | Register as regular branch |
| `branch:order_created` | Forward new order to main_branch_room |
| `catalog:sync` | Broadcast catalog change to target branches |
| `refresh_token` | Update token without reconnect |
| `disconnect` | POS disconnected: update BranchStatus, notify customer web |

**Events server emits (server → client):**
| Event | Room | Trigger |
|-------|------|---------|
| `web_order:new` | pos_* | New web order created |
| `order:push` | restaurant_* | New order (type=NEW_ORDER, source=WEB) |
| `web_order:accepted` | pos_*, customer_* | Web order accepted |
| `web_order:rejected` | pos_*, customer_* | Web order rejected |
| `web_order:status` | customer_* | Status update for tracking |
| `web_order:completed` | customer_* | Order completed |
| `web_orders_status_changed` | restaurant_* | Admin toggled web orders |
| `order:status_updated` | restaurant_* | Order status changed |
| `order:status:broadcast` | all_branches | Broadcast status across all branches |
| `order:cancelled` | restaurant_* | Order cancelled |
| `order:accepted` | pos_* | Order accepted |
| `order:rejected` | pos_* | Order rejected |
| `order:cancelled_by_customer` | pos_* | Customer cancelled |
| `order:expired` | pos_* | Order expired |
| `order:paid` | pos_* | Order marked paid |
| `drawer:open` | pos_* | Open cash drawer (via ESC/POS) |
| `order:cash_collected` | pos_* | Driver cash collected |
| `force_logout` | pos_* | Force logout signal |
| `areas:updated` | restaurant_* | Areas changed |
| `branch:order_received` | main_branch_room | Order forwarded from another branch |
| `pos_connection_status` | restaurant_* | POS connected/disconnected |

**POS Socket service events listened:**
`web_order:new`, `order:push` (WEB source), `order:status_updated`, `web_order:accepted`, `web_order:rejected`, `web_orders_status_changed`, `order:cancelled`, `order:accepted`, `order:rejected`, `order:cancelled_by_customer`, `order:expired`, `order:status:broadcast`, `areas:updated`, `force_logout`, `branch:order_received`, `catalog:sync`

**Customer Socket events listened:**
`web_order:status`, `web_order:accepted`, `web_order:rejected`, `web_order:completed`, `order:cancelled`

---

## 5. PRISMA SCHEMA (All Models)

**Database:** SQLite (dev), Postgres (prod via Docker)

### Restaurant
`id, name, nameAr, slug (unique), isActive, timeMode, timeOffsetMinutes, manualBaseTime, manualBaseSetAt, timezone, timeFormat, dateFormat`

### Branch
`id, restaurantId (FK), name, nameAr, slug (unique), address, phone, isMain, isActive, acceptingWebOrders, currentSerialNumber, serialNumberUpdatedAt, serialDate, logoUrl`

### User
`id, branchId (FK), name, username, pin (bcrypt), phone, role (CASHIER|ADMIN), isActive, version`

### Category
`id, branchId (FK), name, nameAr, sortOrder, imageUrl, isActive, version`

### GlobalExtra
`id, branchId (FK), name, nameAr, description, price, isActive, version`

### Product
`id, branchId (FK), name, nameAr, description, descriptionAr, imageUrl, categoryId (FK), basePrice, cost, prepTime, type (FIXED|WEIGHTED), isActive, isAvailable, version`

### ProductSize
`id, productId (FK), name, nameAr, price, cost, sku, prepTime, isDefault`

### Customer
`id, branchId (FK), phone, name, isActive, totalOrders, totalSpent, firstOrderAt, lastOrderAt, version; UNIQUE(branchId, phone)`

### CustomerAddress
`id, customerId (FK), label, address, areaId (FK), building, floor, apartment, landmark, isDefault, lastUsedAt`

### Area
`id, branchId (FK), name, nameAr, nameEn, deliveryFee, minOrder, estimatedTime, isActive, version; UNIQUE(branchId, name)`

### Order
`id, branchId (FK), orderNumber (unique), serialNumber, simpleOrderNumber, cashierName, offlineId (unique), type, status, tableNumber, customerId (FK), customerPhone, customerName, areaId (FK), deliveryAddress, deliveryFee, tax, paymentMethod, isPaid, paidAt, subtotal, total, discount, notes, source (POS|WEB), version, createdById, acceptedById, acceptedByName, completedById, rejectedById, rejectedByName, paidById, paidByName, handedToDriverById, handedToDriverByName, handedToDriverAt, sessionId, rejectionReason, rejectedAt, cancellationReason, cancelledAt, isAccepted, acceptedAt, isPrinted, printedAt, kitchenPrinted, deliveryPrinted, waitingPrinted, invoicePrinted, completedAt, driverId, driverName`

### OrderItem
`id, orderId (FK), productId, productName, sizeId, sizeName, sizePrice, quantity, unitPrice, totalPrice, notes`

### OrderItemExtra
`id, orderItemId (FK), extraId, extraName, quantity, unitPrice, totalPrice`

### OrderPrint
`id, orderId (FK), type (KITCHEN|DELIVERY|INVOICE|WAITING), copies, printedAt, status, printerId`

### CashierSession
`id, branchId (FK), userId (FK), openedAt, openingBalance, closedAt, closingBalance, expectedAmount, difference, status (OPEN|CLOSED), notes`

### Printer
`id, name, type (KITCHEN|INVOICE|BOTH), connection (USB|TCP|PDF), address, isDefault, isActive`

### WebOrder
`id, branchId (FK), orderNumber, serialNumber, simpleOrderNumber, status (PENDING|ACCEPTED|REJECTED|COMPLETED|CANCELLED|TRANSFERRED), items (JSON string), customerName, customerPhone, orderType, areaId (FK), deliveryAddress, deliveryFee, subtotal, total, notes, rejectionReason, paymentMethod, isPaid`

### Driver
`id, branchId (FK), name, phone, isActive, totalDeliveries, totalCollected, version`

### DriverDelivery
`id, driverId (FK), orderId (unique FK), amount, collectedAt, status (ASSIGNED|RETURNED)`

### BranchStatus
`id, branchId (unique FK), isPosConnected, lastPosConnection, lastPosDisconnection`

### OfflineUserCache
`id, branchId, userId, name, username, pin, role, isActive, lastSyncAt; UNIQUE(branchId, userId)`

### SyncLog
`id, branchId, deviceId, orderId, action, payload, syncedAt, status, errorMsg`

### SyncMetadata
`id, branchId, entity, lastSyncAt; UNIQUE(branchId, entity)`

### OrderActionLog
`id, orderId (FK), action, cashierId, cashierName, timestamp, details`

---

## 6. ENVIRONMENT VARIABLES

### `backend/.env` (dev)
```
DATABASE_URL="file:./dev.db"
PORT=4000
JWT_SECRET="6fe497626f1e3c525ce620068cc7b76648cac600f43c2fee68f49e6eee08f71c6f628a7cea3d573cdd1dd14858b34c3020539b64ea8b8357d4ca3b9f86440dbd"
CORS_ORIGIN="*"
```

### Docker (production via `.env.docker`)
```
DATABASE_URL=postgresql://quickserve:quickserve_pass@db:5432/quickserve
PORT=3000
```

### Rate limiting (in-memory, not env):
- Login: 10 req / 15 min per IP
- Global API: 200 req / min per IP

---

## 7. FLUTTER POS SCREENS & NAVIGATION

### Setup flow (no `setupComplete` key in SharedPreferences)
1. `RestaurantSelectionScreen` — searches restaurants, selects branch/restaurant, sets up SharedPreferences keys
2. `DeveloperPasswordScreen` — admin-only bypass using `AppConfig.devPassword = 'Asdfghjkl123@381672945'` (checked locally only, never sent to server)
3. `PinLoginScreen` — PIN entry → authenticates → routes to `AdminLayout` or `PosLayout`

### AdminLayout (role = ADMIN)
NavigationRail with 11 sections:
1. Dashboard (`DashboardScreen`)
2. Orders (`OrdersScreen`)
3. Products (`ProductsScreen`, `ProductFormScreen`)
4. Categories (`CategoriesScreen`)
5. Users (`UsersScreen`)
6. Reports (`ReportsScreen`)
7. Customers (`CustomersScreen`)
8. Areas (`AreasScreen`)
9. Drivers (`DriversScreen`)
10. Global Extras (`GlobalExtrasScreen`)
11. Settings (`SettingsScreen`)

### PosLayout (role = CASHIER)
- `MenuPanel` + `CartPanel` + optional `WebOrdersPanel`
- Connectivity watcher (checks every 5s)
- Socket connection for real-time updates
- Printer check every 30s
- `WebOrdersPanel` shown only when `PosProvider.showWebOrdersPanel` is true (server reachable AND acceptingWebOrders)

### POS-specific screens
- `AllOrdersScreen` — All orders with status filter
- `UnpaidOrdersScreen` — PICKUP_UNPAID orders awaiting payment; refreshes on `PosProvider.localOrdersVersion` change
- `WebOrdersPanel` — Incoming web orders panel
- `PrinterSettingsDialog` — Configure printers (USB/TCP/PDF)

---

## 8. FLUTTER POS SERVICES

### `PrintService` (`lib/services/print_service.dart`)
- Uses `pdf` + `printing` packages (NOT ESC/POS — PDF-based)
- Dispatcher routes to USB (Printing.directPrintPdf via Windows GDI), TCP (raw socket port 9100), or PDF (print-preview dialog)
- Cairo font loaded once per session for Arabic rendering
- Logo loaded from SharedPreferences key `logo_url` (base64 data URL)
- Restaurant info from SharedPreferences: `restaurant_name_ar`, `restaurant_name_en`, `restaurant_phone_numbers`
- Cash drawer kick uses Win32 spooler API (PowerShell script) for ESC/POS raw bytes — bypasses GDI
- Printer config cached in memory + SharedPreferences (`cached_printers_json`) for offline fallback
- Kitchen receipt: 58mm roll, 2 columns (qty + item), shows customer info only for DELIVERY and PICKUP_UNPAID
- Invoice receipt: 58mm roll, logo + name + phones + separator + order# + date + customer section + 4-column items table + totals + footer "شكراً لزيارتكم"
- Sizes named "سعر واحد" / "single price" / "default" are hidden on receipts

### `SocketService` (`lib/services/socket_service.dart`)
- Static class, single socket instance
- Connects to `ApiConstants.socketUrl` with query: `restaurantId`, `type`, `token`
- Reconnects up to 999 attempts, backoff max 30s
- Permanent callbacks (survive disconnect): `_permanentConnectCallbacks`, `_branchOrderCallbacks`, `_catalogSyncCallbacks`
- Temporary callbacks (cleared on disconnect): all order and status callbacks
- Key methods: `connect()`, `disconnect()`, `onConnect()`, `onDisconnect()`, `emit()`, `registerAsMainBranch()`, `registerAsBranch()`, `emitBranchOrder()`, `emitCatalogSync()`, `refreshToken()`

### `SyncService` (`lib/services/sync_service.dart`)
- Runs every 10s (exponential backoff: 10→20→40→80→160→300s cap)
- Push: processes `sync_queue` table, groups by entity, calls `_api.syncPush()`
- Pull: fetches changed records for: products, categories, customers, areas, drivers, global_extras
- Conflict resolution: "latest timestamp wins"; locally-completed+paid orders not overwritten
- `_retryPaidOrders()`: finds locally-paid orders with confirmed server_id and retries `markOrderPaid`
- `ordersChangedStream` fires whenever orders are added/updated from server sync

### `BackgroundSyncService` (`lib/services/background_sync_service.dart`)
- Runs every 5 minutes (timer + connectivity change trigger)
- Fetches pending web orders and saves to local SQLite
- Refreshes full catalog: products, categories, areas, customers, users
- Separate from `SyncService` (which pushes local changes)

### `BranchSyncService` (`lib/services/branch_sync_service.dart`)
- Manages branch-to-branch sync via Socket.IO
- Main branch: registers as `main_branch_room`, stores incoming `branch:order_received` events in `branch_orders` table
- Other branches: registers as `branch_{branchId}`, applies `catalog:sync` events to local SQLite
- Permanent listeners survive login/logout cycles
- `emitNewOrder()`: called after new order created on non-main branch — forwards to server
- `emitProductSync()`, `emitCategorySync()`, `emitAreaSync()`: called by admin when catalog changes

### `InitialSyncService` (`lib/services/initial_sync_service.dart`)
- Called on first login; pulls everything: restaurant, categories, products, extras, areas, customers, drivers, users, orders
- Purges stale server orders from local DB
- Fires `SyncService.notifyOrdersChanged()` after order sync

### `LocalAuthService` (`lib/services/local_auth_service.dart`)
- Cashier-only offline login via `OfflineDatabaseService.getUserByPin()`
- 8-hour session stored in SharedPreferences
- `tryAutoLogin()` called in `main()` before `runApp`
- `setFromSecureCredential()` sets user from `SecureCredentialsStore` match

### `SecureCredentialsStore` (`lib/services/secure_credentials_store.dart`)
- AES-256-CBC encrypted file at `<appDataDir>/offline_sessions_v1.enc`
- BCrypt PIN hashing, 15-day expiry per credential
- Does NOT delete on logout (survives logout cycles)
- Key: `SecureKeys.offlineSessions = 'offline_sessions_v1'`

### `ConnectivityService` (`lib/services/connectivity_service.dart`)
- `isOnline()` → GET `{baseUrl}/health`, 3-second timeout, true if status < 500

### `RestaurantApiService` (`lib/services/restaurant_api_service.dart`)
- Extends shared `ApiService`
- Uses Dio with 30s timeout
- Adds `X-Branch-ID` header for admin branch switching (set via `BranchProvider.setActiveBranchId()`)

### `LocalDatabase` (`lib/services/local_database.dart`)
- Thin wrapper over `OfflineDatabaseService`; adds migration for extra tables
- Manages: `sync_queue`, `branch_orders`, `sync_conflicts`, `local_serial_counter`, `web_order_counter`, `branch` table

### `PosLocalStorage` (`lib/services/pos_local_storage.dart`)
- SharedPreferences cache for: categories, products, areas, orders (as JSON strings)
- Lightweight; superseded by SQLite for most data; used for quick startup display

---

## 9. FLUTTER POS PROVIDERS

### `PosProvider` (`lib/providers/pos_provider.dart`)
- Owns: `areas`, `isLoading`, `isOnline`, `socketConnected`, `webOrdersBadge`, `unpaidOrdersBadge`, `isAcceptingWebOrders`, `isServerReachable`, `localOrdersVersion`
- `showWebOrdersPanel = isServerReachable && isAcceptingWebOrders`
- `notifyLocalOrderCreated()`: increments `localOrdersVersion` so `UnpaidOrdersScreen` refreshes immediately
- Loads areas from local SQLite first (offline-first), then syncs from server

### `ConnectionProvider` (`lib/providers/connection_provider.dart`)
- Listens to `SocketService.connectionStatus` stream
- Exposes `isConnected` to UI

### `SessionProvider` (`lib/providers/session_provider.dart`)
- Wraps `ApiService.openSession()` / `closeSession()`
- Exposes `currentSession`, `hasOpenSession`

### `UsersProvider` (`lib/providers/users_provider.dart`)
- Loads users from local SQLite first, then background refreshes from server
- CRUD methods: `createUser()`, `updateUser()`, `deleteUser()`, `resetUserPin()`
- Each write mirrors to local SQLite immediately

### `BranchProvider` (re-export from `package:quickserve_shared/providers/branch_provider.dart`)
- Manages the "active branch" for admin switching
- Calls `RestaurantApiService.setActiveBranchId()` which sets `X-Branch-ID` header

### Shared providers (from `quickserve_shared`):
- `AuthProvider` — Login state, JWT, user info
- `ProductsProvider` — Products list (loads from local SQLite)
- `OrdersProvider` — Orders list
- `CategoriesProvider`, `AreasProvider`, `CustomersProvider`, `DriversProvider`
- `CartProvider` — Active cart items, order building
- `GlobalExtrasProvider`, `SettingsProvider`, `TimeSettingsProvider`
- `MenuProvider`, `ThemeProvider`

---

## 10. LOCAL SQLITE SCHEMA

### Database file: `quickserve_offline.db` (version 11)
Managed by `OfflineDatabaseService` in `shared/lib/services/offline_database_service.dart`.

**Core tables (OfflineDatabaseService):**
```sql
restaurant     (id, slug, name, name_ar, is_active, accepting_web_orders, current_serial_number, last_synced)
category       (id, restaurant_id, name, name_ar, description, order_index, is_active)
product        (id, restaurant_id, category_id, name, name_ar, description, image_url, type, is_active, is_available)
product_size   (id, product_id, name, name_ar, price, sku, prep_time, is_available)
global_extra   (id, restaurant_id, name, name_ar, price, is_active)
product_extra_relation (product_id, extra_id) -- junction table
area           (id, restaurant_id, name, name_ar, delivery_fee, min_order, estimated_time, is_active)
customer       (id, restaurant_id, name, phone, total_orders, total_spent, first_order_at, last_order_at, last_modified)
customer_address (id, customer_id, area_id, address, building, floor, apartment, label, landmark, is_default)
driver         (id, restaurant_id, name, phone, is_active, total_deliveries, total_collected)
"user"         (id, restaurant_id, name, username, pin, role, is_active, branch_id, phone)
"order"        (id, local_id, restaurant_id, order_number, serial_number, simple_order_number,
                type, status, source, customer_id, customer_name, customer_phone, area_id,
                delivery_address, delivery_fee, subtotal, total, notes, table_number, driver_id,
                is_paid, is_printed, is_synced DEFAULT 0, last_modified, deleted)
```

**Extra tables (LocalDatabase migration):**
```sql
sync_queue       (id, entity, entity_id, local_id, server_id, sync_action, data, version,
                  last_modified, is_synced, retry_count, last_attempt, created_at, synced_at)
branch_orders    (id, order_number, source_branch_id, source_branch_name, customer_name, customer_phone,
                  delivery_address, items, subtotal, delivery_fee, total, order_type, status,
                  payment_status, is_from_web, is_deleted, table_number, updated_at, created_at,
                  accepted_at, completed_at, cashier_id, cashier_name)
sync_conflicts   (id, entity, local_id, server_id, local_data, server_data, resolved_at, created_at)
local_serial_counter  (branch_id PRIMARY KEY, counter, last_updated)  -- offline order numbers 1-1000
web_order_counter     (branch_id PRIMARY KEY, counter DEFAULT 999, last_updated)  -- WEB orders 1000-2000
branch           (id, restaurant_id, name, name_ar, slug, is_main, is_active)  -- device setup
```

---

## 11. STATE MANAGEMENT

All state management uses Flutter `provider` package. Providers are declared in `main.dart` with `MultiProvider`.

**POS provider tree (abbreviated):**
```
MultiProvider:
  RestaurantApiService
  AuthProvider
  BranchProvider (shared)
  ProductsProvider (shared)
  OrdersProvider (shared)
  CategoriesProvider (shared)
  AreasProvider (shared)
  CustomersProvider (shared)
  DriversProvider (shared)
  CartProvider (shared)
  GlobalExtrasProvider (shared)
  SettingsProvider (shared)
  TimeSettingsProvider (shared)
  PosProvider
  ConnectionProvider
  SessionProvider
  UsersProvider
```

---

## 12. FLUTTER POS DEPENDENCIES (pubspec.yaml)

```yaml
quickserve_shared: path: ../shared
provider: state management
http: simple HTTP requests
dio: HTTP client with interceptors (main API client)
uuid: UUID generation for offline order IDs
shared_preferences: key-value storage (sessions, settings, cached data)
socket_io_client: Socket.IO client
window_manager: Window title, min size (1024×768)
file_picker: File selection for uploads
fl_chart: Charts for dashboard/reports
connectivity_plus: Network connectivity detection
bcrypt: Local PIN hashing
encrypt: AES encryption for SecureCredentialsStore
sqflite_common_ffi: SQLite for Windows desktop
sqlite3_flutter_libs: SQLite native binaries
windows_printer: Windows printer enumeration
pdf: PDF document generation
printing: PDF printing + directPrintPdf
path_provider: App data directory
csv, excel, archive: Report export
```

---

## 13. FLUTTER WEB (CUSTOMER) SCREENS & ROUTES

**Router:** `go_router` with Arabic locale, light/dark theme.

| Route | Screen | Description |
|-------|--------|-------------|
| `/` | `RestaurantsListScreen` | List all active restaurants; shows accepting-web-orders status |
| `/restaurant/:slug` | `RestaurantMenuScreen` | Menu with unified categories + products; area selector; add to cart |
| `/restaurant/:slug/checkout` | `CheckoutScreen` | Customer info, area selection, delivery/pickup, order submission |
| `/order/:orderId?slug=X` | `OrderConfirmationScreen` | Real-time order tracking via socket |

**Providers:**
- `CustomerThemeProvider` — Light/dark theme
- `RestaurantsProvider` — Restaurant list
- `RestaurantMenuProvider` — Menu for a restaurant (categories, products, areas)
- `CartProvider` (shared) — Cart items
- `CheckoutProvider` — Checkout form state, order submission

**Services:**
- `CustomerApiService` — Dio HTTP client wrapping customer-web endpoints
- `CustomerSocketService` — Connects as `type='customer'` with `orderId` query param; listens for `web_order:status`, `web_order:accepted`, `web_order:rejected`, `web_order:completed`, `order:cancelled`

---

## 14. FLUTTER WEB DEPENDENCIES (pubspec.yaml)

```yaml
quickserve_shared: path: ../shared
provider: state management
dio: HTTP client
shared_preferences: user preferences
socket_io_client: real-time order tracking
go_router: navigation/routing
flutter_localizations: Arabic locale support
```

---

## 15. SHARED MODELS & CONSTANTS

### Key constants (`shared/lib/utils/constants.dart`)
```dart
ApiConstants.baseUrl    = 'http://localhost:4000/api'
ApiConstants.socketUrl  = 'http://localhost:4000'
AppConstants.currencySymbol   = 'ج.م'
AppConstants.taxPercentage    = 0.0
AppConstants.hallOrderCustomerName = 'اوردر صاله'
```

### Key config (`restaurant_system/lib/config/app_config.dart`)
```dart
AppConfig.devPassword = 'Asdfghjkl123@381672945'  // LOCAL only — never sent to server

StorageKeys:
  setupComplete, restaurantId, restaurantName, restaurantSlug,
  branchId, branchName, branchSlug, mainBranchId

SecureKeys.offlineSessions = 'offline_sessions_v1'
```

### Shared models summary
- `Order` — Full order with items, extras, customer info, status
- `OrderItem` — Product line in an order (productName, sizeName, quantity, unitPrice, totalPrice, extras, notes)
- `OrderItemExtra` — Extra added to an order item
- `Product` — id, name, nameAr, type (FIXED|WEIGHTED), categoryId, sizes, extras, cost, prepTime
- `ProductSize` — id, productId, name, nameAr, price, cost, sku, isDefault
- `Category` — id, name, nameAr, sortOrder, imageUrl, isActive
- `GlobalExtra` — id, name, nameAr, price, isActive
- `Customer` — id, phone, name, totalOrders, totalSpent
- `Area` — id, name, nameAr, deliveryFee, minOrder, estimatedTime, isActive
- `Driver` — id, name, phone, isActive, totalDeliveries
- `User` — id, name, username, pin, role (CASHIER|ADMIN), isActive, branchId
- `CashierSession` — id, openedAt, openingBalance, closedAt, closingBalance, status (OPEN|CLOSED)
- `WebOrder` — id, orderNumber, status (PENDING|ACCEPTED|REJECTED|COMPLETED|CANCELLED|TRANSFERRED), items (List<WebOrderItem>), customerPhone, customerName, orderType, areaId, deliveryFee, subtotal, total
- `WebOrderItem` — productId, productName, sizeId, sizeName, quantity, unitPrice, totalPrice, extras
- `CartItemModel` — Local cart item (product + size + quantity + extras)
- `DisplayProduct` — UI-ready product with computed price

### RestaurantInfo (api_service.dart)
`id, name, nameAr, nameEn, slug, isActive, acceptingWebOrders, logoUrl, phoneNumbers (JSON array string)`

---

## 16. ARCHITECTURE & EDITING RULES

### Where to edit
- **Flutter POS:** ALL edits inside `D:\pos resturant\restaurant_system\lib\`
- **Backend:** ALL edits inside `D:\pos resturant\backend\src\`
- **Flutter Web:** ALL edits inside `D:\pos resturant\customer_Web\lib\`
- **Shared:** ALL edits inside `D:\pos resturant\shared\lib\`
- **NEVER** edit `D:\pos resturant\restaurant_system\.claude\worktrees\*` — these are isolated agent worktrees
- **NEVER** create temp files or copies

### Before every Flutter POS edit
Confirm file path starts with: `D:\pos resturant\restaurant_system\lib\`

### After editing print/receipt code
A full rebuild is required — hot reload does NOT apply to a compiled .exe:
```
cd D:\pos resturant\restaurant_system
flutter build windows --release
```

### Order type values (exact strings used in DB and code)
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
1. Admin has enabled it in the branch settings (`Branch.acceptingWebOrders = true`)
2. AND the POS is currently connected (`BranchStatus.isPosConnected = true`)

### Auth middleware
- `requireAuth`: extracts Bearer token, admin can switch branch via `X-Branch-ID` header
- `requireAdmin`: same + enforces role = ADMIN
- `optionalAuth`: sets user if token present, doesn't block unauthenticated requests

---

## 17. COMMON COMMANDS & KNOWN PATTERNS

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
flutter build windows --release       # required after any print/UI code change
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
- **Server stores orders permanently.** The `WebOrder` table is temporary relay only. When accepted/rejected, a permanent `Order` record is created.
- **Print service uses PDF, not raw ESC/POS.** Exception: cash drawer kick uses raw ESC/POS bytes via PowerShell Win32 spooler.
- **Offline order IDs:** UUID v4 generated locally. Stored as `offlineId` on the server. Sync maps `local_id → server_id` in `sync_queue`.
- **PIN migration:** Login endpoint auto-upgrades plain-text PINs to bcrypt on first successful login.
- **CORS:** `CORS_ORIGIN="*"` in dev — do not use wildcard in production.
- **Size display:** Sizes named "سعر واحد", "single price", "default", "one size", "one price" are hidden on receipts.
- **Customer placeholder:** Phone `0000000000` and name "عميل نقد" / "cash customer" are placeholders — hidden from receipts.
- **Serial number:** Format `#N-DDMM`, daily reset, max 1000/day, generated inside atomic DB transaction.
- **Arabic font:** Cairo (Regular + Bold) loaded once per session via `PdfGoogleFonts`.
- **Receipt paper:** 58mm thermal roll (`PdfPageFormat(58 * PdfPageFormat.mm, double.infinity)`).
- **Admin branch switch:** Send `X-Branch-ID: <branchId>` header. Only valid for ADMIN role.
- **`hallOrderCustomerName = 'اوردر صاله'`** used for DINE_IN orders without a named customer.
- **`localOrdersVersion`** in `PosProvider` is incremented immediately after local DB write so `UnpaidOrdersScreen` refreshes without waiting for the 10s sync cycle.
- **`BackgroundSyncService`** runs every 5 min; `SyncService` runs every 10s. They serve different purposes — background handles catalog pull, sync handles push queue.
- **`BranchSyncService`** permanent callbacks survive `SocketService.disconnect()` — intentional, so branch registration re-fires on reconnect after re-login.
