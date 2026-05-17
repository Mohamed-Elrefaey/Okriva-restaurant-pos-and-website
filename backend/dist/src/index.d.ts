import { Server } from 'socket.io';
import { PrismaClient } from '@prisma/client';
declare const app: import("express-serve-static-core").Express;
export declare const prisma: PrismaClient<import(".prisma/client").Prisma.PrismaClientOptions, never, import("@prisma/client/runtime/library").DefaultArgs>;
export declare const socketIO: Server<import("socket.io").DefaultEventsMap, import("socket.io").DefaultEventsMap, import("socket.io").DefaultEventsMap, any>;
export default app;
//# sourceMappingURL=index.d.ts.map