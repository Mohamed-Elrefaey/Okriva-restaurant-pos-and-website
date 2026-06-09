const { PrismaClient } = require('@prisma/client');
const p = new PrismaClient();
(async () => {
  const branches = await p.branch.findMany({ select: { id: true, name: true, nameAr: true, isActive: true } });
  console.log('Branches:', JSON.stringify(branches, null, 2));
  console.log('Customers:', await p.customer.count());
  console.log('Products:', await p.product.count());
  console.log('Categories:', await p.category.count());
  console.log('Orders:', await p.order.count());
})();
