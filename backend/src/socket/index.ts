import { Server, Socket } from 'socket.io';
import { PrismaClient } from '@prisma/client';
import jwt from 'jsonwebtoken';

let _io: Server | null = null;
const _prisma = new PrismaClient();
const JWT_SECRET = process.env.JWT_SECRET ?? 'dev-secret-change-me';

/**
 * Single-branch system — the server uses the first/only active branch for all
 * POS status tracking.  The client never sends a branchId; events are broadcast
 * to every connected client.
 */
const _posSockets = new Set<string>();

/** Track connected users: userId -> socketId set (one user may have multiple tabs/devices) */
const _connectedUsers = new Map<string, Set<string>>();

/**
 * In-memory POS status cache — the source of truth for real-time queries.
 * DB writes happen asynchronously (fire-and-forget) so that socket broadcasts
 * never wait for a Prisma round-trip. This eliminates the timing gap where
 * `isPosConnected=false` is sent after a disconnect/reconnect cycle before
 * `register_branch` arrives.
 */
export interface PosStatus {
  isPosConnected: boolean;
  hasActiveCashier: boolean;
  hasActiveShift: boolean;
  acceptingWebOrders: boolean;
  cashierName: string | null;
}
const _posStatusCache = new Map<string, PosStatus>();

let _defaultBranchId: string | null = null;

async function _resolveDefaultBranch(): Promise<string | null> {
  if (_defaultBranchId) return _defaultBranchId;
  try {
    const branch = await _prisma.branch.findFirst({ where: { isActive: true } });
    if (branch) _defaultBranchId = branch.id;
    return _defaultBranchId;
  } catch {
    return null;
  }
}

export function setupSocket(io: Server): void {
  _io = io;

  io.on('connection', async (socket: Socket) => {
    console.log(`🔌 socket connected: ${socket.id}`);

    // Decode JWT from handshake to track which user this socket belongs to
    const token = (socket.handshake.query.token as string) ||
                  (socket.handshake.headers.authorization as string)?.replace('Bearer ', '');
    if (token) {
      try {
        const decoded = jwt.verify(token, JWT_SECRET) as any;
        const userId = decoded.userId || decoded.id;
        if (userId) {
          if (!_connectedUsers.has(userId)) {
            _connectedUsers.set(userId, new Set());
          }
          _connectedUsers.get(userId)!.add(socket.id);
          console.log(`   ↳ User ${userId} tracked (${_connectedUsers.get(userId)!.size} socket(s))`);
        }
      } catch (e) {
        console.log(`   ↳ Could not decode JWT for user tracking: ${e}`);
      }
    }

    // Populate in-memory cache from DB on first connection, then serve from cache.
    const branchId = await _resolveDefaultBranch();
    if (branchId && !_posStatusCache.has(branchId)) {
      await _refreshCacheFromDb(branchId);
    }
    if (branchId) {
      const cached = _posStatusCache.get(branchId) ?? {
        isPosConnected: false,
        hasActiveCashier: false,
        hasActiveShift: false,
        acceptingWebOrders: false,
        cashierName: null,
      };
      socket.emit('pos_connection_status', {
        branchId,
        isPosConnected:   cached.isPosConnected,
        hasActiveCashier: cached.hasActiveCashier,
        hasActiveShift:   cached.hasActiveShift,
      });
      socket.emit('web_orders_status_changed', {
        branchId,
        acceptingWebOrders: cached.acceptingWebOrders,
        isPosConnected:     cached.isPosConnected,
        hasActiveCashier:   cached.hasActiveCashier,
        hasActiveShift:     cached.hasActiveShift,
      });
    }

    // If this socket is a POS client, immediately mark as connected in cache
    // BEFORE register_branch arrives to eliminate the timing gap.
    const isPosConn = socket.handshake.query.type === 'pos';
    if (isPosConn && branchId) {
      _posSockets.add(socket.id);
      const existing = _posStatusCache.get(branchId);
      _posStatusCache.set(branchId, {
        ...(existing ?? { hasActiveCashier: false, hasActiveShift: false, acceptingWebOrders: false, cashierName: null }),
        isPosConnected: true,
      });
      console.log(`   ↳ ${socket.id} type=pos — cache updated immediately`);

      // Async DB upsert + broadcast (fire-and-forget — never await in connection handler)
      _prisma.branchStatus.upsert({
        where: { branchId },
        update: { isPosConnected: true, lastHeartbeat: new Date() },
        create: { branchId, isPosConnected: true, lastHeartbeat: new Date() },
      }).catch(e => console.error(`pos connection upsert error:`, e));
      _broadcastPosStatusFromCache(branchId);
    }

    // ── POS registration ──────────────────────────────────────────────
    socket.on('register_branch', (data: any) => {
      // Use cached branchId if available, otherwise fall back to async (e.g.
      // if the client emits faster than the connection handler awaits).
      const bid = _defaultBranchId;
      if (!bid) {
        _resolveDefaultBranch().then(b => {
          if (b) _handleRegisterBranch(socket.id, b, data);
        });
        return;
      }
      _handleRegisterBranch(socket.id, bid, data);
    });

    function _handleRegisterBranch(socketId: string, bid: string, data: any) {
      _posSockets.add(socketId);
      console.log(`   ↳ ${socketId} registered as POS (${_posSockets.size} total POS sockets)`);

      // Update in-memory cache synchronously (instant).
      _posStatusCache.set(bid, {
        isPosConnected:   true,
        hasActiveCashier: data?.hasActiveCashier ?? false,
        hasActiveShift:   data?.hasActiveShift   ?? false,
        cashierName:      data?.cashierName       ?? null,
        acceptingWebOrders: _posStatusCache.get(bid)?.acceptingWebOrders ?? false,
      });

      // Broadcast immediately from cache (no DB round-trip).
      _broadcastPosStatusFromCache(bid);

      // Async DB upsert (fire-and-forget).
      _prisma.branchStatus.upsert({
        where: { branchId: bid },
        update: {
          isPosConnected:   true,
          hasActiveCashier: data?.hasActiveCashier ?? false,
          hasActiveShift:   data?.hasActiveShift   ?? false,
          cashierName:      data?.cashierName       ?? null,
          lastHeartbeat:    new Date(),
        },
        create: {
          branchId: bid,
          isPosConnected:   true,
          hasActiveCashier: data?.hasActiveCashier ?? false,
          hasActiveShift:   data?.hasActiveShift   ?? false,
          cashierName:      data?.cashierName       ?? null,
          lastHeartbeat:    new Date(),
        },
      }).catch(e => console.error(`register_branch upsert error:`, e));
    }

    // ── Admin registration ────────────────────────────────────────────
    socket.on('register-admin', (data: any) => {
      const userId = data?.userId ?? 'unknown';
      const name = data?.name ?? 'Admin';
      const bid = _defaultBranchId;
      console.log(`👑 Admin registered: ${name} (${userId}) for branch ${bid}`);

      if (bid) {
        const cached = _posStatusCache.get(bid);
        socket.emit('web_orders_status_changed', {
          branchId: bid,
          acceptingWebOrders: cached?.acceptingWebOrders ?? false,
          isPosConnected:     cached?.isPosConnected ?? false,
          hasActiveCashier:   cached?.hasActiveCashier ?? false,
          hasActiveShift:     cached?.hasActiveShift ?? false,
        });
        console.log(`   ↳ Sent current status to admin ${name}`);
      }
    });

    // ── Cashier / shift events ──────────────────────────────────────
    function _safeUpsertStatus(data: Partial<PosStatus>, label: string) {
      const bid = _defaultBranchId;
      if (!bid) return;
      // Update cache synchronously.
      const existing = _posStatusCache.get(bid);
      if (existing) {
        _posStatusCache.set(bid, { ...existing, ...data });
      }
      // Broadcast from cache.
      _broadcastPosStatusFromCache(bid);
      // Async DB upsert (fire-and-forget).
      _prisma.branchStatus.upsert({
        where: { branchId: bid },
        update: data,
        create: { branchId: bid, ...data, lastHeartbeat: new Date() },
      }).catch(e => console.error(`${label} upsert error:`, e));
    }

    socket.on('cashier:login', async (data: any) => {
      console.log(`👤 Cashier logged in: ${data?.cashierName ?? 'unknown'}`);
      await _safeUpsertStatus(
        { hasActiveCashier: true, cashierName: data?.cashierName ?? null },
        'cashier:login',
      );
    });

    socket.on('cashier:logout', async () => {
      console.log(`👤 Cashier logged out`);
      await _safeUpsertStatus({ hasActiveCashier: false, cashierName: null }, 'cashier:logout');
    });

    socket.on('shift:start', async () => {
      console.log(`🔀 Shift started`);
      await _safeUpsertStatus({ hasActiveShift: true }, 'shift:start');
    });

    socket.on('shift:end', async () => {
      console.log(`🔀 Shift ended`);
      await _safeUpsertStatus({ hasActiveShift: false }, 'shift:end');
    });

    // ── Heartbeat ─────────────────────────────────────────────────────
    socket.on('pos:heartbeat', async () => {
      const bid = await _resolveDefaultBranch();
      if (!bid) return;
      try {
        await _prisma.branchStatus.upsert({
          where: { branchId: bid },
          update: { lastHeartbeat: new Date(), isPosConnected: true },
          create: { branchId: bid, isPosConnected: true, lastHeartbeat: new Date() },
        });
      } catch (e) {
        console.error(`pos:heartbeat error:`, e);
      }
    });

    // ── Disconnect ──────────────────────────────────────────────────
    socket.on('disconnect', (reason) => {
      // Remove from user tracking
      for (const [userId, sockets] of _connectedUsers.entries()) {
        if (sockets.delete(socket.id)) {
          if (sockets.size === 0) {
            _connectedUsers.delete(userId);
          }
          console.log(`   ↳ User ${userId} socket removed (${sockets.size} remaining)`);
          break;
        }
      }

      const wasPos = _posSockets.has(socket.id);
      _posSockets.delete(socket.id);
      console.log(`🔌 socket disconnected: ${socket.id} (${reason})${wasPos ? ' [was POS]' : ''}`);

      if (wasPos && _posSockets.size === 0) {
        console.log(`🔌 No more POS sockets — marking POS disconnected`);
        const bid = _defaultBranchId;
        if (bid) {
          // Update cache synchronously (instant).
          const existing = _posStatusCache.get(bid);
          if (existing) {
            _posStatusCache.set(bid, { ...existing, isPosConnected: false });
          }
          // Broadcast from cache (no DB round-trip).
          _broadcastPosStatusFromCache(bid);

          // Async DB update (fire-and-forget).
          _prisma.branchStatus.update({
            where: { branchId: bid },
            data: { isPosConnected: false, lastHeartbeat: new Date() },
          }).catch(e => console.error(`disconnect update error:`, e));
        }
      }
    });
  });
}

/** Populate in-memory cache from DB (called once on first connection). */
async function _refreshCacheFromDb(branchId: string): Promise<void> {
  try {
    const status = await _prisma.branchStatus.findUnique({
      where: { branchId },
      include: { branch: { select: { acceptingWebOrders: true } } },
    });
    if (status) {
      _posStatusCache.set(branchId, {
        isPosConnected:   status.isPosConnected,
        hasActiveCashier: status.hasActiveCashier,
        hasActiveShift:   status.hasActiveShift,
        cashierName:      status.cashierName,
        acceptingWebOrders: status.branch.acceptingWebOrders,
      });
    }
  } catch {}
}

/** Broadcast the current POS connection status from in-memory cache (instant). */
function _broadcastPosStatusFromCache(branchId: string): void {
  if (!_io) return;
  const cached = _posStatusCache.get(branchId);
  if (!cached) return;
  _io.emit('pos_connection_status', {
    branchId,
    isPosConnected:   cached.isPosConnected,
    hasActiveCashier: cached.hasActiveCashier,
    hasActiveShift:   cached.hasActiveShift,
  });
  _io.emit('web_orders_status_changed', {
    branchId,
    acceptingWebOrders: cached.acceptingWebOrders,
    isPosConnected:     cached.isPosConnected,
    hasActiveCashier:   cached.hasActiveCashier,
    hasActiveShift:     cached.hasActiveShift,
  });
}

/** Emit a new web order to all connected clients. */
export function emitWebOrder(_branchId: string, order: unknown): void {
  if (!_io) return;
  _io.emit('web_order:new', order);
}

/** Emit that a web order was accepted by the POS. */
export function emitWebOrderAccepted(orderId: string, order: unknown): void {
  if (!_io) return;
  _io.emit('web_order:accepted', { orderId, ...(order as any) });
}

/** Emit that a web order was rejected by the POS. */
export function emitWebOrderRejected(orderId: string, order: unknown): void {
  if (!_io) return;
  _io.emit('web_order:rejected', { orderId, ...(order as any) });
}

/** Broadcast that web-order acceptance flag changed — updates cache + broadcasts. */
export function emitWebOrdersStatusChanged(
  _branchId: string,
  accepting: boolean,
): void {
  if (!_io) return;
  const bid = _defaultBranchId;

  // CRITICAL: Update the in-memory cache FIRST so that any subsequent call to
  // _broadcastPosStatusFromCache reads the correct value instead of the stale one.
  if (bid) {
    const existing = _posStatusCache.get(bid);
    if (existing) {
      _posStatusCache.set(bid, { ...existing, acceptingWebOrders: accepting });
    } else {
      _posStatusCache.set(bid, {
        isPosConnected: false,
        hasActiveCashier: false,
        hasActiveShift: false,
        cashierName: null,
        acceptingWebOrders: accepting,
      });
    }
  }

  const cached = bid ? _posStatusCache.get(bid) : undefined;
  _io.emit('web_orders_status_changed', {
    branchId: bid ?? _branchId,
    acceptingWebOrders: accepting,
    isPosConnected:     cached?.isPosConnected ?? false,
    hasActiveCashier:   cached?.hasActiveCashier ?? false,
    hasActiveShift:     cached?.hasActiveShift ?? false,
  });
}

export function getIO(): Server | null {
  return _io;
}

/** Return the number of currently connected POS sockets. */
export function getPosSocketCount(): number {
  return _posSockets.size;
}

/** Return whether at least one POS socket is connected. */
export function isPosSocketConnected(): boolean {
  return _posSockets.size > 0;
}

/** Return the in-memory POS status for a branch (or undefined if cache not yet populated). */
export function getPosStatusFromCache(branchId: string): PosStatus | undefined {
  return _posStatusCache.get(branchId);
}

/**
 * Force-logout a specific user by emitting `force_logout` to all their sockets.
 * Returns `true` if the user had any connected sockets.
 */
export function forceUserLogout(userId: string, message: string = 'تم تعطيل حسابك من قبل المدير'): boolean {
  const sockets = _connectedUsers.get(userId);
  if (!sockets || sockets.size === 0) {
    console.log(`⚠️ forceUserLogout: user ${userId} has no connected sockets`);
    return false;
  }
  if (!_io) {
    console.log(`⚠️ forceUserLogout: socket.io not initialized`);
    return false;
  }
  for (const socketId of sockets) {
    _io.to(socketId).emit('force_logout', {
      message,
      userId,
      timestamp: new Date().toISOString(),
    });
    console.log(`🚪 Force logout sent to user ${userId} on socket ${socketId}`);
  }
  return true;
}
