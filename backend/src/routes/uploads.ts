import { Router, Request, Response, NextFunction } from 'express';
import multer      from 'multer';
import path        from 'path';
import fs          from 'fs';

const router = Router();

// Uploads land in backend/uploads/products/
// __dirname in compiled output = backend/dist/routes/ → go up two levels
const uploadsDir = path.join(__dirname, '../../uploads/products');
fs.mkdirSync(uploadsDir, { recursive: true });
console.log('✅ Uploads directory ready:', uploadsDir);

// ── Multer storage config ────────────────────────────────────────────────────
const storage = multer.diskStorage({
  destination: (_req, _file, cb) => cb(null, uploadsDir),
  filename:    (_req, file, cb) => {
    const ext  = path.extname(file.originalname).toLowerCase();
    const safe = ['.jpg', '.jpeg', '.png', '.webp'].includes(ext) ? ext : '.jpg';
    const name = `${Date.now()}-${Math.random().toString(36).slice(2)}${safe}`;
    cb(null, name);
  },
});

const upload = multer({
  storage,
  limits:     { fileSize: 5 * 1024 * 1024 }, // 5 MB max
  fileFilter: (_req, file, cb) => {
    const allowed = ['image/jpeg', 'image/jpg', 'image/png', 'image/webp'];
    if (allowed.includes(file.mimetype)) {
      cb(null, true);
    } else {
      cb(new Error('Only JPG, PNG, WebP images are allowed'));
    }
  },
});

// POST /api/uploads/image
router.post(
  '/image',
  upload.single('image'),
  (req: Request, res: Response) => {
    if (!req.file) {
      return res.status(400).json({ error: 'No file uploaded' });
    }

    const serverUrl = (process.env.SERVER_URL ?? '').replace(/\/$/, '')
      || `http://${req.get('host') ?? `localhost:${process.env.PORT ?? 5000}`}`;

    const url = `${serverUrl}/uploads/products/${req.file.filename}`;
    console.log(`✅ Image uploaded: ${url}`);
    return res.json({ url });
  },
);

// Multer error handler (file too large, wrong type, etc.)
router.use((err: any, _req: Request, res: Response, _next: NextFunction) => {
  if (err instanceof multer.MulterError || err?.message) {
    return res.status(400).json({ error: err.message });
  }
  return res.status(500).json({ error: 'Upload failed' });
});

export default router;
