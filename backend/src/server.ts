import express from 'express';
import cors from 'cors';
import path from 'path';

import authRoutes        from './routes/auth';
import restaurantsRoutes from './routes/restaurants';
import branchesRoutes    from './routes/branches';
import categoriesRoutes  from './routes/categories';
import productsRoutes    from './routes/products';
import extrasRoutes      from './routes/extras';
import areasRoutes       from './routes/areas';
import driversRoutes     from './routes/drivers';
import webOrdersRoutes   from './routes/web-orders';
import customerCompat    from './routes/customer-compat';
import posCatalogRoutes  from './routes/pos/catalog';
import posStatusRoutes   from './routes/pos/status';

export function buildApp(): express.Express {
  const app = express();

  // ── CORS ────────────────────────────────────────────────────────────────
  // Same-origin (no Origin header) always allowed.  Any localhost / 127.0.0.1
  // port is allowed for Flutter Web's random dev port.  Other origins follow
  // CORS_ORIGIN.
  const rawCors = (process.env.CORS_ORIGIN ?? '*').trim();
  const allowAll = rawCors === '*';
  const allowList = rawCors.split(',').map((o) => o.trim()).filter(Boolean);

  app.use(cors({
    origin: (origin, cb) => {
      if (!origin) return cb(null, true);
      if (allowAll) return cb(null, true);
      if (allowList.includes(origin)) return cb(null, true);
      if (/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) {
        return cb(null, true);
      }
      return cb(null, false);
    },
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization', 'X-Api-Key', 'X-Branch-Id', 'Cache-Control', 'Pragma'],
  }));
  app.options('*', cors());

  app.use(express.json({ limit: '20mb' }));
  app.use(express.urlencoded({ extended: true, limit: '20mb' }));

  // ── Public routes (web customer — no auth required to read) ─────────────
  app.use('/api/auth',        authRoutes);
  app.use('/api/restaurants', restaurantsRoutes);
  app.use('/api/branches',    branchesRoutes);
  app.use('/api/categories',  categoriesRoutes);
  app.use('/api/products',    productsRoutes);
  app.use('/api/extras',      extrasRoutes);
  app.use('/api/areas',       areasRoutes);
  app.use('/api/drivers',     driversRoutes);
  app.use('/api/web-orders',  webOrdersRoutes);
  app.use('/api/customer',    customerCompat);

  // ── POS routes (JWT required) ──────────────────────────────────────────
  app.use('/api/pos/catalog',  posCatalogRoutes);
  app.use('/api/pos/branches', posStatusRoutes);

  // ── Health check ───────────────────────────────────────────────────────
  app.get('/health', (_req, res) => res.json({ status: 'ok', time: new Date().toISOString() }));
  app.get('/api/health', (_req, res) => res.json({ status: 'ok' }));

  // ── Static: serve the Flutter customer web build, same-origin ──────────
  const webBuildPath = path.join(__dirname, '../../customer_Web/build/web');
  app.use(express.static(webBuildPath));
  app.get('*', (req, res, next) => {
    if (
      req.path.startsWith('/api/') ||
      req.path.startsWith('/socket.io/')
    ) return next();
    res.sendFile(path.join(webBuildPath, 'index.html'), (err) => {
      if (err) {
        res.status(404).send('Web app not built. Run: cd customer_Web && flutter build web');
      }
    });
  });

  // ── Last-resort error handler ──────────────────────────────────────────
  app.use((err: any, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
    console.error('Unhandled error:', err);
    res.status(500).json({ error: 'Internal server error', message: err?.message ?? String(err) });
  });

  return app;
}
