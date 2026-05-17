#!/bin/sh
set -e

echo "Running database migrations..."
npx prisma migrate deploy --schema=./prisma/schema.prisma 2>/dev/null || \
  npx prisma db push --schema=./prisma/schema.prisma --accept-data-loss 2>/dev/null || true

echo "Seeding database..."
node dist/prisma/seed.js 2>/dev/null || echo "Seed skipped or already applied"

echo "Starting QuickServe API..."
exec "$@"
