import { Router } from 'express';
import { prisma } from '../../index';
import { requireAdmin, AuthRequest } from '../../middleware/auth';
import { guardBranch } from './_branchGuard';

const router = Router({ mergeParams: true });

router.get('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { search, limit } = req.query;
    const where: any = { branchId };
    if (search) {
      where.OR = [
        { name: { contains: search as string } },
        { phone: { contains: search as string } },
      ];
    }
    const customers = await prisma.customer.findMany({
      where,
      include: { addresses: { include: { area: true } } },
      orderBy: { lastOrderAt: 'desc' },
      take: limit ? parseInt(limit as string) : 100,
    });
    res.json(customers);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.get('/:customerId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, customerId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const customer = await prisma.customer.findFirst({
      where: { id: customerId, branchId },
      include: { addresses: { include: { area: true } }, orders: { orderBy: { createdAt: 'desc' }, take: 10 } },
    });
    if (!customer) return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
    res.json(customer);
  } catch (e: any) { res.status(500).json({ error: e.message }); }
});

router.post('/', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const { phone, name } = req.body;
    if (!phone) return res.status(400).json({ error: 'رقم الهاتف مطلوب' });
    const existing = await prisma.customer.findFirst({ where: { branchId, phone } });
    if (existing) return res.status(400).json({ error: 'العميل موجود بالفعل في هذا الفرع' });
    const now = new Date();
    const customer = await prisma.customer.create({
      data: { branchId, phone, name: name || null, totalOrders: 0, totalSpent: 0, firstOrderAt: now, lastOrderAt: now },
    });
    console.log(`✅ Customer created in branch ${branchId}: ${phone}`);
    res.status(201).json(customer);
  } catch (e: any) {
    console.error('Create customer error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.put('/:customerId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, customerId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const existing = await prisma.customer.findFirst({ where: { id: customerId, branchId } });
    if (!existing) return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
    const { name, phone } = req.body;
    const customer = await prisma.customer.update({
      where: { id: customerId },
      data: {
        ...(name !== undefined && { name }),
        ...(phone !== undefined && { phone }),
      },
    });
    console.log(`✅ Customer updated in branch ${branchId}: ${customer.phone}`);
    res.json(customer);
  } catch (e: any) {
    console.error('Update customer error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:customerId', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, customerId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const customer = await prisma.customer.findFirst({ where: { id: customerId, branchId } });
    if (!customer) return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
    const orderCount = await prisma.order.count({ where: { customerId } });
    if (orderCount > 0) {
      await prisma.customer.update({ where: { id: customerId }, data: { isActive: false } });
      return res.json({ success: true, softDelete: true, message: 'تم تعطيل العميل لوجود طلبات مرتبطة به' });
    }
    await prisma.customerAddress.deleteMany({ where: { customerId } });
    await prisma.customer.delete({ where: { id: customerId } });
    console.log(`🗑️ Customer deleted from branch ${branchId}: ${customer.phone}`);
    res.json({ success: true, hardDelete: true, message: 'تم حذف العميل بنجاح' });
  } catch (e: any) {
    console.error('Delete customer error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.post('/:customerId/reactivate', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, customerId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const customer = await prisma.customer.findFirst({ where: { id: customerId, branchId } });
    if (!customer) return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
    const updated = await prisma.customer.update({
      where: { id: customerId },
      data: { isActive: true },
    });
    console.log(`✅ Customer reactivated in branch ${branchId}: ${updated.phone}`);
    res.json(updated);
  } catch (e: any) {
    console.error('Reactivate customer error:', e);
    res.status(500).json({ error: e.message });
  }
});

router.delete('/:customerId/force', requireAdmin, async (req: AuthRequest, res) => {
  try {
    const { branchId, customerId } = req.params;
    if (!await guardBranch(req, res, branchId)) return;
    const customer = await prisma.customer.findFirst({ where: { id: customerId, branchId } });
    if (!customer) return res.status(404).json({ error: 'العميل غير موجود في هذا الفرع' });
    const orderCount = await prisma.order.count({ where: { customerId } });
    // CustomerAddress cascade-deletes; Order.customerId → NULL via onDelete: SetNull
    // Orders retain customerPhone + customerName (denormalized fields)
    await prisma.customer.delete({ where: { id: customerId } });
    console.log(`💥 Customer FORCE DELETED from branch ${branchId}: ${customer.name || customer.phone} (${orderCount} orders preserved)`);
    res.json({ success: true, forceDelete: true, message: 'تم الحذف النهائي للعميل', orderCount });
  } catch (e: any) {
    console.error('Force delete customer error:', e);
    res.status(500).json({ error: e.message });
  }
});

export default router;
