import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

async function fixOrphanProducts() {
  console.log('🔍 Finding orphan products...');

  const orphanProducts = await prisma.product.findMany({
    where: {
      category: null
    },
    include: { restaurant: true }
  });

  console.log(`Found ${orphanProducts.length} orphan products`);

  if (orphanProducts.length === 0) {
    console.log('✅ No orphan products found');
    return;
  }

  const byRestaurant: Record<string, typeof orphanProducts> = {};
  for (const product of orphanProducts) {
    if (!byRestaurant[product.restaurantId]) {
      byRestaurant[product.restaurantId] = [];
    }
    byRestaurant[product.restaurantId].push(product);
  }

  for (const [restaurantId, products] of Object.entries(byRestaurant)) {
    console.log(`\n📋 Restaurant ${restaurantId}: ${products.length} orphan products`);

    let generalCategory = await prisma.category.findFirst({
      where: {
        restaurantId: restaurantId,
        nameAr: 'عام'
      }
    });

    if (!generalCategory) {
      generalCategory = await prisma.category.create({
        data: {
          name: 'General',
          nameAr: 'عام',
          restaurantId: restaurantId,
          sortOrder: 999,
          isActive: true
        }
      });
      console.log(`   Created "General" category for restaurant`);
    }

    const updated = await prisma.product.updateMany({
      where: {
        id: { in: products.map(p => p.id) },
        restaurantId: restaurantId
      },
      data: { categoryId: generalCategory.id }
    });

    console.log(`   ✅ Updated ${updated.count} products`);
  }

  console.log('\n🎉 Cleanup complete!');
}

fixOrphanProducts()
  .catch(console.error)
  .finally(() => prisma.$disconnect());
