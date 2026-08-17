import { prisma } from '../db';

/**
 * Branch resolution.
 *
 * There are three legitimate ways a request identifies its branch, and they
 * were previously hand-copied into eight route files (plus two more copies of
 * the default-branch fallback). They live here now — same behaviour, one place.
 *
 *   ?branchId=…      public catalog routes        -> resolveBranchId
 *   X-Branch-Id      admin routes                 -> resolveBranchIdFromHeader
 *   req.branch/user  POS sync (API key or JWT)    -> resolveBranchIdForRequest
 *
 * All three share the same last resort: the first active branch, which is the
 * correct answer for the single-restaurant deployments this system targets.
 */

/** First active branch — the shared fallback for every resolver below. */
export async function defaultBranchId(): Promise<string | null> {
  const branch = await prisma.branch.findFirst({
    where:   { isActive: true },
    orderBy: { name: 'asc' },
    select:  { id: true },
  });
  return branch?.id ?? null;
}

/** Validate a branch id, returning it only when it exists and is active. */
async function validateBranchId(id?: string | null): Promise<string | null> {
  if (!id) return null;
  const hit = await prisma.branch.findFirst({
    where:  { id, isActive: true },
    select: { id: true },
  });
  return hit?.id ?? null;
}

/**
 * Public catalog routes accept an optional ?branchId=. When the caller omits it
 * (or passes a local POS UUID that isn't on the server), fall back to default.
 */
export async function resolveBranchId(requested?: string): Promise<string | null> {
  return (await validateBranchId(requested)) ?? defaultBranchId();
}

/**
 * Admin routes: resolve from the X-Branch-Id header, falling back to default
 * when the header is absent or names a branch this server doesn't have (e.g.
 * the desktop's local branch UUID).
 *
 * NOTE: this checks existence only, not isActive — every hand-copied admin
 * version behaved this way, so it is preserved here rather than silently
 * tightened during a refactor. It does mean an admin can still operate on a
 * deactivated branch, unlike the query and POS resolvers, which reject one.
 * Worth reconciling deliberately; see the audit note on branch resolution.
 */
export async function resolveBranchIdFromHeader(req: {
  headers: Record<string, unknown>;
}): Promise<string | null> {
  const header = req.headers['x-branch-id'] as string | undefined;
  if (header) {
    const hit = await prisma.branch.findUnique({
      where:  { id: header },
      select: { id: true },
    });
    if (hit) return hit.id;
  }
  return defaultBranchId();
}

/**
 * POS sync. Order:
 *   1. req.branch (set by the API-key middleware when X-Api-Key is sent).
 *   2. req.user.branchId (set by the JWT middleware).
 *   3. Default branch.
 *
 * req.branch is already validated by the middleware that set it, so it is
 * trusted directly.
 */
export async function resolveBranchIdForRequest(req: {
  branch?: { id?: string };
  user?: { branchId?: string };
}): Promise<string | null> {
  if (req.branch?.id) return req.branch.id;
  return (await validateBranchId(req.user?.branchId)) ?? defaultBranchId();
}
