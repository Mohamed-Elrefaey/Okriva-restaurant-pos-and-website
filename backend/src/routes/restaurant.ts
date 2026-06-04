import { Router } from 'express';
import { prisma } from '../index';
import { AuthRequest, requireAdmin } from '../middleware/auth';

const router = Router();

router.get('/info', async (req: AuthRequest, res) => {
  try {
    const slug = req.query.restaurantSlug as string || req.restaurantSlug;
    if (!slug) {
      return res.status(400).json({ error: 'معرف المطعم مطلوب' });
    }
    const restaurant = await prisma.branch.findUnique({
      where: { slug },
      select: {
        id: true,
        name: true,
        nameAr: true,
        slug: true,
        isActive: true,
        acceptingWebOrders: true,
        logoUrl: true,
      },
    });
    if (!restaurant) {
      return res.status(404).json({ error: 'المطعم غير موجود' });
    }
    res.json({ restaurant });
  } catch (error) {
    console.error('Restaurant info error:', error);
    res.status(500).json({ error: 'خطأ في جلب معلومات المطعم' });
  }
});

router.patch('/settings', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { acceptingWebOrders } = req.body;
    const branch = await prisma.branch.update({
      where: { id: req.branchId! },
      data: {
        ...(acceptingWebOrders !== undefined ? { acceptingWebOrders } : {}),
      },
      include: { restaurant: { select: { slug: true } } },
    });

    const restaurantSlug = branch.restaurant.slug;

    // Emit real-time event to POS and customer web clients
    const io = req.app.get('io');
    const eventData = {
      restaurantSlug,
      acceptingWebOrders: branch.acceptingWebOrders,
      timestamp: new Date().toISOString(),
    };

    // Notify POS (and admin) screens
    io.to(`pos_${req.branchId!}`).emit('web_orders_status_changed', eventData);
    io.to(`admin_${req.branchId!}`).emit('web_orders_status_changed', eventData);

    // Notify any customer web clients viewing this restaurant
    io.to(`restaurant_${restaurantSlug}`).emit('web_orders_status_changed', eventData);

    console.log(`📡 web_orders_status_changed emitted: acceptingWebOrders=${branch.acceptingWebOrders}`);

    res.json({
      id: branch.id,
      name: branch.name,
      nameAr: branch.nameAr,
      slug: branch.slug,
      isActive: branch.isActive,
      acceptingWebOrders: branch.acceptingWebOrders,
    });
  } catch (error) {
    console.error('Restaurant settings error:', error);
    res.status(500).json({ error: 'خطأ في تحديث الإعدادات' });
  }
});

export default router;
