# QuickServe — Claude Code Rules

Restaurant POS: a Windows till, a customer ordering site, and the server they
share.

## Layout

| Path | What it is |
|---|---|
| `backend/` | Node + Express + Prisma (SQLite). **Its own git repo** → `api-qasr-elsham` |
| `restaurant_system/` | Flutter Windows app — admin panel and cashier till |
| `customer_Web/` | Flutter web — the customer ordering site |
| `shared/` | Flutter package used by both apps: models, providers, offline DB |
| `QuickServe installer/` | Inno Setup script and build output |

The repository root is itself a git repo → `POS_SYSTEM`. `backend/` is a nested
repo, so backend work is pushed **twice**: once from `backend/`, once from the
root. Nothing else is duplicated.

## Toolchain

Flutter lives at `C:\flutter\src\flutter\bin`. If a PowerShell tool session
cannot find it, refresh PATH first:

```powershell
$env:PATH = [System.Environment]::GetEnvironmentVariable("PATH","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("PATH","User")
```

## Build and release

Hot reload does not apply to a compiled `.exe` — a full rebuild is required.

```powershell
Set-Location "D:\projectss\QuickServe\pos resturant - only\restaurant_system"
flutter build windows --release
```

Customer site, then mirror it into the backend so the server can serve it:

```powershell
Set-Location "D:\projectss\QuickServe\pos resturant - only\customer_Web"
flutter build web --release
robocopy "customer_Web\build\web" "backend\web" /MIR
```

Installer: bump `#define MyAppVersion` in
`QuickServe installer/quickserve_setup.iss`, then compile with
`ISCC.exe`. Setups are ignored by git — they are ~39 MB each and rebuildable.

## Rules

- Edit the original source file. No temp files, no copies, no `.claude/`.
- `.codex-push-worktree/` is a git worktree, not project source. Leave it alone.
- Run `flutter analyze` before every build. The baseline is ~47 issues, all
  info/warning. **Zero errors** is the bar.
- Verify against real data — a throwaway SQLite script or the live API — rather
  than reasoning about what the code should do. Several bugs here read as
  correct and were not.

## Things that have bitten, repeatedly

**The branch id is not a restaurant id.** `order.restaurant_id`,
`category.restaurant_id` and `product.restaurant_id` are foreign keys onto the
local `restaurant` table. Writing a branch id into any of them fails the
constraint and the whole write is lost — silently, because the catch logs and
moves on. Resolve with `LocalDatabase.ensureOrderRestaurantId()`, and never
trust `User.restaurantId` without checking a row with that id exists.

**Read and write must agree on the key.** Most data loss here came from one
path saving under one id and another searching under a different one. When
adding a lookup, check what the corresponding save uses.

**A silent catch hides the cause.** `catch (_) {}` turned a foreign-key failure
into "images do not load offline" and cost three wrong diagnoses. Log the
reason.

**Release builds drop `Log.d`.** Diagnostics meant for the field must be
`Log.i` or higher. Logs are written to `restopos.log` beside the app data; the
path is shown in Settings.

**Deleting is not enough.** Removing a customer while their orders still carry
the name and phone means the next lookup rebuilds them. The customer table is
the only source of customer identity; orders are for counting.

## Key files

| Concern | File |
|---|---|
| Receipts and printing | `restaurant_system/lib/services/print_service.dart` |
| Till behaviour | `restaurant_system/lib/providers/pos_provider.dart`, `lib/widgets/pos/cart_panel.dart` |
| Cart and address UI | `shared/lib/widgets/cart/unified_cart.dart` |
| Offline database | `shared/lib/services/offline_database_service.dart` |
| Catalog loading | `shared/lib/providers/products_provider.dart` |
| Admin nav and layout | `restaurant_system/lib/main.dart` |
| Web read path | `backend/src/routes/customer-compat.ts` |
| Dev panel | `backend/src/server.ts` (`/admindev`) |

## Deployment

Railway auto-deploys from `api-qasr-elsham`. `prestart` runs
`prisma migrate deploy && prisma db seed`; the seed skips any database that
already has a branch or user, so deleted rows stay deleted. Packaged `.exe`
builds never run `prestart` — schema changes need a matching guard in
`ensureSchema()` in `backend/src/index.ts`.

Required environment variables: `JWT_SECRET`, `ADMIN_DEV_PASSWORD`,
`SEED_ADMIN_PIN`, `ADMIN_PIN`. None have defaults; unset means the
corresponding door is closed rather than open with a guessable value.

---

# Planned: authentication hardening

Not built. Recorded here so the requirements are not lost.

## Done already

- Every PIN is bcrypt hashed. No plaintext, no MD5, no SHA-1 anywhere.
- Hashing is centralised in `backend/src/password.ts` at **cost 12**, replacing
  a cost of 10 written out at nine separate call sites.
- bcrypt generates a unique salt per hash and stores it inside the hash string,
  so two users with the same PIN never share one.

## Still to build

This service has **no email field, no email sending, no job runner and no
refresh tokens**. Authentication is a PIN typed at a till. The flow below needs
those foundations first, so it is a feature, not a patch.

**Request a reset**
- Token from `crypto.randomBytes(32)`.
- Store only its SHA-256 hash, with a 15-minute expiry and `used: false`.
- Queue the email as a background job and return a single fixed response
  immediately — the same body, the same status, the same timing whether or not
  the address exists. That is what closes account enumeration and the timing
  side channel.

**Follow the link**
- `GET` renders the form only. It must not consume the token: mail scanners and
  link previewers fetch every URL they see, and a `GET` that burns the token
  hands the user a dead link before they read the message.
- `POST` carrying the new password is the only thing that consumes it.

**Verify and complete**
- Compare tokens with `crypto.timingSafeEqual`, never `===`.
- Hash the new password with `hashSecret()` (cost 12).
- Mark the token used, and delete every other outstanding token for that user.
- Revoke all refresh tokens and sessions for that user immediately: a reset is
  usually a response to compromise, and leaving old sessions alive defeats it.

Note that `/admindev` sessions are signed with a key that mixes in
`ADMIN_DEV_PASSWORD`, so rotating that password already invalidates every open
dashboard session. Any new session scheme should keep that property.
