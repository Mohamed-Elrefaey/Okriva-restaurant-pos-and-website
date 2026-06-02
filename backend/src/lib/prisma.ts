import { PrismaClient } from '@prisma/client';

// Single shared PrismaClient instance for the whole process.
// Avoids multiple connection pools (especially important for SQLite).
const prisma = new PrismaClient();

export default prisma;
