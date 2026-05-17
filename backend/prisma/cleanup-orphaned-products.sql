-- =============================================================
-- Orphaned Product Cleanup
-- =============================================================
-- Products with a categoryId that points to a non-existent
-- category are "orphaned" — they won't appear in menus and can
-- cause errors during order creation / editing.
--
-- This script provides TWO strategies:
--   A) Delete orphaned products entirely (safe if products
--      have no order history; order items will have their
--      productId set to NULL automatically).
--   B) Reassign orphaned products to a default "عام" category
--      so they remain usable.
--
-- Run ONLY ONE of the two options below.
-- =============================================================

-- =============================================================
-- OPTION A: Delete orphaned products
-- =============================================================
-- Deletes products whose categoryId does not exist in Category.
-- ProductSize rows cascade-delete; OrderItem.productId is set to
-- NULL (SetNull in the Prisma schema).
-- =============================================================
-- BEGIN;
-- DELETE FROM "Product"
-- WHERE "categoryId" IS NOT NULL
--   AND "categoryId" NOT IN (SELECT id FROM "Category");
-- COMMIT;

-- =============================================================
-- OPTION B: Reassign to default category
-- =============================================================
-- Creates a default "عام" (General) category per branch if it
-- does not already exist, then points orphaned products to it.
-- =============================================================

-- Step 1: Create a default "عام" category in every branch that
--         has orphaned products but no "عام" category yet.
INSERT INTO "Category" (id, "branchId", name, "nameAr", "sortOrder", "isActive", "createdAt", "updatedAt", version)
SELECT
  gen_random_uuid()::text,
  p."branchId",
  'General',
  'عام',
  999,
  true,
  now(),
  now(),
  1
FROM "Product" p
WHERE p."categoryId" IS NOT NULL
  AND p."categoryId" NOT IN (SELECT id FROM "Category")
  AND NOT EXISTS (
    SELECT 1 FROM "Category" c
    WHERE c."branchId" = p."branchId" AND c."nameAr" = 'عام'
  )
GROUP BY p."branchId";

-- Step 2: Reassign orphaned products to their branch's "عام" category.
UPDATE "Product" p
SET "categoryId" = (
  SELECT c.id FROM "Category" c
  WHERE c."branchId" = p."branchId" AND c."nameAr" = 'عام'
  LIMIT 1
)
WHERE p."categoryId" IS NOT NULL
  AND p."categoryId" NOT IN (SELECT id FROM "Category");

-- =============================================================
-- Verification query (run after cleanup):
-- =============================================================
-- SELECT COUNT(*) AS orphaned_count
-- FROM "Product"
-- WHERE "categoryId" IS NOT NULL
--   AND "categoryId" NOT IN (SELECT id FROM "Category");
