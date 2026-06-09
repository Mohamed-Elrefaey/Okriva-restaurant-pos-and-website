import * as readline from 'readline';
import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcryptjs';

const prisma = new PrismaClient();
const rl = readline.createInterface({
  input: process.stdin,
  output: process.stdout,
});

function ask(query: string): Promise<string> {
  return new Promise((resolve) => rl.question(query, resolve));
}

async function main() {
  console.log('🌱 Interactive Database Seeding\n');

  const existingRestaurant = await prisma.restaurant.findFirst();
  if (existingRestaurant) {
    console.log('⚠️  Restaurant already exists. Seed skipped.\n');
    rl.close();
    return;
  }
  const existingUser = await prisma.user.findFirst();
  if (existingUser) {
    console.log('⚠️  Users already exist. Seed skipped.\n');
    rl.close();
    return;
  }

  const answer = await ask('Seed default data? (y/n): ');
  if (answer.toLowerCase() !== 'y') {
    console.log('✅ Skipping. Database remains empty.');
    rl.close();
    return;
  }

  const restName   = await ask('Restaurant name (EN) [My Restaurant]: ');
  const restNameAr = await ask('Restaurant name (AR) [مطعمي]: ');
  const adminName  = await ask('Admin name [Admin]: ');
  const adminPin   = await ask('Admin PIN (4-6 digits) [1234]: ');
  const addDemo    = await ask('Add demo categories & products? (y/n): ');

  const finalName   = restName   || 'My Restaurant';
  const finalNameAr = restNameAr || 'مطعمي';
  const finalAdmin  = adminName  || 'Admin';
  const finalPin    = adminPin   || '1234';

  const slug = finalName
    .toLowerCase()
    .replace(/[^a-z0-9\s-]/g, '')
    .replace(/\s+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 30) || 'my-restaurant';

  console.log('\n📦 Creating data...\n');

  const restaurant = await prisma.restaurant.create({
    data: { name: finalName, nameAr: finalNameAr, slug },
  });
  console.log(`   ✅ Restaurant: ${restaurant.nameAr}`);

  const branch = await prisma.branch.create({
    data: {
      name:   'Main Branch',
      nameAr: 'الفرع الرئيسي',
      restaurantId: restaurant.id,
      isActive: true,
      acceptingWebOrders: false,
    },
  });
  console.log('   ✅ Main branch');

  const hashedPin = await bcrypt.hash(finalPin, 10);
  const admin = await prisma.user.create({
    data: {
      name:     finalAdmin,
      pin:      hashedPin,
      role:     'ADMIN',
      isActive: true,
      branchId: branch.id,
    },
  });
  console.log(`   ✅ Admin: ${admin.name} (PIN: ${finalPin})`);

  if (addDemo.toLowerCase() === 'y') {
    const cats = [
      { name: 'Beverages', nameAr: 'مشروبات' },
      { name: 'Food',      nameAr: 'أكلات'    },
    ];
    for (const c of cats) {
      await prisma.category.create({
        data: { name: c.name, nameAr: c.nameAr, branchId: branch.id },
      });
    }
    console.log(`   ✅ ${cats.length} demo categories`);

    const prods = [
      { name: 'Coffee', nameAr: 'قهوة', price: 10 },
      { name: 'Tea',    nameAr: 'شاي',  price: 8  },
    ];
    for (const p of prods) {
      await prisma.product.create({
        data: {
          name: p.name, nameAr: p.nameAr, price: p.price,
          branchId: branch.id, isActive: true,
        },
      });
    }
    console.log(`   ✅ ${prods.length} demo products`);
  }

  console.log('\n✅ Seeding complete!');
  console.log(`📌 Login with PIN: ${finalPin}`);
}

main()
  .catch((e) => {
    console.error('❌', e);
    process.exit(1);
  })
  .finally(() => {
    rl.close();
    prisma.$disconnect();
  });
