import { Router } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

router.get('/users', async (_req, res) => {
  try {
    console.log('=== DEBUG: Fetching all users ===');
    const allUsers = await prisma.user.findMany();
    console.log(`Found ${allUsers.length} users in database`);
    allUsers.forEach(u => {
      console.log(`  - ID: ${u.id}, Name: ${u.name}, Role: ${u.role}, Active: ${u.isActive}`);
    });
    res.json({
      count: allUsers.length,
      users: allUsers.map(u => ({
        id: u.id,
        name: u.name,
        role: u.role,
        isActive: u.isActive,
        branchId: u.branchId,
      })),
    });
  } catch (error: any) {
    console.error('Debug error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
