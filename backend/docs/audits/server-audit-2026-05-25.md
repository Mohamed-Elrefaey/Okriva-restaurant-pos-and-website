================================================================================
SERVER AUDIT REPORT - QuickServe
Report Date:     2026-05-25 07:50 UTC
Server URL:      http://localhost:4000  (PORT=4000 in .env)
Database Type:   SQLite  (file:./prisma/dev.db)
Database Status: ⚠️ Needs Attention
================================================================================

SECTION 1: DATABASE OVERVIEW

Database file:           prisma/dev.db
Database size (file):    1.39 MB  (1,454,080 bytes)
Number of tables:        25  (24 model tables + 1 Prisma implicit join table)
Total records (all):     247
Migrations in sync:      No — schema managed via `prisma db push`, no migration
                         history exists in prisma/migrations/.
                         `prisma migrate status` reports: "No migration found —
                         database is not managed by Prisma Migrate."
Last backup:             Not configured. No backup scripts, cron jobs, or
                         env variables related to backup found.
Health status:           ⚠️ Warning  (stale ACCEPTED orders, missing backup,
                         security items — see Sections 6 and 10)

Note on table sizes: SQLite does not expose per-table storage sizes via
standard PRAGMA in the same way PostgreSQL does. All size figures show the
total DB file (1.39 MB). Per-table byte estimates are unavailable.

================================================================================
SECTION 2: TABLES SUMMARY

┌──────────────────────┬──────────┬───────────────┬──────────────────────┬──────────┐
│ Table                │ Rows     │ Size (MB)     │ Last Insert (UTC)    │ Status   │
├──────────────────────┼──────────┼───────────────┼──────────────────────┼──────────┤
│ Restaurant           │ 1        │ —             │ 2026-05-14 17:27     │ ✅       │
│ Branch               │ 1        │ —             │ 2026-05-14 17:27     │ ✅       │
│ User                 │ 2        │ —             │ 2026-05-16 07:13     │ ✅       │
│ Category             │ 9        │ —             │ 2026-05-19 05:49     │ ✅       │
│ Product              │ 64       │ —             │ 2026-05-19 05:53     │ ✅       │
│ ProductSize          │ 86       │ —             │ 2026-05-19 05:53     │ ✅       │
│ GlobalExtra          │ 10       │ —             │ 2026-05-15 20:36     │ ✅       │
│ Area                 │ 2        │ —             │ 2026-05-14 17:27     │ ✅       │
│ Customer             │ 5        │ —             │ 2026-05-24 10:58     │ ⚠️       │
│ CustomerAddress      │ 10       │ —             │ 2026-05-24 18:50     │ ✅       │
│ Driver               │ 1        │ —             │ 2026-05-16 15:56     │ ✅       │
│ DriverDelivery       │ 0        │ —             │ no rows              │ ✅       │
│ Order                │ 5        │ —             │ 2026-05-25 07:02     │ ⚠️       │
│ OrderItem            │ 16       │ —             │ 2026-05-25 07:02     │ ✅       │
│ OrderItemExtra       │ 0        │ —             │ no rows              │ ✅       │
│ OrderPrint           │ 6        │ —             │ unavailable *        │ ✅       │
│ OrderActionLog       │ 0        │ —             │ unavailable *        │ ✅       │
│ CashierSession       │ 0        │ —             │ no rows              │ ⚠️       │
│ Printer              │ 3        │ —             │ 2026-05-18 13:50     │ ✅       │
│ WebOrder             │ 16       │ —             │ 2026-05-24 18:50     │ ⚠️       │
│ SyncLog              │ 0        │ —             │ no rows              │ ✅       │
│ SyncMetadata         │ 7        │ —             │ 2026-05-25 07:13     │ ✅       │
│ BranchStatus         │ 1        │ —             │ 2026-05-14 17:27     │ ✅       │
│ OfflineUserCache     │ 2        │ —             │ 2026-05-16 10:21     │ ✅       │
│ _ProductExtras       │ 0        │ —             │ no rows              │ ⚠️       │
└──────────────────────┴──────────┴───────────────┴──────────────────────┴──────────┘

* OrderPrint and OrderActionLog use a `printedAt`/`timestamp` column, not
  `createdAt` — unavailable via the generic MAX(createdAt) query.

================================================================================
SECTION 3A: RESTAURANT & BRANCH DETAILS

Restaurant:
  Name:   qasr elsham
  Slug:   qasr-elsham
  Active: Yes

Branch (1 total):
  Name:              qasr elsham - الفرع الرئيسي
  Slug:              qasr-elsham-main
  Is Main:           Yes
  Is Active:         Yes
  Accepting Web:     No  ← web orders disabled at branch level
  POS Connected:     Yes (last connection: 2026-05-25 07:07 UTC)
  Serial Number:     in use (via branch.currentSerialNumber)

================================================================================
SECTION 3B: USERS

Total:   2
┌─────────────────────┬──────────┬────────┬──────────┐
│ Name                │ Role     │ Active │ PIN Hash │
├─────────────────────┼──────────┼────────┼──────────┤
│ احمد ابو جوري       │ admin    │ Yes    │ bcrypt ✅ │
│ محمد                │ CASHIER  │ Yes    │ bcrypt ✅ │
└─────────────────────┴──────────┴────────┴──────────┘

Note: Role values are inconsistent — admin is stored lowercase ("admin"),
cashier stored uppercase ("CASHIER"). This may cause role checks that do a
case-sensitive comparison to behave unexpectedly.

CashierSessions: 0 rows — no cashier session has ever been opened.

================================================================================
SECTION 3C: CATALOG

Categories:  9 total / 9 active / 0 inactive
Products:    64 total / 64 active / 0 inactive
             All 64 products have at least one ProductSize configured.
             0 products without a category.
ProductSize: 86 total (avg 1.34 sizes per product)
GlobalExtra: 10 total / 10 active
             _ProductExtras join table: 0 rows — no extras have been linked
             to any product yet.

================================================================================
SECTION 3D: ORDERS ANALYSIS

Total Orders (Order table):    5
Total WebOrders:              16

── Order table ──────────────────────────────────────────────────────────────────
By Status:    ACCEPTED 5
By Type:      DINE_IN 2  |  PICKUP_UNPAID 2  |  DELIVERY 1
By Source:    POS 5
By Payment:   paid 0  |  unpaid 5

Date Buckets (all 5 orders are from today 2026-05-25):
  Today (2026-05-25):    5
  Last 7 days:           5
  Last 30 days:          5
  This year (2026):      5

Order date range: 2026-05-25 06:47 – 2026-05-25 07:02 UTC
  (All 5 orders were created within a 15-minute window today)

⚠️  All 5 orders are in ACCEPTED status and none are paid. These are likely
    live active orders or test orders that were never completed.

Revenue (paid orders only):
  Total revenue:        0.00 ج.م  (no paid orders)
  Revenue (all orders): 2,475.00 ج.م  (if all current orders are paid)
  Average order value:  495.00 ج.م
  Total delivery fees:  15.00 ج.م
  Total discounts:      0.00 ج.م

── WebOrder table ───────────────────────────────────────────────────────────────
By Status:  ACCEPTED 13  |  REJECTED 3

Date Buckets:
  Today:        0
  Last 7 days:  5
  Last 30 days: 16

Note: WebOrder is a staging table. Accepted web orders are transferred to the
main Order table. The 13 ACCEPTED web orders may have corresponding entries
in the Order table (which has only 5 rows — possible gap if transfers were
partial or not all ran through the system yet).

================================================================================
SECTION 3E: PRODUCTS ANALYSIS

Total / Active / Inactive: 64 / 64 / 0
Products never sold (no matching OrderItem): 59 of 64  (92%)

Top 5 Best-Selling Products (by quantity — only 5 test orders in DB):
┌──────────────────────────────┬────────────┬────────────────┐
│ Product                      │ Qty Sold   │ Revenue (ج.م)  │
├──────────────────────────────┼────────────┼────────────────┤
│ وجبة فرخة كاملة              │ 4          │ 1,200.00       │
│ وجبة شيش                    │ 4          │ 480.00         │
│ شوي و تتبيل                  │ 4          │ 220.00         │
│ وجبة نص فرخة                 │ 3          │ 450.00         │
│ وجبة كريسبي                  │ 1          │ 110.00         │
└──────────────────────────────┴────────────┴────────────────┘

Note: Only 5 orders exist in the DB (all from today), so sales figures
represent a very small sample. The 59 "never sold" count will drop
significantly as real orders accumulate.

================================================================================
SECTION 3F: CUSTOMERS ANALYSIS

Total customers:                   5
With at least one order:           3
With at least one address:         2  (2 distinct customers have addresses)
New (last 30 days):                5  (all customers created in last 30 days)
Repeat (totalOrders > 1):          3

⚠️  DENORMALIZATION DRIFT — Customer stats do not match Order table:
    The Customer.totalOrders / totalSpent counters are cached denormalized
    values updated per-order-create. However, the Order table has only 5
    rows (all created today, all ACCEPTED/unpaid). The top customer shows
    71 orders / 19,110 ج.م spent — far exceeding the 5 orders present.
    This indicates orders were deleted from the Order table without
    resetting the counter, or stats were loaded from an earlier database.

Duplicate customers by phone:      0

Top Customers by totalSpent counter (may not reflect actual Order table):
┌────────────────────────┬────────────┬───────────┬──────────────────┐
│ Customer               │ Phone      │ Orders *  │ Total Spent *    │
├────────────────────────┼────────────┼───────────┼──────────────────┤
│ محمد الرفاعي           │ 011005×××  │ 71        │ 19,110 ج.م       │
│ محمد الرفاعي           │ 015558×××  │ 33        │ 10,885 ج.م       │
│ احمد الرفاعي           │ 012807×××  │ 2         │ 600 ج.م          │
│ عميل نقدي (walk-in)    │ 0000000000 │ 0         │ 0                │
│ (unnamed — empty phone)│ ""         │ 0         │ 0                │
└────────────────────────┴────────────┴───────────┴──────────────────┘
* = cached counter, not derived from current Order table

================================================================================
SECTION 3G: DRIVERS & AREAS

Drivers:  1 total / 1 active
Areas:    2 total / 2 active

Printers (3 total):
┌──────────────────────────────┬──────────┬──────────────┬──────────┬──────────┐
│ Name                         │ Type     │ Connection   │ Default  │ Active   │
├──────────────────────────────┼──────────┼──────────────┼──────────┼──────────┤
│ XP-80C (copy 1)              │ BOTH     │ USB          │ Yes      │ Yes      │
│ HP LaserJet Pro P1102        │ INVOICE  │ WINDOWS      │ Yes ⚠️   │ No       │
│ OneNote (Desktop)            │ INVOICE  │ WINDOWS      │ No       │ No       │
└──────────────────────────────┴──────────┴──────────────┴──────────┴──────────┘
⚠️  Two printers are marked as isDefault=true. Only one default per type
    should be set.

================================================================================
SECTION 3H: SYNC QUEUE STATUS

sync_queue table:  Not found in schema — skipped.

SyncMetadata (entity sync timestamps — last successful server pull):
┌────────────────┬──────────────────────────────┐
│ Entity         │ Last Sync At (UTC)           │
├────────────────┼──────────────────────────────┤
│ orders         │ 2026-05-25 07:13:13          │
│ products       │ 2026-05-25 07:13:13          │
│ categories     │ 2026-05-25 07:13:13          │
│ customers      │ 2026-05-25 07:13:13          │
│ areas          │ 2026-05-25 07:13:13          │
│ drivers        │ 2026-05-25 07:13:13          │
│ global_extras  │ 2026-05-25 07:13:13          │
└────────────────┴──────────────────────────────┘
All 7 entities synced today. SyncLog: 0 rows (no errors logged).

================================================================================
SECTION 4: DATA INTEGRITY

┌──────────────────────────────────────────────┬────────┬────────────────────────────────────────────┐
│ Check                                        │ Count  │ Status                                     │
├──────────────────────────────────────────────┼────────┼────────────────────────────────────────────┤
│ Orders with zero items                       │ 0      │ ✅ Clean                                   │
│ Orphaned OrderItems (no parent Order)        │ 0      │ ✅ Clean                                   │
│ Orphaned OrderItemExtras (no parent Item)    │ 0      │ ✅ Clean                                   │
│ Products without category                   │ 0      │ ✅ Clean                                   │
│ Negative product prices                      │ 0      │ ✅ Clean                                   │
│ Negative order item quantities               │ 0      │ ✅ Clean                                   │
│ Future-dated orders (createdAt > now+1h)     │ 0      │ ✅ Clean                                   │
│ Orders with NULL/empty customerPhone         │ 2      │ ⚠️ 2 orders missing phone                  │
│ Orders with NULL or negative total           │ 0      │ ✅ Clean                                   │
│ Orphaned CustomerAddresses                   │ 0      │ ✅ Clean                                   │
│ Users with empty PIN                         │ 0      │ ✅ Clean                                   │
│ OrderItems referencing deleted products      │ 0      │ ✅ Clean                                   │
│ Duplicate customers (same phone)             │ 0      │ ✅ Clean                                   │
│ Customer with empty/null phone               │ 1      │ ⚠️ 1 customer record has phone=""          │
│ Customer stats vs Order table mismatch       │ —      │ ⚠️ Denormalization drift (see Section 3F)  │
│ Users with inconsistent role casing          │ 1      │ ⚠️ "admin" vs "CASHIER" — mixed case       │
│ Printers with multiple isDefault=true        │ 2      │ ⚠️ 2 printers marked default               │
│ Products not linked to any extra (_join=0)   │ 64     │ ℹ️ No product-extra assignments yet        │
└──────────────────────────────────────────────┴────────┴────────────────────────────────────────────┘

Detail — Orders with NULL/empty customerPhone (2):
  These 2 orders exist in the Order table with customerPhone="" or NULL.
  All 5 current orders are of POS origin. Likely created via a code path
  that didn't enforce the phone field (e.g. DINE_IN orders before the
  hall-order default was added).

================================================================================
SECTION 5: STORAGE STATISTICS

Total DB size: 1.39 MB  (SQLite single file)
Theoretical capacity: No hard limit imposed. SQLite can grow to ~281 TB.

Per-table storage: unavailable in SQLite without ANALYZE + page-count
heuristics. The entire DB (1.39 MB) is modest and well within normal range
for the data volume (247 rows total).

Index inventory (from schema):
  Order:          7 indexes (branchId, status, type, createdAt, customerId,
                             sessionId, updatedAt) + primary key + unique(orderNumber)
  Branch:         restaurantId + slug (unique) + primary key
  WebOrder:       branchId, status, orderNumber, createdAt + primary key
  Driver:         branchId, isActive + primary key
  DriverDelivery: driverId, orderId (unique), status + primary key
  SyncMetadata:   branchId + unique(branchId,entity) + primary key
  OrderActionLog: orderId, timestamp + primary key
  Others:         primary key only

The Order table is the most index-heavy (9 indexes) and is the right table
to index given it will hold the most rows in production. No over-indexing
detected for current data volume.

================================================================================
SECTION 6: API ENDPOINT INVENTORY

Total route files: 36
Authentication middleware: requireAuth (any valid token), requireAdmin (admin role only)

── PUBLIC endpoints (no auth required) ─────────────────────────────────────────

Resource: Auth
  POST /api/auth/login           (rate-limited: 10/15min per IP)
  POST /api/auth/logout
  GET  /api/auth/me

Resource: Catalog (read-only, public by design)
  GET  /api/products/*
  GET  /api/categories/*
  GET  /api/areas/*
  GET  /api/global-extras/*

Resource: Restaurant / Branch info
  GET  /api/restaurant/*
  GET  /api/restaurants/*
  GET  /api/restaurants/active
  GET  /api/restaurants/by-slug/:slug
  GET  /api/dev/restaurants/:slug/branches

Resource: Customer-facing (web ordering)
  GET  /api/customer/*              (menu, availability, area lookup)
  GET  /api/web-orders/*
  POST /api/web-orders/*            (place web order — no auth)

Resource: Inline public routes (registered directly in index.ts)
  GET  /api/orders/customer/:phone  ⚠️ PUBLIC — returns last 20 orders for
                                        any phone number, no auth required
  POST /api/orders/web              ⚠️ PUBLIC — creates Order record directly

Resource: Branches (catalog)
  GET  /api/branches/*
  GET  /api/branches/:id/products
  GET  /api/branches/:id/categories
  GET  /api/branches/:id/extras
  GET  /api/branches/:id/areas
  GET  /api/branches/:id/customers  ⚠️ Customer list accessible without auth
  GET  /api/branches/:id/drivers    ⚠️ Driver list accessible without auth

Resource: Upload (no auth)
  POST /api/categories              ⚠️ categoryUploadRoutes mounted with no
  POST /api/products                    auth — bulk import is unprotected

Resource: Dev / Dashboard (local only by convention, no auth)
  GET  /                            (dev dashboard)
  GET  /api/dev/*

── PROTECTED endpoints (requireAuth) ────────────────────────────────────────────

Resource: Orders
  GET    /api/orders
  GET    /api/orders/:id
  POST   /api/orders                (create POS order)
  POST   /api/orders/:id/accept
  POST   /api/orders/:id/reject
  PATCH  /api/orders/:id/status
  PATCH  /api/orders/:id/pay
  POST   /api/orders/:id/mark-paid
  POST   /api/orders/:id/assign-driver
  POST   /api/orders/:id/cash-collected
  POST   /api/orders/:id/collect-cash
  POST   /api/orders/:id/complete-collection
  PUT    /api/orders/:id
  PATCH  /api/orders/:id/print
  PATCH  /api/orders/:id/printed

Resource: Customers, Printers, Offline, Drivers, Sync
  /api/customers/*       (requireAuth)
  /api/printers/*        (requireAuth)
  /api/offline/*         (requireAuth)
  /api/drivers/*         (requireAuth)
  /api/sync/*            (requireAuth)

── ADMIN-ONLY endpoints (requireAdmin) ──────────────────────────────────────────
  DELETE /api/orders/:id
  /api/users/*
  /api/sessions/*
  /api/reports/*
  /api/reports/export/*

Routes without auth requiring attention: 8 flagged above (⚠️)

================================================================================
SECTION 7: SECURITY AUDIT

JWT_SECRET:
  Value in .env:  "quickserve_jwt_secret_key_2024"
  Length:         30 characters
  Randomness:     ❌ WEAK — human-readable, contains year "2024", entirely
                  predictable. Should be a random 64-char hex string.
  Fallback in auth.ts:  "quickserve_secret_key_2024" (also weak — if .env
                  is missing, the fallback is used silently).
  Status:         ❌ CRITICAL — replace with cryptographically random secret

CORS_ORIGIN:
  Value in .env:  "*"
  Behavior:       Wildcard — any origin is allowed to make credentialed
                  requests to the API.
  Production risk: HIGH — any website can call the API from a browser.
  Status:         ⚠️ WARNING — restrict to specific domains before production

Rate Limiting:
  Login endpoint (/api/auth/login):  ✅ Custom in-memory limiter
                                     (10 attempts / 15 min / IP)
  All other endpoints:               ❌ No rate limiting
  Global rate limiter (express-rate-limit): Not installed/used
  Status:         ⚠️ WARNING — add global rate limiter before production

PIN Hashing:
  Algorithm:  bcrypt ($2a variant)
  Hash length: 60 characters (correct bcrypt output)
  Both users confirmed bcrypt-hashed. No plaintext PINs detected.
  Status:     ✅ Secure

HTTPS / SSL:
  Server uses `http.createServer(app)` — no TLS.
  No HTTPS redirect middleware found.
  No SSL certificate config in .env or index.ts.
  Status:     ⚠️ WARNING — deploy behind a TLS-terminating reverse proxy
              (nginx/Caddy) before exposing to the internet

Sensitive data in logs:
  auth.ts (line 81/87): Logs "No token" and "Invalid token" in non-production.
  index.ts auth.ts (line 112): Logs userId + role + branchId on every request
                               in non-production — acceptable for dev, ensure
                               NODE_ENV=production in prod to suppress.
  No passwords, PINs, or raw tokens logged.
  Status:     ✅ No sensitive data exposed in production mode

Category/Product upload routes:
  `POST /api/categories` and `POST /api/products` are mounted via
  categoryUploadRoutes / productUploadRoutes WITHOUT requireAuth.
  If these routes accept file uploads or bulk data, they are an unprotected
  write surface.
  Status:     ⚠️ WARNING — verify and add requireAuth to upload routes

================================================================================
SECTION 8: RECOMMENDATIONS

Ordered by severity:

[CRITICAL]
1. Replace JWT_SECRET with a cryptographically random 64-char secret.
   Current value "quickserve_jwt_secret_key_2024" is guessable.
   Run: node -e "console.log(require('crypto').randomBytes(64).toString('hex'))"
   and store the output in .env.

[HIGH]
2. Switch from `prisma db push` to `prisma migrate dev` and maintain a
   migration history. Without migrations, schema changes are irreversible
   and there is no rollback path. Baseline the current schema immediately:
   `npx prisma migrate diff --from-empty --to-schema-datamodel prisma/schema.prisma --script`

3. Implement automated database backups. The single dev.db file is the
   only copy of all production data. A scheduled backup (cron + copy to
   S3/external) should be set up before going live.

4. Authenticate the category and product upload routes. Both
   `/api/categories` (upload path) and `/api/products` (upload path) are
   currently mounted without requireAuth.

5. Restrict CORS_ORIGIN. Replace "*" with the specific domain(s) of the
   web customer portal and admin panel.

[MEDIUM]
6. Fix customer with empty phone (id: cmpjedo8q0009vn8rr3sga1t9).
   phone="" will cause issues in phone-based lookup routes. Either assign
   the walk-in sentinel (0000000000) or delete if unused.

7. Unify user role casing. admin stored as "admin", cashier as "CASHIER".
   Standardize to UPPER_CASE ("ADMIN") and update any case-sensitive role
   checks. The `requireAdmin` middleware does `.toLowerCase()` comparison
   so it works, but it is fragile.

8. Add a global rate limiter using express-rate-limit for all API routes
   (not just login). Suggested: 200 req/min per IP for general endpoints.

9. Add TLS. Deploy behind nginx or Caddy with a Let's Encrypt certificate
   before exposing the server to the internet.

10. Fix the 2 orders with empty customerPhone. Review if these DINE_IN
    orders are expected to have no phone, and update the order creation
    path to populate "0000000000" or the table number as a fallback.

11. Address the customer denormalization drift. Customer.totalOrders and
    totalSpent counters exceed actual Order table counts significantly.
    Either add a reconciliation script or replace cached counters with
    real-time aggregated queries.

[LOW]
12. Clean up duplicate isDefault=true printers. Only XP-80C (USB) should
    be default. Set HP LaserJet isDefault=false.

13. Assign product extras. The _ProductExtras join table has 0 rows, meaning
    all 10 GlobalExtras are defined but not linked to any product. Link them
    via the admin panel to make them available to customers.

14. Address the 13 WebOrders in ACCEPTED status with no corresponding
    transfer to the Order table (only 5 Orders total, all POS). Verify
    whether the transfer pipeline ran and if these web orders need manual
    processing.

15. Open a cashier session before taking orders (CashierSession table: 0
    rows). If session management is enforced, orders created without a
    session (sessionId=null) may cause reporting gaps.

================================================================================
SECTION 9: APPENDIX

Query script used:   backend/audit_run.js  (deleted after use)
Results JSON:        backend/audit_results.json  (deleted after use)

Errors encountered during audit:
  - SQLite `SUM(length(hex(*)))` syntax returned 0 for all tables —
    per-table byte sizes unavailable; total file size used instead.
  - `strftime('%Y', createdAt)` returned incorrect results because Prisma
    stores DateTime as INTEGER (Unix ms). Corrected with parameterized
    timestamp comparison in follow-up queries.
  - `MAX(createdAt)` on OrderPrint (uses `printedAt`), CashierSession,
    SyncLog, SyncMetadata, and OrderActionLog returned "unavailable" —
    those tables use different or no `createdAt` column name.

Tables in schema analyzed:  All 24 model tables + 1 join table (_ProductExtras).
Tables not found / skipped: sync_queue — does not exist in schema. ✅ Confirmed.

================================================================================
