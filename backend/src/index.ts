import dotenv from 'dotenv';
dotenv.config();

import http from 'http';
import { Server as IOServer } from 'socket.io';
import { PrismaClient } from '@prisma/client';

import { buildApp }    from './server';
import { setupSocket } from './socket';

const PORT = Number(process.env.PORT ?? 5000);

const app    = buildApp();
const server = http.createServer(app);
const io     = new IOServer(server, {
  cors: { origin: true, credentials: true },
  pingTimeout:  60000,
  pingInterval: 25000,
});
setupSocket(io);

// Light-touch first-start announce: confirm the seeded restaurant is present.
const prisma = new PrismaClient();

server.listen(PORT, async () => {
  console.log(`🚀 QuickServe API running on port ${PORT}`);
  console.log(`🔌 Socket.io ready`);
  console.log(`🌐 Web customer: http://localhost:${PORT}`);
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true } } },
    });
    if (!r) {
      console.warn('⚠️  No restaurant found. Run: npm run db:seed');
    } else {
      console.log(`🏪 Restaurant: ${r.name} (${r.id})`);
      r.branches.forEach((b) =>
        console.log(`   ↳ branch: ${b.name} (${b.id}) ${b.acceptingWebOrders ? '✅ web-orders' : '❌ web-orders'}`),
      );
    }
  } catch (e: any) {
    console.warn('⚠️  DB not ready (run db:push / db:seed):', e.message);
  }
});

function shutdown(reason: string) {
  console.log(`👋 shutting down (${reason})`);
  server.close(() => {
    prisma.$disconnect().finally(() => process.exit(0));
  });
}
process.on('SIGINT',  () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
