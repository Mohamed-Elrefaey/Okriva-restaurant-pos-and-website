const { PrismaClient } = require('@prisma/client');
const bcrypt = require('bcryptjs');
const p = new PrismaClient();
(async () => {
  const r = await p.restaurant.findFirst({ orderBy: { createdAt: 'asc' } });
  if (!r) throw new Error('no restaurant');
  const b = await p.branch.upsert({
    where: { id: 'gate-branch' },
    update: { isActive: true, apiKey: 'qs_gate_key', restaurantId: r.id },
    create: {
      id: 'gate-branch', name: 'Gate Test', nameAr: 'اختبار',
      restaurantId: r.id, isActive: true, apiKey: 'qs_gate_key',
    },
  });
  const c = await p.category.upsert({
    where: { id: 'gate-cat' }, update: { branchId: b.id },
    create: { id: 'gate-cat', name: 'C', nameAr: 'ق', branchId: b.id },
  });
  await p.product.upsert({
    where: { id: 'gate-prod' }, update: { branchId: b.id, categoryId: c.id },
    create: { id: 'gate-prod', name: 'P', nameAr: 'م', price: 10, branchId: b.id, categoryId: c.id },
  });
  await p.user.upsert({
    where: { id: 'gate-admin' },
    update: { role: 'ADMIN', branchId: b.id, isActive: true, pin: await bcrypt.hash('7781', 10) },
    create: { id: 'gate-admin', name: 'Gate Admin', pin: await bcrypt.hash('7781', 10), role: 'ADMIN', branchId: b.id, isActive: true },
  });
  await p.user.upsert({
    where: { id: 'gate-cashier' },
    update: { role: 'CASHIER', branchId: b.id, isActive: true, pin: await bcrypt.hash('7782', 10) },
    create: { id: 'gate-cashier', name: 'Gate Cashier', pin: await bcrypt.hash('7782', 10), role: 'CASHIER', branchId: b.id, isActive: true },
  });
  console.log('gate seed ok');
  await p.$disconnect();
})();
