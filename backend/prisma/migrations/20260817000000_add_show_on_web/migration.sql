-- AlterTable: web-only visibility flag, independent of isActive (POS) and isAvailable (stock).
-- Defaults to true so every existing row stays visible on the customer site after upgrading.
ALTER TABLE "Category" ADD COLUMN "showOnWeb" BOOLEAN NOT NULL DEFAULT true;

-- AlterTable
ALTER TABLE "Product" ADD COLUMN "showOnWeb" BOOLEAN NOT NULL DEFAULT true;

-- AlterTable
ALTER TABLE "ProductSize" ADD COLUMN "showOnWeb" BOOLEAN NOT NULL DEFAULT true;

-- AlterTable
ALTER TABLE "GlobalExtra" ADD COLUMN "showOnWeb" BOOLEAN NOT NULL DEFAULT true;
