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
        restaurantSlug?: string;
      };

      socket.data.user = {
        id: decoded.id || decoded.userId || '',
        role: decoded.role || '',
        branchId: decoded.branchId,
        restaurantSlug: decoded.restaurantSlug,
      };

      next();
    } catch (err: any) {
      console.log('⚠️ Socket auth error:', err.message);
      next(new Error('Authentication error'));
    }
  });

  io.on('connection', async (socket: Socket) => {
    const { restaurantId, restaurantSlug, orderId, deviceId, type } = socket.handshake.query || {};

    if (restaurantId) {
      if (type === 'admin') {
        const room = `admin_${restaurantId}`;
        socket.join(room);
        socket.data.isAdmin     = true;
        socket.data.restaurantId = restaurantId as string;
        console.log(`📍 Admin joined room ${room} [${socket.id}]`);

        // Register admin socket + deliver any buffered data
        registerAdminSocket(restaurantId as string, socket.id);
        deliverBufferedData(restaurantId as string, socket.id).catch(console.error);

      } else {
        const room = `pos_${restaurantId}`;
        socket.join(room);
        // Register as branch socket for direct targeting
        registerBranchSocket(restaurantId as string, socket.id);
        socket.data.branchId = restaurantId as string;
        console.log(`📍 POS joined room ${room} [${socket.id}]`);

        // Track POS connection in database
        try {
          await prisma.branchStatus.upsert({
            where: { branchId: restaurantId as string },
            update: {
              isPosConnected: true,
              lastPosConnection: new Date(),
            },
            create: {
              branchId: restaurantId as string,
              isPosConnected: true,
              lastPosConnection: new Date(),
            }
          });
          console.log(`✅ POS connected for restaurant ${restaurantId}`);

          // Notify customer clients
          const restaurant = await prisma.branch.findUnique({ where: { id: restaurantId as string } });
          if (restaurant) {
            io.to(`restaurant_${restaurant.slug}`).emit('pos_connection_status', {
              isPosConnected: true,
              canAcceptWebOrders: true
            });
          }
        } catch (e) {
          console.error('Error tracking POS connection:', e);
        }
      }
    }

    // Customer web clients join restaurant_{slug} room for menu-level events
    if (restaurantSlug) {
      const room = `restaurant_${restaurantSlug}`;
      socket.join(room);
      console.log(`📍 Customer web joined room ${room} [${socket.id}]`);

      // Send current POS connection status
      try {
        const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug as string } });
        if (restaurant) {
          const status = await prisma.branchStatus.findUnique({
            where: { branchId: restaurant.id }
          });
          socket.emit('pos_connection_status', {
            isPosConnected: status?.isPosConnected || false,
            canAcceptWebOrders: status?.isPosConnected || false
          });
        }
      } catch (e) {
        console.error('Error sending POS status:', e);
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
            restaurantSlug: decoded.restaurantSlug,
          };
          console.log(`🔄 Token refreshed for socket ${socket.id}`);
        } catch (err: any) {
          console.log('⚠️ Token refresh failed:', err.message);
        }
      }
    });

    socket.on('disconnect', async () => {
      console.log(`🔌 Disconnected: ${socket.id}`);

      // Unregister from sync buffer tracking
      if (socket.data.isAdmin) {
        unregisterAdminSocket(socket.id);
      } else if (socket.data.branchId) {
        unregisterBranchSocket(socket.id);
      }

      // If POS (non-admin) disconnected, update status
      if (restaurantId && type !== 'admin') {
        try {
          await prisma.branchStatus.update({
            where: { branchId: restaurantId as string },
            data: {
              isPosConnected: false,
              lastPosDisconnection: new Date()
            }
          });
          console.log(`🔌 POS disconnected for restaurant ${restaurantId}`);

          const restaurant = await prisma.branch.findUnique({ where: { id: restaurantId as string } });
          if (restaurant) {
            io.to(`restaurant_${restaurant.slug}`).emit('pos_connection_status', {
              isPosConnected: false,
              canAcceptWebOrders: false
            });
          }
        } catch (e) {
          if ((e as any)?.code !== 'P2025') {
            console.error('Error tracking POS disconnection:', e);
          }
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

export function emitToCustomerRestaurant(slug: string, event: string, data: any) {
  if (socketIO) {
    socketIO.to(`restaurant_${slug}`).emit(event, data);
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
