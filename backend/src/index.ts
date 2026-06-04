import express from 'express';
import { createServer } from 'http';
import { Server } from 'socket.io';
import cors from 'cors';
import dotenv from 'dotenv';
import path from 'path';
import prisma from './lib/prisma';
import { initRestaurant } from './seed/init';

dotenv.config();

// ── CORS ─────────────────────────────────────────────────────────────────────
const _rawCorsOrigin = process.env.CORS_ORIGIN || '*';
const _allowedOrigins = _rawCorsOrigin.split(',').map((o) => o.trim()).filter(Boolean);
const _corsOriginFn = (origin: string | undefined, callback: (err: Error | null, allow?: boolean) => void) => {
  if (!origin) return callback(null, true);
  if (_allowedOrigins.includes('*')) return callback(null, true);
  if (_allowedOrigins.includes(origin)) return callback(null, true);
  if (/^https?:\/\/localhost(:\d+)?$/.test(origin)) return callback(null, true);
  if (/^https?:\/\/127\.0\.0\.1(:\d+)?$/.test(origin)) return callback(null, true);
  callback(new Error(`CORS: origin ${origin} not allowed`));
};

const app = express();
const httpServer = createServer(app);
const io = new Server(httpServer, {
  cors: {
    origin: _allowedOrigins.includes('*') ? true : _allowedOrigins,
    methods: ['GET', 'POST'],
  },
  pingTimeout: 60000,
  pingInterval: 25000,
});

export { prisma, io as socketIO };

// ── Middleware ───────────────────────────────────────────────────────────────
app.use(cors({ origin: _corsOriginFn, credentials: true }));
app.use(express.json({ limit: '10mb' }));
app.use(express.urlencoded({ limit: '10mb', extended: true }));

// ── Public routes (no auth) ──────────────────────────────────────────────────
import menuRoutes from './routes/public/menu';
import checkoutRoutes from './routes/public/checkout';
import orderStatusRoutes from './routes/public/order-status';
import customerRoutes from './routes/public/customer';
import webOrderRoutes from './routes/public/web_orders';

app.use('/api/menu', menuRoutes);
app.use('/api/checkout', checkoutRoutes);
app.use('/api/order-status', orderStatusRoutes);
app.use('/api/customer', customerRoutes);
app.use('/api/web-orders', webOrderRoutes);

// ── POS routes (JWT or API key auth) ─────────────────────────────────────────
import posAuthRoutes from './routes/pos/auth';
import posCatalogRoutes from './routes/pos/catalog';
import posOrderRoutes from './routes/pos/orders';
import posShiftRoutes from './routes/pos/shifts';
import posCustomerRoutes from './routes/pos/customers';
import posAreaRoutes from './routes/pos/areas';
import posDriverRoutes from './routes/pos/drivers';
import posExpenseRoutes from './routes/pos/expenses';
import posReportRoutes from './routes/pos/reports';
import posUserRoutes from './routes/pos/users';
import posBranchRoutes from './routes/pos/branches';
import posRestaurantRoutes from './routes/pos/restaurants';
import posSyncRoutes from './routes/pos/sync';

app.use('/api/pos/auth', posAuthRoutes);
app.use('/api/pos/catalog', posCatalogRoutes);
app.use('/api/pos/orders', posOrderRoutes);
app.use('/api/pos/shifts', posShiftRoutes);
app.use('/api/pos/customers', posCustomerRoutes);
app.use('/api/pos/areas', posAreaRoutes);
app.use('/api/pos/drivers', posDriverRoutes);
app.use('/api/pos/expenses', posExpenseRoutes);
app.use('/api/pos/reports', posReportRoutes);
app.use('/api/pos/users', posUserRoutes);
app.use('/api/pos/branches', posBranchRoutes);
app.use('/api/pos/restaurants', posRestaurantRoutes);
app.use('/api/pos/sync', posSyncRoutes);

// ── Admin routes ─────────────────────────────────────────────────────────────
import adminDashboardRoutes from './routes/admin/dashboard';
app.use('/api/admin/dashboard', adminDashboardRoutes);

// ── Static files (Customer Web Flutter build) ────────────────────────────────
const customerWebPath = path.join(__dirname, '../../customer_web/build/web');
app.use(express.static(customerWebPath));
app.use('/uploads', express.static(path.join(__dirname, '../public/uploads')));

// ── Catch-all: SPA index.html for non-API routes ─────────────────────────────
app.get('*', (req, res, next) => {
  if (req.path.startsWith('/api/') || req.path.startsWith('/socket.io/') || req.path.startsWith('/uploads/')) {
    return next();
  }
  res.sendFile(path.join(customerWebPath, 'index.html'), (err) => {
    if (err) res.status(404).send('Web app not built yet. Run: flutter build web (in customer_Web)');
  });
});

// ── Error handler ────────────────────────────────────────────────────────────
app.use((err: any, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
  console.error(err.stack);
  res.status(500).json({ error: 'Internal server error', message: err.message });
});

// ── Socket setup ─────────────────────────────────────────────────────────────
import { setupSocket } from './socket';
setupSocket(io);
app.set('io', io);

// ── Start ────────────────────────────────────────────────────────────────────
const PORT = process.env.PORT || 5000;

httpServer.listen(PORT, async () => {
  console.log(`QuickServe API running on port ${PORT}`);

  try {
    const restaurant = await initRestaurant();
    const branchCount = await prisma.branch.count({ where: { restaurantId: restaurant.id } });
    console.log(`Serving ${branchCount} branch(es)`);
  } catch (e) {
    console.error('Failed to initialize:', e);
  }
});

export default app;
