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

const ALLOWED_MIMES = ['image/jpeg', 'image/jpg', 'image/png', 'image/webp', 'image/gif'];
const ALLOWED_EXTS  = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

const upload = multer({
  storage,
  limits:     { fileSize: 10 * 1024 * 1024 }, // 10 MB max
  fileFilter: (_req, file, cb) => {
    const ext = path.extname(file.originalname).toLowerCase();
    // Accept known image MIME types OR application/octet-stream with a valid image extension
    // (Flutter's http package sends octet-stream when no contentType is set)
    const mimeOk = ALLOWED_MIMES.includes(file.mimetype);
    const extOk  = ALLOWED_EXTS.includes(ext);
    if (mimeOk || (file.mimetype === 'application/octet-stream' && extOk)) {
      cb(null, true);
    } else {
      console.log(`Rejected upload: mime=${file.mimetype} ext=${ext}`);
      cb(new Error(`Unsupported file type (${file.mimetype}). Use JPG, PNG, or WebP.`));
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

    // Use SERVER_URL from .env (LAN IP) so all clients — mobile, POS, web —
    // can load the image via the same accessible address. req.protocol
    // defaults to 'http' behind Railway's reverse proxy unless Express is
    // told to trust X-Forwarded-Proto (see `app.set('trust proxy', ...)`
    // in server.ts) — 'https' is the correct fallback default regardless,
    // since this server is never reached over plain HTTP in any real
    // deployment (only local dev, which overrides SERVER_URL anyway).
    const host = req.get('host') ?? `localhost:${process.env.PORT ?? 5000}`;
    const isLocal = /^(localhost|127\.0\.0\.1)(:\d+)?$/.test(host);
    const protocol = isLocal ? (req.protocol ?? 'http') : 'https';
    const serverUrl = (process.env.SERVER_URL ?? '').replace(/\/$/, '')
        || `${protocol}://${host}`;
    const url = `${serverUrl}/uploads/products/${req.file.filename}`;

    console.log(`✅ Image uploaded: ${url}`);
    return res.json({ url, filename: req.file.filename });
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
