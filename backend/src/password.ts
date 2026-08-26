import bcrypt from 'bcryptjs';

/**
 * Work factor for every password and PIN hash in this service.
 *
 * bcrypt is deliberately slow, and the cost is what buys that: each step up
 * doubles the time an attacker needs per guess. 12 is the current floor for
 * new systems — 10 was set years ago against much slower hardware.
 *
 * It lives in one place because it was written out at each call site, so the
 * cost drifted: raising it meant finding every one, and a single missed line
 * left accounts hashed weaker than the rest with nothing to show for it.
 */
export const BCRYPT_COST = 12;

/**
 * Hash a secret for storage.
 *
 * bcrypt generates a fresh random salt per call and stores it inside the
 * resulting string, so every user gets a unique salt without the caller doing
 * anything — two people choosing the same PIN still get different hashes, and
 * a precomputed table is worthless against all of them.
 */
export async function hashSecret(secret: string): Promise<string> {
  return bcrypt.hash(String(secret), BCRYPT_COST);
}

/** Verify a secret against a stored hash. */
export async function verifySecret(
  secret: string,
  hash: string,
): Promise<boolean> {
  if (!secret || !hash) return false;
  return bcrypt.compare(String(secret), hash);
}
