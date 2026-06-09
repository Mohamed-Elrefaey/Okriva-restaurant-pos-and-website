import dotenv from 'dotenv';
dotenv.config();

import http from 'http';
import { Server as IOServer } from 'socket.io';
import { PrismaClient } from '@prisma/client';

import { buildApp }    from './server';
import { setupSocket }       from './socket';

const PORT = Number(process.env.PORT ?? 5000);

const app    = buildApp();
const server = http.createServer(app);
const io     = new IOServer(server, {
  cors: { origin: true, credentials: true },
  pingTimeout:  60000,
  pingInterval: 25000,
});
setupSocket(io);

const prisma = new PrismaClient();

server.listen(PORT, async () => {
  console.log(`🚀 QuickServe API running on port ${PORT}`);
  console.log(`🔌 Socket.io ready`);
  try {
    const r = await prisma.restaurant.findFirst({
      include: { branches: { where: { isActive: true } } },
    });
    if (!r) {
      console.warn('⚠️  No restaurant found.');
    } else {
      console.log(`🏪 Restaurant: ${r.name}`);
    }
    const userCount = await prisma.user.count();
    console.log(`📊 Users in DB: ${userCount}`);
    if (userCount > 0) {
      const users = await prisma.user.findMany({
        select: { id: true, name: true, role: true, isActive: true },
        orderBy: { role: 'asc' },
      });
      users.forEach(u => console.log(`     ${u.name} (${u.role}) active=${u.isActive}`));
    }
    console.log(`✅ Server ready — API: http://localhost:${PORT}/api`);
    console.log(`📡 Server status: ONLINE`);
  } catch (e: any) {
    console.warn('⚠️  DB check failed:', e.message);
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
