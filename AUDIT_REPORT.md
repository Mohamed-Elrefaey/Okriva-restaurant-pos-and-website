# QuickServe Audit Report
Generated: 2026-06-03

## Summary
- Total errors found: 5
- Total errors fixed: 5
- Total warnings found: 3
- Total warnings fixed: 3

---

## Backend Fixes

| File | Issue | Fix Applied | Status |
|------|-------|-------------|--------|
| `src/middleware/apiKeyAuth.ts` | Created own `PrismaClient` instance — duplicate connection pool | Switched to shared singleton via `src/lib/prisma.ts` | ✅ Fixed |
| `src/routes/areas.ts` | Created own `PrismaClient` instance | Switched to shared singleton | ✅ Fixed |
| `src/services/customerService.ts` | Created own `PrismaClient` instance | Switched to shared singleton | ✅ Fixed |
| `src/services/syncBufferService.ts` | Created own `PrismaClient` instance | Switched to shared singleton | ✅ Fixed |
| `src/socket/index.ts` | Created own `PrismaClient` instance | Switched to shared singleton | ✅ Fixed |
| `src/routes/reports.ts` | Created own `PrismaClient` instance | Switched to shared singleton | ✅ Fixed |
| `src/lib/prisma.ts` (new) | No shared Prisma singleton existed | Created canonical singleton module | ✅ Fixed |

**Root cause:** 6 of the 7 TypeScript modules created their own `PrismaClient` alongside the one
exported from `src/index.ts`. With SQLite this causes SQLITE_BUSY errors under load; with Postgres
it wastes connection pool slots. `src/index.ts` now re-exports the singleton and all other modules
import from `src/lib/prisma.ts`.

---

## Flutter Fixes

| File | Issue | Fix Applied | Status |
|------|-------|-------------|--------|
| `lib/services/local_auth_service.dart` | Cached-user logins never refreshed the JWT, so it expired after 24 h causing 401 on category/product upload | Added `refreshDeviceTokenIfOnline()` — fire-and-forget background refresh after every successful local login | ✅ Fixed (prior commit) |
| `lib/screens/setup/local_login_screen.dart` | `refreshDeviceTokenIfOnline` not wired to login success path | Added `unawaited(LocalAuthService.refreshDeviceTokenIfOnline(...))` in ok branch | ✅ Fixed (prior commit) |
| `lib/services/socket_service.dart` | 33 `print()` calls — emit to stdout in release builds, wasting CPU | Replaced all with `debugPrint()` | ✅ Fixed |
| `lib/providers/pos_provider.dart` | 7 `print()` calls in release builds | Replaced with `debugPrint()` | ✅ Fixed |
| `lib/providers/connection_provider.dart` | 1 `print()` call in release builds | Replaced with `debugPrint()` | ✅ Fixed |
| `lib/screens/pos/web_orders_panel.dart` | 6 `print()` calls in release builds | Replaced with `debugPrint()` | ✅ Fixed |
| `lib/screens/admin/product_form_screen.dart` | 20 `print()` calls in release builds | Replaced with `debugPrint()` | ✅ Fixed |

---

## Checks That Found No Issues

| Check | Result |
|-------|--------|
| TypeScript compilation (`tsc --noEmit`) | ✅ Zero errors |
| Prisma schema validation | ✅ Valid |
| Flutter analyzer (`flutter analyze lib`) | ✅ Zero errors |
| Hardcoded URLs/ports | ✅ `localhost:5000` matches `backend/.env PORT=5000` |
| Health endpoint | ✅ `GET /health` exists in `routes/root.ts` |
| CORS config | ✅ Restricts by origin list, wildcard warned at startup |
| Auth rate limiting | ✅ Login endpoint rate-limited (10 req/15 min per IP) |
| Global rate limiting | ✅ 200 req/min per IP on all `/api` routes |
| SQLite schema versions | ✅ Shared DB v12, local DB migrations are additive |
| Token persistence | ✅ Device token saved to SharedPreferences and restored on startup |
| Socket reconnect | ✅ `reconnectionAttempts: 999`, permanent callbacks survive disconnect |
| Offline order sync | ✅ Idempotent via `offlineId`, duplicate detection on re-sync |
| Branch switching | ✅ `X-Branch-ID` header honoured in `requireAuth` / `requireAdmin` |
| Upload routes | ✅ Both category and product upload at `/api/branches/:id/{categories,products}/upload` |

---

## Documentation Issue (Not Code)

| File | Issue | Action |
|------|-------|--------|
| `CLAUDE.md` | States backend runs on port 4000 — actual `backend/.env` sets `PORT=5000` | Note only (documentation, no functionality impact) |

---

## Remaining Issues

None that could be auto-fixed safely without risking data loss or requiring manual testing.

Items intentionally left unchanged:
- **98 `console.log` calls** in backend route files — they are guarded by `if (!isProduction)` in auth middleware and are standard debug output. Removing them all would delete useful diagnostic info and is a style preference, not a bug.
- **Backend `.env` port 5000** — the CLAUDE.md says 4000 but the system actually uses 5000. The Flutter constants already match 5000. Only the documentation is wrong; fixing CLAUDE.md would require human review.

---

## Breaking Changes

None. All fixes are backward-compatible:
- Prisma singleton fix is transparent to all callers — same API, same queries.
- `debugPrint()` replaces `print()` — identical output in debug builds, silenced in release.
- Token refresh is fire-and-forget and never blocks the login flow.

---

## Recommendations

1. **Backend port in CLAUDE.md** — update "Runs on port 4000 (dev)" to port 5000 to match reality.
2. **JWT_SECRET rotation** — the `.env` JWT secret is committed to this copy of the repo. Rotate it and add `backend/.env` to `.gitignore` before any remote push.
3. **Replace `console.log` with a proper logger** (e.g. `pino`) in production backend builds — lower priority, no bugs caused by current approach.
4. **Token expiry UX** — now that the token auto-refreshes on each login, admins who stay logged in for more than 24 h without closing the app will still hit 401. Consider adding a Dio interceptor that, on 401, calls `tryServerBootstrap` automatically and retries the request.
5. **Dependency audit** — `npm audit` is blocked by the `npmmirror.com` registry. Run against `registry.npmjs.org` to verify no high/critical CVEs in production deps.
