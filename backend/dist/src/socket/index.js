"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
exports.setupSocket = setupSocket;
exports.emitToPOS = emitToPOS;
exports.emitToPOSRestaurant = emitToPOSRestaurant;
exports.emitToAdminRestaurant = emitToAdminRestaurant;
exports.emitToAllRestaurant = emitToAllRestaurant;
exports.emitToCustomer = emitToCustomer;
exports.emitToCustomerRestaurant = emitToCustomerRestaurant;
exports.emitToMainBranch = emitToMainBranch;
exports.emitToBranch = emitToBranch;
exports.emitToAllBranches = emitToAllBranches;
const jsonwebtoken_1 = __importDefault(require("jsonwebtoken"));
const client_1 = require("@prisma/client");
const syncBufferService_1 = require("../services/syncBufferService");
const prisma = new client_1.PrismaClient();
const JWT_SECRET = (() => {
    const s = process.env.JWT_SECRET;
    if (!s || s.length < 64) {
        throw new Error('JWT_SECRET is missing or too short (minimum 64 chars). ' +
            'Generate one with: node -e "console.log(require(\'crypto\').randomBytes(64).toString(\'hex\'))"');
    }
    return s;
})();
let socketIO = null;
function setupSocket(io) {
    socketIO = io;
    // Initialize the sync buffer service with the Socket.IO instance
    (0, syncBufferService_1.initSyncBufferService)(io);
    // JWT authentication middleware for socket connections
    io.use((socket, next) => {
        try {
            const token = socket.handshake.auth?.token ||
                socket.handshake.query?.token ||
                socket.handshake.headers.authorization?.split(' ')[1];
            if (socket.handshake.query?.type === 'customer') {
                // Customer connections are lightweight — no JWT required
                return next();
            }
            if (!token) {
                console.log('⚠️ Socket connection without token — allowing (no auth)');
                return next();
            }
            const decoded = jsonwebtoken_1.default.verify(token, JWT_SECRET);
            socket.data.user = {
                id: decoded.id || decoded.userId || '',
                role: decoded.role || '',
                branchId: decoded.branchId,
                restaurantSlug: decoded.restaurantSlug,
            };
            next();
        }
        catch (err) {
            console.log('⚠️ Socket auth error:', err.message);
            next(new Error('Authentication error'));
        }
    });
    io.on('connection', async (socket) => {
        const { restaurantId, restaurantSlug, orderId, deviceId, type } = socket.handshake.query || {};
        if (restaurantId) {
            if (type === 'admin') {
                const room = `admin_${restaurantId}`;
                socket.join(room);
                socket.data.isAdmin = true;
                socket.data.restaurantId = restaurantId;
                console.log(`📍 Admin joined room ${room} [${socket.id}]`);
                // Register admin socket + deliver any buffered data
                (0, syncBufferService_1.registerAdminSocket)(restaurantId, socket.id);
                (0, syncBufferService_1.deliverBufferedData)(restaurantId, socket.id).catch(console.error);
            }
            else {
                const room = `pos_${restaurantId}`;
                socket.join(room);
                // Register as branch socket for direct targeting
                (0, syncBufferService_1.registerBranchSocket)(restaurantId, socket.id);
                socket.data.branchId = restaurantId;
                console.log(`📍 POS joined room ${room} [${socket.id}]`);
                // Track POS connection in database
                try {
                    await prisma.branchStatus.upsert({
                        where: { branchId: restaurantId },
                        update: {
                            isPosConnected: true,
                            lastPosConnection: new Date(),
                        },
                        create: {
                            branchId: restaurantId,
                            isPosConnected: true,
                            lastPosConnection: new Date(),
                        }
                    });
                    console.log(`✅ POS connected for restaurant ${restaurantId}`);
                    // Notify customer clients
                    const restaurant = await prisma.branch.findUnique({ where: { id: restaurantId } });
                    if (restaurant) {
                        io.to(`restaurant_${restaurant.slug}`).emit('pos_connection_status', {
                            isPosConnected: true,
                            canAcceptWebOrders: true
                        });
                    }
                }
                catch (e) {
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
                const restaurant = await prisma.branch.findUnique({ where: { slug: restaurantSlug } });
                if (restaurant) {
                    const status = await prisma.branchStatus.findUnique({
                        where: { branchId: restaurant.id }
                    });
                    socket.emit('pos_connection_status', {
                        isPosConnected: status?.isPosConnected || false,
                        canAcceptWebOrders: status?.isPosConnected || false
                    });
                }
            }
            catch (e) {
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
        socket.on('register_main_branch', (data) => {
            socket.join('main_branch_room');
            socket.data.isMainBranch = true;
            socket.data.mainBranchId = data.branchId;
            console.log(`🏢 Main branch registered: ${data.branchName} (${data.branchId}) [${socket.id}]`);
        });
        // Other branch registers to send orders and receive catalog updates
        socket.on('register_branch', (data) => {
            socket.join(`branch_${data.branchId}`);
            socket.join('all_branches');
            console.log(`🏪 Branch registered: ${data.branchName} (${data.branchId}) [${socket.id}]`);
        });
        // A POS branch created an order → forward to main branch room
        socket.on('branch:order_created', (orderData) => {
            console.log(`📦 Branch order ${orderData?.orderNumber} (branch: ${orderData?.sourceBranchId}) → forwarding to main branch`);
            io.to('main_branch_room').emit('branch:order_received', orderData);
        });
        // Main branch syncing catalog to other branches
        socket.on('catalog:sync', (data) => {
            if (data.targetBranchId === 'ALL') {
                socket.to('all_branches').emit('catalog:sync', data);
            }
            else {
                io.to(`branch_${data.targetBranchId}`).emit('catalog:sync', data);
            }
            console.log(`📡 Catalog sync: ${data.action} ${data.entity} → ${data.targetBranchId}`);
        });
        // ─────────────────────────────────────────────────────────────────────────
        // Sync buffer events
        // Admin device explicitly signals it's connected (backup to the join-based detection)
        socket.on('admin_connected', async () => {
            const rid = socket.data.restaurantId;
            if (!rid)
                return;
            (0, syncBufferService_1.registerAdminSocket)(rid, socket.id);
            await (0, syncBufferService_1.deliverBufferedData)(rid, socket.id).catch(console.error);
        });
        // Branch pushes sync data via WebSocket (alternative to REST /api/sync/buffer)
        socket.on('branch:sync_push', async (data) => {
            if (!data?.branchId || !data?.restaurantId)
                return;
            await (0, syncBufferService_1.receiveBranchData)(data.branchId, data.restaurantId, data.dataType ?? 'mixed', data.payload ?? {}).catch(console.error);
        });
        // ─────────────────────────────────────────────────────────────────────────
        // Handle token refresh
        socket.on('refresh_token', (data) => {
            if (data?.token) {
                try {
                    const decoded = jsonwebtoken_1.default.verify(data.token, JWT_SECRET);
                    socket.data.user = {
                        id: decoded.id || decoded.userId || '',
                        role: decoded.role || '',
                        branchId: decoded.branchId,
                        restaurantSlug: decoded.restaurantSlug,
                    };
                    console.log(`🔄 Token refreshed for socket ${socket.id}`);
                }
                catch (err) {
                    console.log('⚠️ Token refresh failed:', err.message);
                }
            }
        });
        socket.on('disconnect', async () => {
            console.log(`🔌 Disconnected: ${socket.id}`);
            // Unregister from sync buffer tracking
            if (socket.data.isAdmin) {
                (0, syncBufferService_1.unregisterAdminSocket)(socket.id);
            }
            else if (socket.data.branchId) {
                (0, syncBufferService_1.unregisterBranchSocket)(socket.id);
            }
            // If POS (non-admin) disconnected, update status
            if (restaurantId && type !== 'admin') {
                try {
                    await prisma.branchStatus.update({
                        where: { branchId: restaurantId },
                        data: {
                            isPosConnected: false,
                            lastPosDisconnection: new Date()
                        }
                    });
                    console.log(`🔌 POS disconnected for restaurant ${restaurantId}`);
                    const restaurant = await prisma.branch.findUnique({ where: { id: restaurantId } });
                    if (restaurant) {
                        io.to(`restaurant_${restaurant.slug}`).emit('pos_connection_status', {
                            isPosConnected: false,
                            canAcceptWebOrders: false
                        });
                    }
                }
                catch (e) {
                    if (e?.code !== 'P2025') {
                        console.error('Error tracking POS disconnection:', e);
                    }
                }
            }
        });
    });
}
function emitToPOS(event, data) {
    if (socketIO) {
        socketIO.emit(event, data);
    }
}
function emitToPOSRestaurant(branchId, event, data) {
    if (socketIO) {
        socketIO.to(`pos_${branchId}`).emit(event, data);
    }
}
function emitToAdminRestaurant(branchId, event, data) {
    if (socketIO) {
        socketIO.to(`admin_${branchId}`).emit(event, data);
    }
}
function emitToAllRestaurant(branchId, event, data) {
    if (socketIO) {
        socketIO.to(`pos_${branchId}`).emit(event, data);
        socketIO.to(`admin_${branchId}`).emit(event, data);
    }
}
function emitToCustomer(orderId, event, data) {
    if (socketIO) {
        socketIO.to(`customer_${orderId}`).emit(event, data);
    }
}
function emitToCustomerRestaurant(slug, event, data) {
    if (socketIO) {
        socketIO.to(`restaurant_${slug}`).emit(event, data);
    }
}
/** Emit to the main branch (admin HQ) regardless of branchId. */
function emitToMainBranch(event, data) {
    if (socketIO) {
        socketIO.to('main_branch_room').emit(event, data);
    }
}
/** Emit to a specific branch registered via register_branch. */
function emitToBranch(branchId, event, data) {
    if (socketIO) {
        socketIO.to(`branch_${branchId}`).emit(event, data);
    }
}
/** Broadcast to all non-main branches registered via register_branch. */
function emitToAllBranches(event, data) {
    if (socketIO) {
        socketIO.to('all_branches').emit(event, data);
    }
}
exports.default = { setupSocket, emitToPOS, emitToPOSRestaurant, emitToAdminRestaurant, emitToAllRestaurant, emitToCustomer, emitToCustomerRestaurant, emitToMainBranch, emitToBranch, emitToAllBranches };
//# sourceMappingURL=index.js.map