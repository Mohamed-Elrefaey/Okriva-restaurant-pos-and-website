import type { Response } from 'express';

/**
 * Standard 500 response.
 *
 * Route handlers used to do `res.status(500).json({ error: err.message })` in
 * 142 places, which forwarded raw Prisma errors to the client — those name
 * tables, columns and constraints, and occasionally echo submitted values.
 *
 * The details now go to the server log with a short correlation id; the client
 * gets a generic message plus that id, so a user can quote it in a bug report
 * and the operator can find the matching log line.
 *
 * Set DEBUG_ERRORS=1 to include the real message in the response — useful when
 * developing against the local server, never on a deployed one.
 */
export function fail(res: Response, err: unknown, context: string): Response {
  const id = Math.random().toString(36).slice(2, 10);
  const message = err instanceof Error ? err.message : String(err);

  console.error(`[${id}] ${context}:`, err);

  return res.status(500).json({
    error: 'Internal server error',
    errorId: id,
    ...(process.env.DEBUG_ERRORS === '1' ? { message } : {}),
  });
}
