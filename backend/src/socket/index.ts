import { Server, Socket } from 'socket.io';
import jwt from 'jsonwebtoken';

const JWT_SECRET = process.env.JWT_SECRET || 'qss-dev-secret-2024';

let socketIO: Server | null = null;

export function setupSocket(io: Server) {
  socketIO = io;

  io.use((socket, next) => {
    try {
      const token =
        socket.handshake.auth?.token ||
        (socket.handshake.query?.token as string) ||
        socket.handshake.headers.authorization?.split(' ')[1];

      if (socket.handshake.query?.type === 'customer') return next();
      if (!token) return next();

      const decoded = jwt.verify(token, JWT_SECRET) as any;
      socket.data.user = {
        id: decoded.userId || decoded.id || '',
        role: decoded.role || '',
        branchId: decoded.branchId,
      };
      next();
    } catch {
      next(new Error('Authentication error'));
    }
  });

  io.on('connection', (socket: Socket) => {
    const { branchId: queryBranchId, orderId, type } = socket.handshake.query || {};

    const posBranchId = (socket.data.user?.branchId as string) || (queryBranchId as string);

    if (posBranchId && type !== 'customer') {
      const room = `pos_${posBranchId}`;
      socket.join(room);
      socket.data.branchId = posBranchId;
      socket.data.isPos = true;
    }

    if (posBranchId && type === 'admin') {
      const room = `admin_${posBranchId}`;
      socket.join(room);
      socket.data.isAdmin = true;
    }

    if (type === 'customer') {
      socket.join('customers');
    }

    if (orderId) {
      const room = `customer_${orderId}`;
      socket.join(room);
    }

    socket.on('register_main_branch', (data: { branchId: string; branchName: string }) => {
      socket.join('main_branch_room');
      socket.data.isMainBranch = true;
      socket.data.mainBranchId = data.branchId;
    });

    socket.on('register_branch', (data: { branchId: string; branchName: string }) => {
      socket.join(`branch_${data.branchId}`);
      socket.join('all_branches');
    });

    socket.on('branch:order_created', (orderData: any) => {
      io.to('main_branch_room').emit('branch:order_received', orderData);
    });

    socket.on('catalog:sync', (data: { targetBranchId: string; entity: string; action: string; payload: any }) => {
      if (data.targetBranchId === 'ALL') {
        socket.to('all_branches').emit('catalog:sync', data);
      } else {
        io.to(`branch_${data.targetBranchId}`).emit('catalog:sync', data);
      }
    });

    socket.on('disconnect', () => {
      // cleanup handled by socket.io
    });
  });
}

export function emitToPOS(event: string, data: any) {
  socketIO?.emit(event, data);
}

export function emitToPOSRestaurant(branchId: string, event: string, data: any) {
  socketIO?.to(`pos_${branchId}`).emit(event, data);
}

export function emitToAdminRestaurant(branchId: string, event: string, data: any) {
  socketIO?.to(`admin_${branchId}`).emit(event, data);
}

export function emitToAllRestaurant(branchId: string, event: string, data: any) {
  socketIO?.to(`pos_${branchId}`).emit(event, data);
  socketIO?.to(`admin_${branchId}`).emit(event, data);
}

export function emitToCustomer(orderId: string, event: string, data: any) {
  socketIO?.to(`customer_${orderId}`).emit(event, data);
}

export function emitToMainBranch(event: string, data: any) {
  socketIO?.to('main_branch_room').emit(event, data);
}

export function emitToBranch(branchId: string, event: string, data: any) {
  socketIO?.to(`branch_${branchId}`).emit(event, data);
}

export function emitToAllBranches(event: string, data: any) {
  socketIO?.to('all_branches').emit(event, data);
}

export default { setupSocket, emitToPOS, emitToPOSRestaurant, emitToAdminRestaurant, emitToAllRestaurant, emitToCustomer, emitToMainBranch, emitToBranch, emitToAllBranches };
