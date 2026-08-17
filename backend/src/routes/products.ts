import { Router } from 'express';
import { resolveBranchId } from './_helpers';
import fs from 'fs';
import path from 'path';
import { productsUploadsDir } from '../config/uploadPaths';
import { prisma } from '../db';
import { fail } from '../http-errors';

const router = Router();

// GET /api/products?branchId=xxx&categoryId=yyy
router.get('/', async (req, res) => {
  try {
    const branchId = await resolveBranchId(req.query.branchId as string | undefined);
    if (!branchId) return res.json([]);

    const where: any = { branchId, isActive: true };
    const categoryId = req.query.categoryId as string | undefined;
    if (categoryId) where.categoryId = categoryId;

    const products = await prisma.product.findMany({
      where,
      select: {
        id: true, name: true, nameAr: true, description: true, imageUrl: true,
        type: true, price: true, prepTime: true, branchId: true, categoryId: true,
        isActive: true, isAvailable: true, showOnWeb: true,
        category: { select: { id: true, name: true, nameAr: true, imageUrl: true, branchId: true, isActive: true, showOnWeb: true, displayOrder: true } },
        sizes: {
          orderBy: { price: 'asc' },
          select: { id: true, productId: true, name: true, nameAr: true, price: true, sku: true, prepTime: true, isAvailable: true, showOnWeb: true },
        },
      },
      orderBy: { name: 'asc' },
    });
    return res.json(products);
  } catch (err: any) {
    console.error('GET /products:', err);
    return fail(res, err, 'routes/products GET /');
  }
});

// POST /api/products/upload-image — accepts base64 image, saves to disk, returns URL
router.post('/upload-image', async (req, res) => {
  try {
    const { image, fileName } = req.body as { image?: string; fileName?: string };
    if (!image || !fileName) {
      return res.status(400).json({ error: 'Missing image or fileName' });
    }

    // Decode base64 and validate size (max 10 MB)
    const buffer = Buffer.from(image, 'base64');
    if (buffer.length > 10 * 1024 * 1024) {
      return res.status(400).json({ error: 'Image too large (max 10 MB)' });
    }

    // Only allow safe image extensions
    const rawExt = path.extname(fileName).toLowerCase();
    const ext = ['.jpg', '.jpeg', '.png', '.webp', '.gif'].includes(rawExt) ? rawExt : '.jpg';
    const safeName = `${Date.now()}_${Math.random().toString(36).slice(2)}${ext}`;

    const uploadsDir = productsUploadsDir;
    if (!fs.existsSync(uploadsDir)) fs.mkdirSync(uploadsDir, { recursive: true });

    fs.writeFileSync(path.join(uploadsDir, safeName), buffer);

    // Build absolute URL — prefer SERVER_URL env var so web clients get the real IP
    // (req.get('host') returns 'localhost:5000' when called from the same machine)
    const baseUrl = process.env.SERVER_URL
      ? process.env.SERVER_URL.replace(/\/$/, '')
      : (() => {
          const protocol = (req.headers['x-forwarded-proto'] as string) || req.protocol || 'http';
          const host = req.get('host') ?? `localhost:5000`;
          return `${protocol}://${host}`;
        })();
    const url = `${baseUrl}/uploads/products/${safeName}`;

    return res.json({ url });
  } catch (err: any) {
    console.error('POST /products/upload-image:', err);
    return fail(res, err, 'routes/products POST /upload-image');
  }
});

export default router;
