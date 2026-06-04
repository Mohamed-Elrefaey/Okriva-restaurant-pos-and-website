import bcrypt from 'bcryptjs';
import { prisma } from '../index';

export async function initRestaurant() {
  const existing = await prisma.restaurant.findFirst();
  if (existing) {
    console.log(`🏪 Restaurant: ${existing.name} (${existing.id})`);
    return existing;
  }

  const restaurant = await prisma.restaurant.create({
    data: {
      name:     process.env.RESTAURANT_NAME ?? 'My Restaurant',
      nameAr:   process.env.RESTAURANT_NAME_AR ?? 'مطعمي',
      slug:     process.env.RESTAURANT_SLUG ?? 'my-restaurant',
      isActive: true,
    },
  });

  const branch = await prisma.branch.create({
    data: {
      restaurantId: restaurant.id,
      name:         'الفرع الرئيسي',
      isMain:       true,
      isActive:     true,
    },
  });

  const pinHash = await bcrypt.hash('1234', 10);
  await prisma.user.create({
    data: {
      restaurantId: restaurant.id,
      branchId:     branch.id,
      name:         'الأدمن',
      role:         'admin',
      pinHash,
      isActive:     true,
    },
  });

  console.log(`✅ Restaurant created: ${restaurant.name}`);
  console.log(`✅ Main branch: ${branch.name}`);
  console.log(`✅ Admin user created (PIN: 1234)`);

  return restaurant;
}
