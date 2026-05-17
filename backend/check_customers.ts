import { PrismaClient } from '@prisma/client';
const p = new PrismaClient();
(async () => {
  const count = await p.customer.count();
  const customers = await p.customer.findMany({ take: 5, select: { id: true, phone: true, name: true, totalOrders: true, totalSpent: true, restaurantId: true } });
  const restaurants = await p.restaurant.findMany({ select: { id: true, slug: true, name: true } });
  console.log('Customer count:', count);
  console.log('Customers:', JSON.stringify(customers, null, 2));
  console.log('Restaurants:', JSON.stringify(restaurants, null, 2));
  await p.$disconnect();
})();
