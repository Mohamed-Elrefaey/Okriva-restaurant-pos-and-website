# Database Migration Workflow

## Overview

Schema changes are managed through **Prisma Migrate**. Never use `prisma db push`
on a database that holds real data — it can silently drop columns or tables.

---

## Making a schema change (development)

```bash
# 1. Edit prisma/schema.prisma

# 2. Generate + apply a new migration locally
npx prisma migrate dev --name <short_description>
# Example: npx prisma migrate dev --name add_order_notes_column

# 3. Prisma creates prisma/migrations/<timestamp>_<name>/migration.sql
#    Review the SQL file before committing.

# 4. Commit both schema.prisma and the new migration file together
git add prisma/schema.prisma prisma/migrations/
git commit -m "migrate: add_order_notes_column"
```

**Do not use `prisma db push` after the initial baseline.** It bypasses
migration history and cannot be rolled back.

---

## Deploying to production / staging

```bash
# Apply all pending migrations without interactive prompts
npx prisma migrate deploy
```

Add this to your deployment script / CI pipeline **before** starting the server:

```bash
npx prisma migrate deploy && node dist/src/index.js
```

`migrate deploy` is safe to run on every deploy — it is a no-op if no new
migrations are pending.

---

## Checking migration state

```bash
npx prisma migrate status
```

Expected output when up to date:
```
Database schema is up to date!
```

If a migration is pending:
```
1 migration found in prisma/migrations

Following migrations have not yet been applied:
- 20260601120000_add_order_notes_column
```

---

## Migration history

| Migration | Date | Description |
|---|---|---|
| `20260525000000_init` | 2026-05-25 | Baseline — full initial schema (24 models) |

---

## Rollback

SQLite does not support transactional DDL for all statements (ALTER TABLE
limitations). For destructive changes (DROP COLUMN, DROP TABLE), the safe
path is:

1. Take a backup of `prisma/dev.db` before deploying.
2. Apply the migration.
3. If something goes wrong, restore the backup.

For PostgreSQL (future migration), Prisma wraps each migration in a
transaction — rollback is automatic on failure.

---

## Emergency: baseline a fresh database

If you ever start with a completely empty database:

```bash
# Push the current schema without migration history (dev only)
npx prisma migrate deploy   # applies all pending migrations in order
```

If you have an existing DB that was built with `db push` and no migrations:

```bash
# Generate the baseline SQL (does not touch DB)
npx prisma migrate diff --from-empty --to-schema-datamodel prisma/schema.prisma --script \
  > prisma/migrations/<timestamp>_init/migration.sql

# Mark it as already applied (does not run the SQL)
npx prisma migrate resolve --applied "<timestamp>_init"
```

---

## What NOT to do

| ❌ Don't | ✅ Do instead |
|---|---|
| `npx prisma db push` | `npx prisma migrate dev --name <name>` |
| Edit migration SQL after it's been applied | Create a new migration |
| Delete migration files | Keep all migration files in git forever |
| Run `migrate dev` in production | Run `migrate deploy` in production |
