const { PrismaClient } = require('@prisma/client');
const prisma = new PrismaClient();

async function main() {
  const restaurant = await prisma.restaurant.findUnique({ where: { slug: 'qasr-alsham' } });
  if (!restaurant) {
    console.log('Restaurant qasr-alsham not found');
    return;
  }
  const existing = await prisma.user.findFirst({ where: { pin: '1111', restaurantId: restaurant.id } });
  if (existing) {
    console.log('Admin user already exists for qasr-alsham:', existing.id);
    return;
  }
  const user = await prisma.user.create({
    data: {
      restaurantId: restaurant.id,
      name: 'Admin',
      username: 'admin',
      pin: '1111',
      role: 'admin',
      isActive: true,
    },
  });
  console.log('Created admin user for qasr-alsham:', user.id);
}

main().catch(console.error).finally(() => prisma.$disconnect());
