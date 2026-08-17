import { Router } from 'express';
import { resolveBranchIdForRequest } from './_helpers';
import { prisma } from '../../db';
import { fail } from '../../http-errors';

const router = Router();

async function resolveBranchId(req: any, urlId: string): Promise<string | null> {
  const branch = await prisma.branch.findUnique({ where: { id: urlId }, select: { id: true } });
  if (branch) return urlId;
  return resolveBranchIdForRequest(req);
}

router.get('/:id/customers', async (req: any, res) => {
  try {
    const { id } = req.params;
    const { search } = req.query;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const where: Record<string, unknown> = { branchId };
    if (search && String(search).trim()) {
      const s = String(search).trim();
      where.OR = [{ name: { contains: s } }, { phone: { contains: s } }];
    }
    const customers = await prisma.customer.findMany({
      where,
      include: { addresses: true },
      orderBy: { name: 'asc' },
    });
    res.json(customers);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers GET /:id/customers');
  }
});

router.post('/:id/customers', async (req: any, res) => {
  try {
    const { id } = req.params;
    const { name, phone, address } = req.body || {};
    if (!name || !phone) return res.status(400).json({ error: 'Name and phone are required' });
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });

    // If phone already exists, update name and add address if new
    const existing = await prisma.customer.findUnique({ where: { phone } });
    if (existing) {
      const data: Record<string, unknown> = {};
      if (name !== undefined) data.name = name;
      await prisma.customer.update({ where: { id: existing.id }, data });

      if (address && typeof address === 'object' && address.address) {
        const addrText = String(address.address).trim();
        const dup = await prisma.customerAddress.findFirst({
          where: { customerId: existing.id, address: addrText },
        });
        if (!dup) {
          await prisma.customerAddress.create({
            data: {
              customerId: existing.id,
              address: addrText,
              areaId: address.areaId || null,
              label: address.label || null,
              building: address.building || null,
              floor: address.floor || null,
              apartment: address.apartment || null,
              landmark: address.landmark || null,
              isDefault: address.isDefault === true || address.isDefault === 1,
            },
          });
        }
      }

      const result = await prisma.customer.findUnique({
        where: { id: existing.id },
        include: { addresses: true },
      });
      return res.json(result);
    }

    // New customer
    const customer = await prisma.customer.create({
      data: { name, phone, branchId },
    });

    if (address && typeof address === 'object' && address.address) {
      await prisma.customerAddress.create({
        data: {
          customerId: customer.id,
          address: String(address.address).trim(),
          areaId: address.areaId || null,
          label: address.label || null,
          building: address.building || null,
          floor: address.floor || null,
          apartment: address.apartment || null,
          landmark: address.landmark || null,
          isDefault: address.isDefault === true || address.isDefault === 1,
        },
      });
    }

    const result = await prisma.customer.findUnique({
      where: { id: customer.id },
      include: { addresses: true },
    });
    res.status(201).json(result);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers POST /:id/customers');
  }
});

router.put('/:id/customers/:customerId', async (req: any, res) => {
  try {
    const { id, customerId } = req.params;
    const { name, phone } = req.body || {};
    const data: Record<string, unknown> = {};
    if (name !== undefined) data.name = name;
    if (phone !== undefined) data.phone = phone;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const customer = await prisma.customer.update({ where: { id: customerId }, data });
    res.json(customer);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers PUT /:id/customers/:customerId');
  }
});

router.delete('/:id/customers/:customerId', async (req: any, res) => {
  try {
    const { id, customerId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    await prisma.order.updateMany({ where: { customerId }, data: { customerId: null } });
    await prisma.customer.delete({ where: { id: customerId } });
    res.json({ success: true, message: 'تم حذف العميل' });
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers DELETE /:id/customers/:customerId');
  }
});

router.get('/:id/customers/:customerId/orders', async (req: any, res) => {
  try {
    const { id, customerId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const orders = await prisma.order.findMany({
      where: { customerId },
      include: { items: true },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
    res.json(orders);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers GET /:id/customers/:customerId/orders');
  }
});

router.get('/:id/customers/:customerId/addresses', async (req: any, res) => {
  try {
    const { id, customerId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const addresses = await prisma.customerAddress.findMany({
      where: { customerId },
      orderBy: { lastUsedAt: 'desc' },
    });
    res.json(addresses);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers GET /:id/customers/:customerId/addresses');
  }
});

router.post('/:id/customers/:customerId/addresses', async (req: any, res) => {
  try {
    const { id, customerId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const { address, areaId, label, building, floor, apartment, landmark, isDefault } = req.body || {};
    if (!address) return res.status(400).json({ error: 'Address text is required' });

    const addrText = String(address).trim();
    const existing = await prisma.customerAddress.findFirst({
      where: { customerId, address: addrText },
    });
    if (existing) return res.json(existing);

    const created = await prisma.customerAddress.create({
      data: {
        customerId,
        address: addrText,
        areaId: areaId || null,
        label: label || null,
        building: building || null,
        floor: floor || null,
        apartment: apartment || null,
        landmark: landmark || null,
        isDefault: isDefault === true || isDefault === 1,
      },
    });
    res.status(201).json(created);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers POST /:id/customers/:customerId/addresses');
  }
});

router.put('/:id/customers/:customerId/addresses/:addressId', async (req: any, res) => {
  try {
    const { id, customerId, addressId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    const data: Record<string, unknown> = {};
    const allowed = ['address', 'areaId', 'label', 'building', 'floor', 'apartment', 'landmark', 'isDefault'];
    for (const key of allowed) {
      if (req.body[key] !== undefined) data[key] = req.body[key];
    }
    const updated = await prisma.customerAddress.update({ where: { id: addressId }, data });
    res.json(updated);
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers PUT /:id/customers/:customerId/addresses/:addressId');
  }
});

router.delete('/:id/customers/:customerId/addresses/:addressId', async (req: any, res) => {
  try {
    const { id, customerId, addressId } = req.params;
    const branchId = await resolveBranchId(req, id);
    if (!branchId) return res.status(404).json({ error: 'Branch not found' });
    await prisma.customerAddress.delete({ where: { id: addressId } });
    res.json({ success: true });
  } catch (err: any) {
    fail(res, err, 'routes/pos/branch-customers DELETE /:id/customers/:customerId/addresses/:addressId');
  }
});

export default router;
