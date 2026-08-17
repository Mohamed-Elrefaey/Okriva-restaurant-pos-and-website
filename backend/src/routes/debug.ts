import { Router } from 'express';
import { prisma } from '../db';
import { fail } from '../http-errors';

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
    fail(res, error, 'routes/debug GET /users');
  }
});

export default router;
