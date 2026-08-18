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

const SESSION_TTL_MS = 3_600_000; // 1 hour

/** Retained for compatibility; now used only to revoke tokens on logout. */
export const adminSessions = new Map<string, AdminSessionData>();

function secret(): string {
  // JWT_SECRET is already required for the rest of auth; reuse it rather than
  // introducing a second secret nobody remembers to set.
  return process.env.JWT_SECRET ?? '';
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

export function getSession(sessionId: string | undefined): AdminSessionData | null {
  if (!sessionId || !secret()) return null;

  // Revoked by an explicit logout in this process.
  if (adminSessions.has(sessionId)) return null;

  const dot = sessionId.lastIndexOf('.');
  if (dot <= 0) return null;
  const payload = sessionId.slice(0, dot);
  const signature = sessionId.slice(dot + 1);

  const expected = sign(payload);
  // Constant-time compare so the signature can't be probed byte by byte.
  const a = Buffer.from(signature);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;

  try {
    const data = JSON.parse(
      Buffer.from(payload, 'base64url').toString('utf8'),
    ) as AdminSessionData;
    if (!data || typeof data.expiry !== 'number') return null;
    if (Date.now() > data.expiry) return null;
    return { userId: String(data.userId ?? ''), expiry: data.expiry };
  } catch {
    return null;
  }
}

/** Invalidate a token for the lifetime of this process. */
export function revokeSession(sessionId: string | undefined): void {
  if (!sessionId) return;
  adminSessions.set(sessionId, { userId: '', expiry: Date.now() });
}
