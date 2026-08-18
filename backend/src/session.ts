import crypto from 'crypto';

export interface AdminSessionData {
  expiry: number;
  userId: string;
}

/**
 * Developer-panel sessions.
 *
 * These used to live only in an in-memory Map, which meant every restart threw
 * every signed-in developer out — and because the browser kept its cookie for
 * the full hour, the panel stayed on screen and the next action came back as
 * "غير مصرح" with no hint that a redeploy was the cause. On a platform that
 * restarts on each deploy that happened constantly.
 *
 * The session id is now a signed token carrying its own payload, so it survives
 * restarts and needs no shared store. The Map is kept as a revocation list:
 * logging out records the token so a stolen cookie can't be replayed while the
 * process lives.
 */

/**
 * Five minutes of inactivity ends the session.
 *
 * Deliberately short: this panel deletes branches and users outright, so an
 * unattended browser is the whole risk. Each authenticated request re-issues
 * the token, so the clock measures idle time — an operator working steadily is
 * never interrupted, while a tab left open goes cold on its own.
 */
export const SESSION_TTL_MS = 300_000; // 5 minutes

/** Retained for compatibility; now used only to revoke tokens on logout. */
export const adminSessions = new Map<string, AdminSessionData>();

function secret(): string {
  // JWT_SECRET is already required for the rest of auth; reuse it rather than
  // introducing a second secret nobody remembers to set.
  //
  // The current dashboard password is mixed into the key, which is what makes
  // changing it hang up everyone who is already signed in: every token in the
  // wild was signed under the old key and stops verifying the moment the new
  // password takes effect. Without this, rotating the password after a leak
  // left existing sessions running until they timed out on their own.
  const jwt = process.env.JWT_SECRET ?? '';
  if (!jwt) return '';
  return `${jwt}::${process.env.ADMIN_DEV_PASSWORD ?? ''}`;
}

function sign(payload: string): string {
  return crypto
    .createHmac('sha256', secret())
    .update(payload)
    .digest('base64url');
}

/** Create a signed session token. */
export function createSession(userId: string): string {
  const body = JSON.stringify({ userId, expiry: Date.now() + SESSION_TTL_MS });
  const payload = Buffer.from(body, 'utf8').toString('base64url');
  return `${payload}.${sign(payload)}`;
}

/**
 * Why a session is not usable.
 *
 * `expired` is kept distinct from `invalid` purely so the panel can say "your
 * session ended, sign in again" rather than showing a bare login form that
 * looks like the password was rejected.
 */
export type SessionFailure = 'missing' | 'expired' | 'invalid';

/**
 * Result shape is a plain record rather than a discriminated union: this
 * project compiles with `strict: false`, where the `ok: true` / `ok: false`
 * discriminant widens to `boolean` and narrowing silently stops working.
 * `data` is null exactly when `reason` is set.
 */
export interface SessionProbe {
  data: AdminSessionData | null;
  reason: SessionFailure | null;
}

export function inspectSession(sessionId: string | undefined): SessionProbe {
  if (!sessionId) return { data: null, reason: 'missing' };
  if (!secret()) return { data: null, reason: 'invalid' };
  if (adminSessions.has(sessionId)) return { data: null, reason: 'expired' };

  const dot = sessionId.lastIndexOf('.');
  if (dot <= 0) return { data: null, reason: 'invalid' };
  const payload = sessionId.slice(0, dot);
  const signature = sessionId.slice(dot + 1);

  const expected = sign(payload);
  const a = Buffer.from(signature);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
    // Also the outcome after a password change: the token is intact but was
    // signed under the previous key.
    return { data: null, reason: 'invalid' };
  }

  try {
    const data = JSON.parse(
      Buffer.from(payload, 'base64url').toString('utf8'),
    ) as AdminSessionData;
    if (!data || typeof data.expiry !== 'number') return { data: null, reason: 'invalid' };
    if (Date.now() > data.expiry) return { data: null, reason: 'expired' };
    return { data: { userId: String(data.userId ?? ''), expiry: data.expiry }, reason: null };
  } catch {
    return { data: null, reason: 'invalid' };
  }
}

export function getSession(sessionId: string | undefined): AdminSessionData | null {
  return inspectSession(sessionId).data;
}

/** Invalidate a token for the lifetime of this process. */
export function revokeSession(sessionId: string | undefined): void {
  if (!sessionId) return;
  adminSessions.set(sessionId, { userId: '', expiry: Date.now() });
}
