-- AlterTable: add apiKey to Branch for device authentication
ALTER TABLE "Branch" ADD COLUMN "apiKey" TEXT;

-- CreateTable: temporary sync buffer (branch data when Admin is offline)
CREATE TABLE "SyncBuffer" (
    "id" TEXT NOT NULL PRIMARY KEY,
    "branchId" TEXT NOT NULL,
    "dataType" TEXT NOT NULL,
    "payload" TEXT NOT NULL,
    "createdAt" DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "deliveredAt" DATETIME,
    CONSTRAINT "SyncBuffer_branchId_fkey" FOREIGN KEY ("branchId") REFERENCES "Branch" ("id") ON DELETE CASCADE ON UPDATE CASCADE
);

-- CreateIndex
CREATE INDEX "SyncBuffer_branchId_deliveredAt_idx" ON "SyncBuffer"("branchId", "deliveredAt");

-- CreateIndex
CREATE INDEX "SyncBuffer_createdAt_idx" ON "SyncBuffer"("createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "Branch_apiKey_key" ON "Branch"("apiKey");
