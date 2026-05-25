import { Router } from 'express';
import { PrismaClient } from '@prisma/client';
import { requireAuth, requireAdmin, AuthRequest } from '../middleware/auth';
import { socketIO } from '../index';

const router = Router();
const prisma = new PrismaClient();

router.get('/', requireAuth, async (req: AuthRequest, res) => {
  try {
    // Respect X-Branch-ID header when set (branch switching), fallback to JWT
    const branchId = (req.headers['x-branch-id'] as string) || req.user?.branchId;

    if (!branchId) {
      return res.status(400).json({ error: 'Restaurant ID not found' });
    }

    const areas = await prisma.area.findMany({
      where: { branchId: branchId },
      orderBy: { nameAr: 'asc' }
    });

    console.log(`📋 Retrieved ${areas.length} areas for branch ${branchId}`);
    res.json(areas);

  } catch (error: any) {
    console.error('Get areas error:', error);
    res.status(500).json({ error: error.message });
  }
});

router.get('/active', async (req, res) => {
  try {
    const { restaurantSlug } = req.query;

    if (!restaurantSlug) {
      return res.status(400).json({ error: 'Restaurant slug is required' });
    }

    const restaurant = await prisma.branch.findUnique({
      where: { slug: restaurantSlug as string, isActive: true }
    });

    if (!restaurant) {
      return res.status(404).json({ error: 'Restaurant not found' });
    }

    const areas = await prisma.area.findMany({
      where: { branchId: restaurant.id,
        isActive: true
      },
      orderBy: { deliveryFee: 'asc' }
    });

    console.log(`🌐 Public areas request for ${restaurant.name}: ${areas.length} areas`);
    res.json(areas);

  } catch (error: any) {
    console.error('Get active areas error:', error);
    res.status(500).json({ error: error.message });
  }
});

router.get('/:id', requireAuth, async (req: AuthRequest, res) => {
  try {
    const { id } = req.params;
    const branchId = req.user?.branchId;

    const area = await prisma.area.findFirst({
      where: { id, branchId }
    });

    if (!area) {
      return res.status(404).json({ error: 'Area not found' });
    }

    res.json(area);

  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { name, nameAr, deliveryFee, minOrder, estimatedTime } = req.body;
    const branchId = req.user?.branchId;

    if (!branchId) {
      return res.status(400).json({ error: 'Restaurant ID not found' });
    }

    if (!nameAr || deliveryFee === undefined) {
      return res.status(400).json({ error: 'الاسم ورسوم التوصيل مطلوبان' });
    }

    const existing = await prisma.area.findFirst({
      where: { branchId: branchId,
        nameAr: nameAr
      }
    });

    if (existing) {
      return res.status(400).json({ error: 'هذه المنطقة موجودة بالفعل' });
    }

    const area = await prisma.area.create({
      data: {
        name: name || nameAr,
        nameAr: nameAr,
        deliveryFee: deliveryFee,
        minOrder: minOrder || 0,
        estimatedTime: estimatedTime || 30,
        branchId,
        isActive: true
      }
    });

    console.log(`✅ New area created: ${area.nameAr} for restaurant ${branchId}`);
    if (socketIO) socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
    res.status(201).json(area);

  } catch (error: any) {
    console.error('Create area error:', error);
    res.status(500).json({ error: error.message });
  }
});

router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { id } = req.params;
    const { name, nameAr, deliveryFee, minOrder, estimatedTime, isActive } = req.body;
    const branchId = req.user?.branchId;

    const area = await prisma.area.updateMany({
      where: { id, branchId },
      data: {
        name,
        nameAr,
        deliveryFee,
        minOrder: minOrder ?? 0,
        estimatedTime: estimatedTime ?? 30,
        isActive
      }
    });

    if (area.count === 0) {
      return res.status(404).json({ error: 'Area not found' });
    }

    const updated = await prisma.area.findFirst({ where: { id, branchId } });
    console.log(`✏️ Area updated: ${updated?.nameAr}`);
    if (socketIO) socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
    res.json(updated);

  } catch (error: any) {
    console.error('Update area error:', error);
    res.status(500).json({ error: error.message });
  }
});

router.delete('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { id } = req.params;
    const branchId = req.user?.branchId;

    const area = await prisma.area.findFirst({
      where: { id, branchId },
      include: {
        orders: { take: 1 },
        addresses: { take: 1 }
      }
    });

    if (!area) {
      return res.status(404).json({ error: 'Area not found' });
    }

    const hasRelatedData = area.orders.length > 0 || area.addresses.length > 0;

    if (hasRelatedData) {
      await prisma.area.update({
        where: { id },
        data: { isActive: false }
      });
      console.log(`🔴 Area deactivated (soft delete): ${area.nameAr}`);
      if (socketIO) socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
      res.json({ success: true, message: 'تم تعطيل المنطقة (مرتبطة بطلبات سابقة)' });
    } else {
      await prisma.area.delete({ where: { id } });
      console.log(`🗑️ Area deleted: ${area.nameAr}`);
      if (socketIO) socketIO.to(`pos_${branchId}`).emit('areas:updated', { branchId });
      res.json({ success: true, message: 'تم حذف المنطقة نهائياً' });
    }

  } catch (error: any) {
    console.error('Delete area error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
