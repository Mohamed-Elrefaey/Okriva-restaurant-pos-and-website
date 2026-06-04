import { PrismaClient } from '@prisma/client';
import dotenv from 'dotenv';

dotenv.config();

const prisma = new PrismaClient();

async function main() {
  const slug    = process.env.RESTAURANT_SLUG    ?? 'qasr-elsham';
  const name    = process.env.RESTAURANT_NAME    ?? 'qasr elsham';
  const nameAr  = process.env.RESTAURANT_NAME_AR ?? 'قصر الشام';

  // Idempotent: only insert if no restaurant exists yet.
  const existing = await prisma.restaurant.findFirst();
  if (existing) {
    console.log(`🏪 Restaurant already exists: ${existing.name} (${existing.id})`);
    return;
  }

  const restaurant = await prisma.restaurant.create({
    data: { slug, name, nameAr },
  });

  const branch = await prisma.branch.create({
    data: {
      name:               `${name} - main`,
      nameAr:             `${nameAr} - الرئيسي`,
      restaurantId:       restaurant.id,
      isActive:           true,
      acceptingWebOrders: false,
    },
  });

  console.log(`✅ Restaurant created: ${restaurant.name} (${restaurant.id})`);
  console.log(`✅ Main branch:        ${branch.name} (${branch.id})`);
  console.log(`✅ Admin PIN:          ${process.env.ADMIN_PIN ?? '1234'} (change ADMIN_PIN in .env)`);
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
