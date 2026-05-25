import { Server } from 'socket.io';
export declare function setupSocket(io: Server): void;
export declare function emitToPOS(event: string, data: any): void;
export declare function emitToPOSRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToAdminRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToAllRestaurant(branchId: string, event: string, data: any): void;
export declare function emitToCustomer(orderId: string, event: string, data: any): void;
export declare function emitToCustomerRestaurant(slug: string, event: string, data: any): void;
/** Emit to the main branch (admin HQ) regardless of branchId. */
export declare function emitToMainBranch(event: string, data: any): void;
/** Emit to a specific branch registered via register_branch. */
export declare function emitToBranch(branchId: string, event: string, data: any): void;
/** Broadcast to all non-main branches registered via register_branch. */
export declare function emitToAllBranches(event: string, data: any): void;
declare const _default: {
    setupSocket: typeof setupSocket;
    emitToPOS: typeof emitToPOS;
    emitToPOSRestaurant: typeof emitToPOSRestaurant;
    emitToAdminRestaurant: typeof emitToAdminRestaurant;
    emitToAllRestaurant: typeof emitToAllRestaurant;
    emitToCustomer: typeof emitToCustomer;
    emitToCustomerRestaurant: typeof emitToCustomerRestaurant;
    emitToMainBranch: typeof emitToMainBranch;
    emitToBranch: typeof emitToBranch;
    emitToAllBranches: typeof emitToAllBranches;
};
export default _default;
//# sourceMappingURL=index.d.ts.map