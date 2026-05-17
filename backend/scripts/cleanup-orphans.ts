import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

async function cleanupOrphans() {
  console.log('Orphan cleanup...\n');

  const allCategoryIds = await prisma.category.findMany({ select: { id: true } });
  const validCategoryIds = allCategoryIds.map(c => c.id);

  const orphanProducts = await prisma.product.findMany({
    where: { categoryId: { notIn: validCategoryIds } },
    include: { sizes: true }
  });

  console.log(`Found ${orphanProducts.length} orphan products`);

  for (const product of orphanProducts) {
    console.log(`  Deleting: ${product.nameAr} (${product.id})`);

    if (product.sizes.length > 0) {
      await prisma.productSize.deleteMany({ where: { productId: product.id } });
    }

    await prisma.product.delete({ where: { id: product.id } });
    console.log(`  Deleted`);
  }

  const allProductIds = await prisma.product.findMany({ select: { id: true } });
  const validProductIds = allProductIds.map(p => p.id);

  const orphanSizes = await prisma.productSize.findMany({
    where: { productId: { notIn: validProductIds } }
  });

  if (orphanSizes.length > 0) {
    console.log(`\nFound ${orphanSizes.length} orphan sizes, deleting...`);
    await prisma.productSize.deleteMany({ where: { productId: { notIn: validProductIds } } });
  }

  console.log('\nCleanup complete!');
}

cleanupOrphans()
  .catch(console.error)
  .finally(() => prisma.$disconnect());
