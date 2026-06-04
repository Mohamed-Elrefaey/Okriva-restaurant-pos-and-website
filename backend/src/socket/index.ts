import { Server, Socket } from 'socket.io';

let _io: Server | null = null;

export function setupSocket(io: Server): void {
  _io = io;

  io.on('connection', (socket: Socket) => {
    console.log(`🔌 socket connected: ${socket.id}`);

    // The new backend has no POS-presence model — the API is the source of
    // truth. Customer-web listens for `pos_connection_status` to gate ordering;
    // tell every connecting client the system is available so the legacy
    // `_isPosConnected` flag in customer-web flips to true.
    socket.emit('pos_connection_status', { isPosConnected: true });

    // Branch joins its own room so it only receives events meant for it.
    socket.on('branch:join', (branchId: string) => {
      if (typeof branchId === 'string' && branchId.length > 0) {
        socket.join(`branch:${branchId}`);
        console.log(`   ↳ ${socket.id} joined branch:${branchId}`);
      }
    });

    socket.on('disconnect', (reason) => {
      console.log(`🔌 socket disconnected: ${socket.id} (${reason})`);
    });
  });
}

/** Emit a new web order to a specific branch's POS. */
export function emitWebOrder(branchId: string, order: unknown): void {
  if (!_io) return;
  _io.to(`branch:${branchId}`).emit('web_order:new', order);
}

/** Broadcast that a branch's web-order acceptance flag changed. */
export function emitWebOrdersStatusChanged(
  branchId: string,
  accepting: boolean,
): void {
  if (!_io) return;
  _io.emit('web_orders_status_changed', {
    branchId,
    acceptingWebOrders: accepting,
    isPosConnected:     true,
  });
}

export function getIO(): Server | null {
  return _io;
}
