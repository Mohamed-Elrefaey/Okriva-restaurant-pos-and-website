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
const jsonwebtoken_1 = __importDefault(require("jsonwebtoken"));
const client_1 = require("@prisma/client");
const prisma = new client_1.PrismaClient();
const JWT_SECRET = process.env.JWT_SECRET || 'quickserve_secret_key_2024';
let socketIO = null;
function setupSocket(io) {
    socketIO = io;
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
                console.log(`📍 Admin joined room ${room} [${socket.id}]`);
            }
            else {
                const room = `pos_${restaurantId}`;
                socket.join(room);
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
exports.default = { setupSocket, emitToPOS, emitToPOSRestaurant, emitToAdminRestaurant, emitToAllRestaurant, emitToCustomer, emitToCustomerRestaurant };
//# sourceMappingURL=index.js.map