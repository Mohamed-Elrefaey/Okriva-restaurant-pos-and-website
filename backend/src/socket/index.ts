import { Server, Socket } from 'socket.io';
import jwt from 'jsonwebtoken';
import prisma from '../lib/prisma';
import {
  initSyncBufferService,
  registerAdminSocket,
  unregisterAdminSocket,
  registerBranchSocket,
  unregisterBranchSocket,
  deliverBufferedData,
  receiveBranchData,
} from '../services/syncBufferService';

const JWT_SECRET = (() => {
  const s = process.env.JWT_SECRET;
  if (!s || s.length < 64) {
    throw new Error(
      'JWT_SECRET is missing or too short (minimum 64 chars). ' +
      'Generate one with: node -e "console.log(require(\'crypto\').randomBytes(64).toString(\'hex\'))"'
    );
  }
  return s;
})();
let socketIO: Server | null = null;

export function setupSocket(io: Server) {
  socketIO = io;

  // Initialize the sync buffer service with the Socket.IO instance
  initSyncBufferService(io);

  // JWT authentication middleware for socket connections
  io.use((socket, next) => {
    try {
      const token =
        socket.handshake.auth?.token ||
        (socket.handshake.query?.token as string) ||
        socket.handshake.headers.authorization?.split(' ')[1];

      if (socket.handshake.query?.type === 'customer') {
        // Customer connections are lightweight — no JWT required
        return next();
      }

      if (!token) {
        console.log('⚠️ Socket connection without token — allowing (no auth)');
        return next();
      }

      const decoded = jwt.verify(token, JWT_SECRET) as {
        id?: string;
        userId?: string;
        role?: string;
        branchId?: string;
      };

      socket.data.user = {
        id: decoded.id || decoded.userId || '',
        role: decoded.role || '',
        branchId: decoded.branchId,
      };

      next();
    } catch (err: any) {
      console.log('⚠️ Socket auth error:', err.message);
      next(new Error('Authentication error'));
    }
  });

  io.on('connection', async (socket: Socket) => {
    const { restaurantId, orderId, deviceId, type } = socket.handshake.query || {};

    if (restaurantId) {
      if (type === 'admin') {
        const room = `admin_${restaurantId}`;
        socket.join(room);
        socket.data.isAdmin     = true;
        console.log(`📍 Admin joined room ${room} [${socket.id}]`);

        registerAdminSocket(restaurantId as string, socket.id);
        deliverBufferedData(restaurantId as string, socket.id).catch(console.error);

      } else {
        const branchId = restaurantId as string;

        let branch = await prisma.branch.findUnique({
          where: { id: branchId },
          select: { id: true, slug: true, isActive: true, acceptingWebOrders: true }
        });

        if (!branch && socket.data.user?.branchId) {
          const userBranchId = socket.data.user.branchId as string;
          if (userBranchId !== branchId) {
            branch = await prisma.branch.findUnique({
              where: { id: userBranchId },
              select: { id: true, slug: true, isActive: true, acceptingWebOrders: true }
            });
            if (branch) {
              console.log(`🔀 POS branchId resolved: ${branchId} → ${userBranchId}`);
            }
          }
        }

        const resolvedBranchId = branch?.id ?? branchId;

        const room = `pos_${resolvedBranchId}`;
        socket.join(room);
        registerBranchSocket(resolvedBranchId, socket.id);
        socket.data.branchId = resolvedBranchId;
        socket.data.isPos = true;
        console.log(`📍 POS joined room ${room} [${socket.id}]`);

        if (branch) {
          try {
            await prisma.branchStatus.upsert({
              where: { branchId: resolvedBranchId },
              update: {
                isPosConnected: true,
                posSocketId: socket.id,
                lastPosConnection: new Date(),
              },
              create: {
                branchId: resolvedBranchId,
                isPosConnected: true,
                posSocketId: socket.id,
                lastPosConnection: new Date(),
              }
            });
            console.log(`✅ POS connected — isPosConnected=true for branch ${resolvedBranchId}`);

            io.to(`branch:${resolvedBranchId}:customers`).emit('web_orders_status_changed', {
              branchId: resolvedBranchId,
              acceptingWebOrders: branch.acceptingWebOrders,
              isPosConnected: true,
            });
          } catch (e) {
            console.error('❌ Error tracking POS connection:', e);
          }
        } else {
          console.warn(`⚠️ POS connected with unrecognised branchId: ${branchId} — BranchStatus not updated`);
        }
      }
    }

    // Customer web clients join branch-specific room
    if (type === 'customer') {
      for (const branch of await prisma.branch.findMany({ where: { isActive: true }, select: { id: true } })) {
        socket.join(`branch:${branch.id}:customers`);
      }
      // Send POS connection status for each branch
      const statuses = await prisma.branchStatus.findMany({ select: { branchId: true, isPosConnected: true } });
      for (const s of statuses) {
        socket.emit('pos_connection_status', {
          branchId: s.branchId,
          isPosConnected: s.isPosConnected || false,
          canAcceptWebOrders: s.isPosConnected || false,
        });
      }
    }

    if (orderId) {
      const room = `customer_${orderId}`;
      socket.join(room);
      console.log(`📍 Customer joined room ${room} [${socket.id}]`);
    }

    if (deviceId) {
      console.log(`📱 POS device registered: ${deviceId} [${socket.id}]`);
    }

    // ── Branch registration ───────────────────────────────────────────────────

    // Main branch registers to receive ALL orders from other branches
    socket.on('register_main_branch', (data: { branchId: string; branchName: string }) => {
      socket.join('main_branch_room');
      socket.data.isMainBranch = true;
      socket.data.mainBranchId = data.branchId;
      console.log(`🏢 Main branch registered: ${data.branchName} (${data.branchId}) [${socket.id}]`);
    });

    // Other branch registers to send orders and receive catalog updates
    socket.on('register_branch', (data: { branchId: string; branchName: string }) => {
      socket.join(`branch_${data.branchId}`);
      socket.join('all_branches');
      console.log(`🏪 Branch registered: ${data.branchName} (${data.branchId}) [${socket.id}]`);
    });

    // A POS branch created an order → forward to main branch room
    socket.on('branch:order_created', (orderData: any) => {
      console.log(`📦 Branch order ${orderData?.orderNumber} (branch: ${orderData?.sourceBranchId}) → forwarding to main branch`);
      io.to('main_branch_room').emit('branch:order_received', orderData);
    });

    // Main branch syncing catalog to other branches
    socket.on('catalog:sync', (data: { targetBranchId: string; entity: string; action: string; payload: any }) => {
      if (data.targetBranchId === 'ALL') {
        socket.to('all_branches').emit('catalog:sync', data);
      } else {
        io.to(`branch_${data.targetBranchId}`).emit('catalog:sync', data);
      }
      console.log(`📡 Catalog sync: ${data.action} ${data.entity} → ${data.targetBranchId}`);
    });

    // ─────────────────────────────────────────────────────────────────────────
    // Sync buffer events

    // Admin device explicitly signals it's connected (backup to the join-based detection)
    socket.on('admin_connected', async () => {
      const rid = socket.data.restaurantId as string | undefined;
      if (!rid) return;
      registerAdminSocket(rid, socket.id);
      await deliverBufferedData(rid, socket.id).catch(console.error);
    });

    // Branch pushes sync data via WebSocket (alternative to REST /api/sync/buffer)
    socket.on('branch:sync_push', async (data: {
      branchId: string;
      restaurantId: string;
      dataType: string;
      payload: Record<string, any>;
    }) => {
      if (!data?.branchId || !data?.restaurantId) return;
      await receiveBranchData(
        data.branchId,
        data.restaurantId,
        data.dataType ?? 'mixed',
        data.payload ?? {},
      ).catch(console.error);
    });

    // ─────────────────────────────────────────────────────────────────────────

    // Handle token refresh
    socket.on('refresh_token', (data: { token: string }) => {
      if (data?.token) {
        try {
          const decoded = jwt.verify(data.token, JWT_SECRET) as any;
          socket.data.user = {
            id: decoded.id || decoded.userId || '',
            role: decoded.role || '',
            branchId: decoded.branchId,
          };
          console.log(`🔄 Token refreshed for socket ${socket.id}`);
        } catch (err: any) {
          console.log('⚠️ Token refresh failed:', err.message);
        }
      }
    });

    socket.on('disconnect', async () => {
      console.log(`🔌 Disconnected: ${socket.id}`);

      if (socket.data.isAdmin) {
        unregisterAdminSocket(socket.id);
      } else if (socket.data.branchId) {
        unregisterBranchSocket(socket.id);
      }

      const disconnectingBranchId = socket.data.branchId as string | undefined;
      if (disconnectingBranchId) {
        try {
          await prisma.branchStatus.updateMany({
            where: { posSocketId: socket.id },
            data: {
              isPosConnected: false,
              posSocketId: null,
              lastPosDisconnection: new Date()
            }
          });
          console.log(`🔴 POS disconnected — isPosConnected=false for branch ${disconnectingBranchId}`);

          io.to(`branch:${disconnectingBranchId}:customers`).emit('web_orders_status_changed', {
            branchId: disconnectingBranchId,
            acceptingWebOrders: false,
            isPosConnected: false,
          });
        } catch (e) {
          console.error('❌ Error tracking POS disconnection:', e);
        }
      }
    });
  });
}

export function emitToPOS(event: string, data: any) {
  if (socketIO) {
    socketIO.emit(event, data);
  }
}

export function emitToPOSRestaurant(branchId: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`pos_${branchId}`).emit(event, data);
  }
}

export function emitToAdminRestaurant(branchId: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`admin_${branchId}`).emit(event, data);
  }
}

export function emitToAllRestaurant(branchId: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`pos_${branchId}`).emit(event, data);
    socketIO.to(`admin_${branchId}`).emit(event, data);
  }
}

export function emitToCustomer(orderId: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`customer_${orderId}`).emit(event, data);
  }
}

export function emitToCustomerRestaurant(_slug: string, event: string, data: any) {
  if (socketIO) {
    socketIO.emit(event, data);
  }
}

/** Emit to the main branch (admin HQ) regardless of branchId. */
export function emitToMainBranch(event: string, data: any) {
  if (socketIO) {
    socketIO.to('main_branch_room').emit(event, data);
  }
}

/** Emit to a specific branch registered via register_branch. */
export function emitToBranch(branchId: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`branch_${branchId}`).emit(event, data);
  }
}

/** Broadcast to all non-main branches registered via register_branch. */
export function emitToAllBranches(event: string, data: any) {
  if (socketIO) {
    socketIO.to('all_branches').emit(event, data);
  }
}

export default { setupSocket, emitToPOS, emitToPOSRestaurant, emitToAdminRestaurant, emitToAllRestaurant, emitToCustomer, emitToCustomerRestaurant, emitToMainBranch, emitToBranch, emitToAllBranches };
