import prisma from '../lib/prisma';

// Runtime state — which admin socket is currently connected per restaurantId.
// Map<restaurantId, socketId>
const _adminSockets = new Map<string, string>();

// Map<branchId, socketId> for connected branch POS devices
const _branchSockets = new Map<string, string>();

let _socketIO: any = null;

export function initSyncBufferService(io: any) {
  _socketIO = io;
}

export function registerAdminSocket(restaurantId: string, socketId: string) {
  _adminSockets.set(restaurantId, socketId);
  console.log(`🔐 Admin socket registered: restaurant=${restaurantId}, socket=${socketId}`);
}

export function unregisterAdminSocket(socketId: string) {
  for (const [rid, sid] of _adminSockets.entries()) {
    if (sid === socketId) {
      _adminSockets.delete(rid);
      console.log(`🔌 Admin socket unregistered: restaurant=${rid}`);
      break;
    }
  }
}

export function registerBranchSocket(branchId: string, socketId: string) {
  _branchSockets.set(branchId, socketId);
}

export function unregisterBranchSocket(socketId: string) {
  for (const [bid, sid] of _branchSockets.entries()) {
    if (sid === socketId) {
      _branchSockets.delete(bid);
      break;
    }
  }
}

export function isAdminConnected(restaurantId: string): boolean {
  return _adminSockets.has(restaurantId);
}

export function getAdminSocketId(restaurantId: string): string | undefined {
  return _adminSockets.get(restaurantId);
}

export function getBranchSocketId(branchId: string): string | undefined {
  return _branchSockets.get(branchId);
}

// ── Core buffer logic ─────────────────────────────────────────────────────────

/**
 * Called when a branch device pushes sync data.
 * If Admin is online → forward directly via WebSocket.
 * If Admin is offline → store in SyncBuffer for later delivery.
 */
export async function receiveBranchData(
  branchId: string,
  restaurantId: string,
  dataType: string,
  payload: Record<string, any>,
): Promise<{ buffered: boolean }> {
  const adminSocketId = getAdminSocketId(restaurantId);

  if (adminSocketId && _socketIO) {
    // Admin online — forward directly
    _socketIO.to(adminSocketId).emit('sync_data', {
      branchId,
      dataType,
      data: payload,
      timestamp: Date.now(),
    });
    console.log(`📡 Branch ${branchId}: data forwarded to admin (live)`);
    return { buffered: false };
  }

  // Admin offline — store in buffer
  await prisma.syncBuffer.create({
    data: {
      branchId,
      dataType,
      payload: JSON.stringify(payload),
    },
  });
  console.log(`📦 Branch ${branchId}: data buffered (admin offline)`);
  return { buffered: true };
}

/**
 * Called when Admin connects.
 * Delivers all pending buffered data and marks items as delivered.
 */
export async function deliverBufferedData(
  restaurantId: string,
  adminSocketId: string,
): Promise<void> {
  if (!_socketIO) return;

  // Find all branches in this restaurant
  const branches = await prisma.branch.findMany({
    where: { restaurantId },
    select: { id: true },
  });
  const branchIds = branches.map((b) => b.id);

  const buffered = await prisma.syncBuffer.findMany({
    where: {
      branchId: { in: branchIds },
      deliveredAt: null,
    },
    orderBy: { createdAt: 'asc' },
  });

  if (buffered.length === 0) {
    console.log(`📭 No buffered data for restaurant ${restaurantId}`);
    return;
  }

  const items = buffered.map((row) => ({
    id: row.id,
    branchId: row.branchId,
    dataType: row.dataType,
    payload: (() => { try { return JSON.parse(row.payload); } catch { return {}; } })(),
    createdAt: row.createdAt,
  }));

  // Send to admin
  _socketIO.to(adminSocketId).emit('buffered_sync_data', {
    items,
    count: items.length,
  });

  // Mark as delivered (not deleted yet — admin must confirm)
  const now = new Date();
  await prisma.syncBuffer.updateMany({
    where: { id: { in: buffered.map((b) => b.id) } },
    data: { deliveredAt: now },
  });

  console.log(`📬 Delivered ${items.length} buffered items to admin (restaurant ${restaurantId})`);
}

/**
 * Admin confirms receipt of specific buffer items → delete them.
 */
export async function clearDeliveredItems(ids: string[]): Promise<number> {
  const result = await prisma.syncBuffer.deleteMany({
    where: { id: { in: ids } },
  });
  return result.count;
}

/**
 * Returns buffer status for all branches in a restaurant.
 */
export async function getBufferStatus(restaurantId: string) {
  const branches = await prisma.branch.findMany({
    where: { restaurantId },
    select: { id: true, name: true, nameAr: true },
  });

  const branchIds = branches.map((b) => b.id);

  const counts = await prisma.syncBuffer.groupBy({
    by: ['branchId'],
    where: { branchId: { in: branchIds }, deliveredAt: null },
    _count: { id: true },
  });

  const countMap = new Map(counts.map((c) => [c.branchId, c._count.id]));

  return branches.map((b) => ({
    branchId: b.id,
    branchName: b.nameAr ?? b.name,
    isAdminOnline: isAdminConnected(restaurantId),
    isBranchOnline: _branchSockets.has(b.id),
    pendingItems: countMap.get(b.id) ?? 0,
  }));
}

/**
 * Total pending (undelivered) buffer items across all branches.
 */
export async function getPendingCount(restaurantId: string): Promise<number> {
  const branches = await prisma.branch.findMany({
    where: { restaurantId },
    select: { id: true },
  });
  return prisma.syncBuffer.count({
    where: {
      branchId: { in: branches.map((b) => b.id) },
      deliveredAt: null,
    },
  });
}

/**
 * Emit a WebSocket event to a specific branch POS device.
 */
export function emitToBranch(branchId: string, event: string, data: any) {
  if (!_socketIO) return;
  const sid = _branchSockets.get(branchId);
  if (sid) {
    _socketIO.to(sid).emit(event, data);
  }
}
