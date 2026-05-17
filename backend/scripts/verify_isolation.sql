-- ════════════════════════════════════════════════════════════════════════════
--  QuickServe — Data Isolation Verification Queries
--  Run in Prisma Studio (npx prisma studio) or any SQLite client.
--  Every query must return rows ONLY for known branchIds — no NULL branchIds,
--  no cross-branch sharing.
-- ════════════════════════════════════════════════════════════════════════════

-- ── 0. Restaurant & Branch overview ─────────────────────────────────────────
SELECT r.nameAr AS restaurant, r.slug AS restaurant_slug,
       b.nameAr AS branch, b.slug AS branch_slug,
       b.isMain, b.isActive, b.acceptingWebOrders
FROM   Restaurant r
JOIN   Branch b ON b.restaurantId = r.id
ORDER  BY b.isMain DESC, b.name;

-- ── 1. Users — cashiers must each be bound to a single branch ────────────────
SELECT u.name, u.role, u.pin, b.nameAr AS branch, b.slug
FROM   User u
JOIN   Branch b ON u.branchId = b.id
ORDER  BY u.role DESC, b.name;

-- EXPECTED:
--   1111  admin    مدير قصر الشام       qasr-main
--   2222  cashier  كاشير الفرع الرئيسي  qasr-main
--   3333  cashier  كاشير فرع المعادي    qasr-maadi
--   4444  cashier  كاشير فرع مدينة نصر qasr-nascity

-- ── 2. Categories per branch ─────────────────────────────────────────────────
SELECT b.nameAr AS branch, COUNT(*) AS category_count
FROM   Category c
JOIN   Branch b ON c.branchId = b.id
GROUP  BY c.branchId, b.nameAr
ORDER  BY b.name;
-- EXPECTED: Main→3  Maadi→4  NasrCity→3

-- Guard: categories with no branchId (must return 0 rows)
SELECT COUNT(*) AS orphan_categories FROM Category WHERE branchId IS NULL OR branchId = '';

-- ── 3. Products per branch ───────────────────────────────────────────────────
SELECT b.nameAr AS branch, p.nameAr AS product, p.basePrice
FROM   Product p
JOIN   Branch b ON p.branchId = b.id
ORDER  BY b.name, p.nameAr;
-- EXPECTED: 3 rows per branch, NO product appears in more than one branch

-- Count per branch
SELECT b.nameAr AS branch, COUNT(*) AS product_count
FROM   Product p
JOIN   Branch b ON p.branchId = b.id
GROUP  BY p.branchId, b.nameAr;
-- EXPECTED: Main→3  Maadi→3  NasrCity→3

-- Guard: products with no branchId
SELECT COUNT(*) AS orphan_products FROM Product WHERE branchId IS NULL OR branchId = '';

-- ── 4. Areas per branch ──────────────────────────────────────────────────────
SELECT b.nameAr AS branch, a.nameAr AS area, a.deliveryFee
FROM   Area a
JOIN   Branch b ON a.branchId = b.id
ORDER  BY b.name, a.nameAr;
-- EXPECTED: 2 areas per branch, all different

SELECT b.nameAr AS branch, COUNT(*) AS area_count
FROM   Area a
JOIN   Branch b ON a.branchId = b.id
GROUP  BY a.branchId, b.nameAr;
-- EXPECTED: 2 | 2 | 2

-- ── 5. Customers per branch ──────────────────────────────────────────────────
SELECT b.nameAr AS branch, c.name, c.phone
FROM   Customer c
JOIN   Branch b ON c.branchId = b.id
ORDER  BY b.name;
-- EXPECTED: 2 per branch, phones are unique within each branch

SELECT b.nameAr AS branch, COUNT(*) AS customer_count
FROM   Customer c
JOIN   Branch b ON c.branchId = b.id
GROUP  BY c.branchId, b.nameAr;
-- EXPECTED: 2 | 2 | 2

-- Guard: customers without branchId
SELECT COUNT(*) AS orphan_customers FROM Customer WHERE branchId IS NULL OR branchId = '';

-- ── 6. Orders per branch ─────────────────────────────────────────────────────
SELECT b.nameAr AS branch, COUNT(*) AS order_count, SUM(o.total) AS revenue
FROM   "Order" o
JOIN   Branch b ON o.branchId = b.id
GROUP  BY o.branchId, b.nameAr;
-- EXPECTED: 3 orders per branch

-- Guard: orders without branchId
SELECT COUNT(*) AS orphan_orders FROM "Order" WHERE branchId IS NULL OR branchId = '';

-- ── 7. Drivers per branch ────────────────────────────────────────────────────
SELECT b.nameAr AS branch, d.name AS driver, d.phone
FROM   Driver d
JOIN   Branch b ON d.branchId = b.id
ORDER  BY b.name;
-- EXPECTED: 2 drivers per branch (6 total), all different phones

SELECT COUNT(*) AS orphan_drivers FROM Driver WHERE branchId IS NULL OR branchId = '';

-- ── 8. Global extras per branch ──────────────────────────────────────────────
SELECT b.nameAr AS branch, g.nameAr AS extra, g.price
FROM   GlobalExtra g
JOIN   Branch b ON g.branchId = b.id
ORDER  BY b.name;
-- EXPECTED: 1 extra per branch, different names

SELECT COUNT(*) AS orphan_extras FROM GlobalExtra WHERE branchId IS NULL OR branchId = '';

-- ── 9. CROSS-BRANCH LEAKAGE TEST ─────────────────────────────────────────────
-- Any product whose branchId differs from its category's branchId → isolation bug
SELECT p.nameAr AS product, p.branchId AS product_branch,
       c.nameAr AS category, c.branchId AS category_branch
FROM   Product p
JOIN   Category c ON p.categoryId = c.id
WHERE  p.branchId != c.branchId;
-- MUST RETURN 0 ROWS

-- Any order whose area belongs to a different branch → routing bug
SELECT o.orderNumber, o.branchId AS order_branch,
       a.nameAr AS area, a.branchId AS area_branch
FROM   "Order" o
JOIN   Area a ON o.areaId = a.id
WHERE  o.branchId != a.branchId;
-- MUST RETURN 0 ROWS

-- Any order whose customer is from a different branch → isolation bug
SELECT o.orderNumber, o.branchId AS order_branch,
       cu.name AS customer, cu.branchId AS customer_branch
FROM   "Order" o
JOIN   Customer cu ON o.customerId = cu.id
WHERE  o.branchId != cu.branchId;
-- MUST RETURN 0 ROWS

-- ── 10. FULL ISOLATION SUMMARY ───────────────────────────────────────────────
SELECT 'Branches'        AS entity, COUNT(*)                                AS total FROM Branch
UNION ALL
SELECT 'Users',           COUNT(*)                                         FROM User
UNION ALL
SELECT 'Categories',      COUNT(*)                                         FROM Category
UNION ALL
SELECT 'Products',        COUNT(*)                                         FROM Product
UNION ALL
SELECT 'Areas',           COUNT(*)                                         FROM Area
UNION ALL
SELECT 'Customers',       COUNT(*)                                         FROM Customer
UNION ALL
SELECT 'Orders',          COUNT(*)                                         FROM "Order"
UNION ALL
SELECT 'Drivers',         COUNT(*)                                         FROM Driver
UNION ALL
SELECT 'GlobalExtras',    COUNT(*)                                         FROM GlobalExtra
UNION ALL
SELECT 'Orphan Products', COUNT(*) FROM Product WHERE branchId IS NULL OR branchId = ''
UNION ALL
SELECT 'Orphan Cats',     COUNT(*) FROM Category WHERE branchId IS NULL OR branchId = ''
UNION ALL
SELECT 'Cross-Branch Prod/Cat', COUNT(*)
  FROM Product p JOIN Category c ON p.categoryId = c.id WHERE p.branchId != c.branchId;

-- EXPECTED final section:
--   Branches       3
--   Users          4    (1 admin + 3 cashiers)
--   Categories    10    (3+4+3)
--   Products       9    (3+3+3)
--   Areas          6    (2+2+2)
--   Customers      6    (2+2+2)
--   Orders         9    (3+3+3)
--   Drivers        6    (2+2+2)
--   GlobalExtras   3    (1+1+1)
--   Orphan Products  0
--   Orphan Cats      0
--   Cross-Branch     0
