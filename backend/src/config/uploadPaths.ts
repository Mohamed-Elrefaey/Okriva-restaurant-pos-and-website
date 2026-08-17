import path from 'path';

// Base directory for all uploaded files (product images, slide images, etc).
//
// Railway deploys replace the application filesystem, so backend/uploads
// disappears on every deployment. The project volume is mounted at
// /app/prisma/data; automatically use it in Railway unless the operator
// explicitly provides UPLOADS_DIR. Local desktop/server installs retain the
// portable backend/uploads location.
const configuredUploadsDir = process.env.UPLOADS_DIR?.trim();
const isRailway = Boolean(
  process.env.RAILWAY_ENVIRONMENT || process.env.RAILWAY_PROJECT_ID,
);

export const uploadsRootDir = configuredUploadsDir ||
  (isRailway
      ? '/app/prisma/data/uploads'
      : path.join(__dirname, '../../uploads'));

export const productsUploadsDir = path.join(uploadsRootDir, 'products');
export const slidesUploadsDir = path.join(uploadsRootDir, 'slides');
