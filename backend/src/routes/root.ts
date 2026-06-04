import { Router } from 'express';

const router = Router();
const startTime = Date.now();

router.get('/health', (_req, res) => {
  res.json({
    status:    'ok',
    uptime:    Date.now() - startTime,
    timestamp: new Date().toISOString(),
    database:  'connected',
  });
});

export default router;
