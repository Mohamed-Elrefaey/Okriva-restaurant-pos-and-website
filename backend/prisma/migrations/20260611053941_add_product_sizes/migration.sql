-- CreateTable
CREATE TABLE IF NOT EXISTS "ProductSize" (
    "id"          TEXT NOT NULL PRIMARY KEY,
    "productId"   TEXT NOT NULL,
    "name"        TEXT NOT NULL,
    "nameAr"      TEXT NOT NULL,
    "price"       REAL NOT NULL,
    "sku"         TEXT,
    "prepTime"    INTEGER NOT NULL DEFAULT 15,
    "isAvailable" BOOLEAN NOT NULL DEFAULT 1,
    CONSTRAINT "ProductSize_productId_fkey" FOREIGN KEY ("productId") REFERENCES "Product" ("id") ON DELETE CASCADE ON UPDATE CASCADE
);

-- CreateIndex
CREATE INDEX IF NOT EXISTS "ProductSize_productId_idx" ON "ProductSize"("productId");
