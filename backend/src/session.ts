export interface AdminSessionData {
  expiry: number;
  userId: string;
}

export const adminSessions = new Map<string, AdminSessionData>();

export function getSession(sessionId: string | undefined): AdminSessionData | null {
  if (!sessionId) return null;
  const data = adminSessions.get(sessionId);
  if (!data) return null;
  if (Date.now() > data.expiry) { adminSessions.delete(sessionId); return null; }
  return data;
}
