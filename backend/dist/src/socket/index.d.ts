import { Server } from 'socket.io';
export declare function setupSocket(io: Server): void;
export declare function emitToPOS(event: string, data: any): void;
export declare function emitToPOSRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToAdminRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToAllRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToCustomer(orderId: string, event: string, data: any): void;
export declare function emitToCustomerRestaurant(slug: string, event: string, data: any): void;
declare const _default: {
    setupSocket: typeof setupSocket;
    emitToPOS: typeof emitToPOS;
    emitToPOSRestaurant: typeof emitToPOSRestaurant;
    emitToAdminRestaurant: typeof emitToAdminRestaurant;
    emitToAllRestaurant: typeof emitToAllRestaurant;
    emitToCustomer: typeof emitToCustomer;
    emitToCustomerRestaurant: typeof emitToCustomerRestaurant;
};
export default _default;
//# sourceMappingURL=index.d.ts.map