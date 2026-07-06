import { Router, Request } from 'express';
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();
const router = Router();

async function resolveBranchId(req: Request): Promise<string | null> {
  const headerId = req.headers['x-branch-id'] as string | undefined;
  if (headerId) {
    const b = await prisma.branch.findUnique({ where: { id: headerId }, select: { id: true } });
    if (b) return b.id;
  }
  const b = await prisma.branch.findFirst({ where: { isActive: true }, select: { id: true }, orderBy: { name: 'asc' } });
  return b?.id ?? null;
}

router.get('/', async (req: Request, res) => {
  try {
    const { search } = req.query;
    // Resolve via helper so an unknown X-Branch-Id (e.g. the desktop's local
    // branch UUID that doesn't exist on the server) falls back to the active
    // branch instead of filtering the list down to zero rows.
    const branchId = await resolveBranchId(req);
    const where: Record<string, unknown> = {};
    if (branchId) where.branchId = branchId;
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
    res.status(500).json({ error: err.message });
  }
});

router.post('/', async (req: Request, res) => {
  try {
    const { name, phone } = req.body || {};
    if (!name || !phone) return res.status(400).json({ error: 'Name and phone are required' });
    const branchId = req.body.branchId || (await resolveBranchId(req));
    if (!branchId) return res.status(400).json({ error: 'No active branch' });
    const customer = await prisma.customer.create({ data: { name, phone, branchId } });
    res.status(201).json(customer);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/phone/:phone', async (req: Request, res) => {
  try {
    const customer = await prisma.customer.findUnique({ where: { phone: req.params.phone } });
    if (!customer) return res.status(404).json({ error: 'Customer not found' });
    res.json(customer);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/find-or-create', async (req: Request, res) => {
  try {
    const { phone, name, address } = req.body || {};
    if (!phone) return res.status(400).json({ error: 'Phone is required' });
    const branchId = req.body.branchId || (await resolveBranchId(req));

    const customer = await prisma.customer.upsert({
      where: { phone },
      create: { name: name || phone, phone, branchId: branchId || '' },
      update: name ? { name } : {},
    });

    // If an address object was provided, add it — but only if it doesn't already exist
    if (address && typeof address === 'object' && address.address) {
      const addrText = String(address.address).trim();
      const existing = await prisma.customerAddress.findFirst({
        where: { customerId: customer.id, address: addrText },
      });
      if (!existing) {
        await prisma.customerAddress.create({
          data: {
            customerId: customer.id,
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

    // Return customer with addresses
    const result = await prisma.customer.findUnique({
      where: { id: customer.id },
      include: { addresses: true },
    });
    res.json(result);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/by-phone/:phone', async (req: Request, res) => {
  try {
    const customer = await prisma.customer.findUnique({
      where: { phone: req.params.phone },
      include: { addresses: true, orders: { take: 20, orderBy: { createdAt: 'desc' } } },
    });
    if (!customer) return res.status(404).json({ error: 'Customer not found' });
    const { addresses, orders, ...rest } = customer;
    res.json({
      ...rest,
      allAddresses: addresses,
      lastAddress: addresses.length > 0 ? addresses[addresses.length - 1] : null,
      totalOrders: orders.length,
      totalSpent: orders.reduce((sum, o) => sum + o.total, 0),
    });
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/:id', async (req: Request, res) => {
  try {
    const customer = await prisma.customer.findUnique({
      where: { id: req.params.id },
      include: { addresses: true },
    });
    if (!customer) return res.status(404).json({ error: 'Customer not found' });
    res.json(customer);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.put('/:id', async (req: Request, res) => {
  try {
    const { name, phone } = req.body || {};
    const data: Record<string, unknown> = {};
    if (name !== undefined) data.name = name;
    if (phone !== undefined) data.phone = phone;
    const customer = await prisma.customer.update({ where: { id: req.params.id }, data });
    res.json(customer);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.delete('/:id', async (req: Request, res) => {
  try {
    await prisma.order.updateMany({ where: { customerId: req.params.id }, data: { customerId: null } });
    await prisma.customer.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/:id/orders', async (req: Request, res) => {
  try {
    const orders = await prisma.order.findMany({
      where: { customerId: req.params.id },
      include: { items: true },
      orderBy: { createdAt: 'desc' },
    });
    res.json(orders);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.post('/:id/addresses', async (req: Request, res) => {
  try {
    const { id } = req.params;
    const { address, areaId, label, building, floor, apartment, landmark, isDefault } = req.body || {};
    if (!address) return res.status(400).json({ error: 'Address text is required' });

    const addrText = String(address).trim();
    const existing = await prisma.customerAddress.findFirst({
      where: { customerId: id, address: addrText },
    });
    if (existing) return res.json(existing);

    const created = await prisma.customerAddress.create({
      data: {
        customerId: id,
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
    res.status(500).json({ error: err.message });
  }
});

router.put('/addresses/:id', async (req: Request, res) => {
  try {
    const { id } = req.params;
    const data: Record<string, unknown> = {};
    const allowed = ['address', 'areaId', 'label', 'building', 'floor', 'apartment', 'landmark', 'isDefault'];
    for (const key of allowed) {
      if (req.body[key] !== undefined) data[key] = req.body[key];
    }
    const updated = await prisma.customerAddress.update({ where: { id }, data });
    res.json(updated);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

router.delete('/addresses/:id', async (req: Request, res) => {
  try {
    await prisma.customerAddress.delete({ where: { id: req.params.id } });
    res.json({ success: true });
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

export default router;
