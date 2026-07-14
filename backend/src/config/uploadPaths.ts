import path from 'path';

// Base directory for all uploaded files (product images, slide images, etc).
// Defaults to backend/uploads (ephemeral — wiped on every Railway deploy).
// Set UPLOADS_DIR to a path inside a persistent volume (e.g. the existing
// volume mounted at /app/prisma/data) so uploads survive deploys/restarts.
export const uploadsRootDir = process.env.UPLOADS_DIR
  ? process.env.UPLOADS_DIR
  : path.join(__dirname, '../../uploads');

export const productsUploadsDir = path.join(uploadsRootDir, 'products');
export const slidesUploadsDir = path.join(uploadsRootDir, 'slides');
