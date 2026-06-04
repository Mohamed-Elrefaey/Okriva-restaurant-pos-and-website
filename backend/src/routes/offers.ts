import { Router } from 'express';
import { prisma } from '../index';
import { AuthRequest, requireAdmin } from '../middleware/auth';

const router = Router();

function computeOffer(normalPrice: number, offerPrice: number) {
  const discountAmount = normalPrice - offerPrice;
  const discountPercent = normalPrice > 0 ? Math.round((discountAmount / normalPrice) * 100) : 0;
  return { discountAmount, discountPercent };
}

function parseOfferBody(body: any) {
  const {
    name, nameAr, imageUrl, normalPrice, offerPrice,
    startDate, endDate, isActive, displayOrder, branchId, items,
  } = body;

  const np = Number(normalPrice) || 0;
  const op = Number(offerPrice) || 0;
  const { discountAmount, discountPercent } = computeOffer(np, op);

  return {
    name: name || '',
    nameAr: nameAr || '',
    imageUrl: imageUrl || null,
    normalPrice: np,
    offerPrice: op,
    discountAmount,
    discountPercent,
    startDate: startDate ? new Date(startDate) : null,
    endDate: endDate ? new Date(endDate) : null,
    isActive: isActive !== undefined ? isActive : true,
    displayOrder: displayOrder || 0,
    branchId,
    items: items || [],
  };
}

// GET /api/offers — list offers for a branch
router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branchId = req.user?.branchId;
    if (!branchId) return res.status(400).json({ error: 'Branch ID not found' });

    const offers = await prisma.offer.findMany({
      where: { branchId },
      include: { items: true },
      orderBy: { displayOrder: 'asc' },
    });

    res.json({ success: true, offers });
  } catch (error: any) {
    console.error('Get offers error:', error);
    res.status(500).json({ error: error.message });
  }
});

// GET /api/offers/:id
router.get('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const offer = await prisma.offer.findUnique({
      where: { id: req.params.id },
      include: { items: true },
    });
    if (!offer) return res.status(404).json({ error: 'العرض غير موجود' });
    res.json({ success: true, offer });
  } catch (error: any) {
    console.error('Get offer error:', error);
    res.status(500).json({ error: error.message });
  }
});

// POST /api/offers — create offer
router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const branchId = req.user?.branchId;
    if (!branchId) return res.status(400).json({ error: 'Branch ID not found' });

    const data = parseOfferBody({ ...req.body, branchId });

    const offer = await prisma.offer.create({
      data: {
        name: data.name,
        nameAr: data.nameAr,
        imageUrl: data.imageUrl,
        normalPrice: data.normalPrice,
        offerPrice: data.offerPrice,
        discountAmount: data.discountAmount,
        discountPercent: data.discountPercent,
        startDate: data.startDate,
        endDate: data.endDate,
        isActive: data.isActive,
        displayOrder: data.displayOrder,
        branchId: data.branchId,
        items: {
          create: data.items.map((item: any) => ({
            productId: item.productId,
            productName: item.productName || '',
            sizeId: item.sizeId || null,
            sizeName: item.sizeName || null,
            quantity: item.quantity || 1,
            unitPrice: item.unitPrice || 0,
            totalPrice: item.totalPrice || 0,
          })),
        },
      },
      include: { items: true },
    });

    res.json({ success: true, offer });
  } catch (error: any) {
    console.error('Create offer error:', error);
    res.status(500).json({ error: error.message });
  }
});

// PUT /api/offers/:id — update offer
router.put('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const data = parseOfferBody(req.body);

    // Delete old items, re-create
    await prisma.offerItem.deleteMany({ where: { offerId: req.params.id } });

    const offer = await prisma.offer.update({
      where: { id: req.params.id },
      data: {
        name: data.name,
        nameAr: data.nameAr,
        imageUrl: data.imageUrl,
        normalPrice: data.normalPrice,
        offerPrice: data.offerPrice,
        discountAmount: data.discountAmount,
        discountPercent: data.discountPercent,
        startDate: data.startDate,
        endDate: data.endDate,
        isActive: data.isActive,
        displayOrder: data.displayOrder,
        items: {
          create: data.items.map((item: any) => ({
            productId: item.productId,
            productName: item.productName || '',
            sizeId: item.sizeId || null,
            sizeName: item.sizeName || null,
            quantity: item.quantity || 1,
            unitPrice: item.unitPrice || 0,
            totalPrice: item.totalPrice || 0,
          })),
        },
      },
      include: { items: true },
    });

    res.json({ success: true, offer });
  } catch (error: any) {
    console.error('Update offer error:', error);
    res.status(500).json({ error: error.message });
  }
});

// DELETE /api/offers/:id
router.delete('/:id', requireAdmin, async (req: AuthRequest, res) => {
  try {
    await prisma.offer.delete({ where: { id: req.params.id } });
    res.json({ success: true, message: 'تم حذف العرض' });
  } catch (error: any) {
    console.error('Delete offer error:', error);
    res.status(500).json({ error: error.message });
  }
});

// PATCH /api/offers/:id/toggle — toggle active status
router.patch('/:id/toggle', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const offer = await prisma.offer.findUnique({ where: { id: req.params.id } });
    if (!offer) return res.status(404).json({ error: 'العرض غير موجود' });

    const updated = await prisma.offer.update({
      where: { id: req.params.id },
      data: { isActive: !offer.isActive },
    });
    res.json({ success: true, offer: updated });
  } catch (error: any) {
    console.error('Toggle offer error:', error);
    res.status(500).json({ error: error.message });
  }
});

export default router;
