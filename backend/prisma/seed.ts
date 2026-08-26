import { PrismaClient } from '@prisma/client';
import bcrypt from 'bcryptjs';

const prisma = new PrismaClient();

const SEED_MODE               = process.env.SEED_MODE               ?? 'minimal';
/**
 * PIN for the admin created on a fresh install.
 *
 * Deliberately has no default. It used to fall back to '1234', which meant a
 * database that reached this code without the variable set got a full-rights
 * admin on a PIN anyone would guess — and nothing on screen said so. Same
 * stance as ADMIN_DEV_PASSWORD: unset means the account is not created.
 */
const SEED_ADMIN_PIN          = process.env.SEED_ADMIN_PIN          ?? process.env.ADMIN_PIN ?? '';
const SEED_ADMIN_NAME         = process.env.SEED_ADMIN_NAME         ?? process.env.ADMIN_NAME ?? 'Admin';
const SEED_RESTAURANT_NAME    = process.env.SEED_RESTAURANT_NAME    ?? process.env.RESTAURANT_NAME ?? 'My Restaurant';
const SEED_RESTAURANT_NAME_AR = process.env.SEED_RESTAURANT_NAME_AR ?? process.env.RESTAURANT_NAME_AR ?? 'مطعمي';
const SEED_RESTAURANT_SLUG    = process.env.RESTAURANT_SLUG         ?? '';
/// Escape hatch: re-seed a database that already has branches or users.
const SEED_FORCE              = process.env.SEED_FORCE === 'true';

function slugify(text: string): string {
  return text
    .toLowerCase()
    .replace(/[^a-z0-9\s-]/g, '')
    .replace(/\s+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 30) || 'my-restaurant';
}

/// Has anyone ever provisioned this database?
///
/// Branches and users are the two things the seed creates with fixed ids
/// (`branch-<slug>` / `admin-<slug>`) and an `upsert`, so deleting either one
/// from the admin panel used to be undone by the next `prestart` — the row was
/// simply recreated. Checking for *any* branch or user tells us the operator
/// has taken over, and the seed must keep its hands off.
///
/// Both counts at zero means a genuinely fresh install (or a database wiped
/// clean), where seeding is what keeps the admin panel from answering
/// "No active branch" to every write.
async function isProvisioned(): Promise<boolean> {
  const [branches, users] = await Promise.all([
    prisma.branch.count(),
    prisma.user.count(),
  ]);
  return branches > 0 || users > 0;
}

async function main() {
  console.log('🌱 Seeding database...');
  console.log(`   Mode: ${SEED_MODE}`);

  if (!SEED_FORCE && (await isProvisioned())) {
    console.log('⏭️  Database already provisioned — skipping seed.');
    console.log('   Branches and users you deleted stay deleted.');
    console.log('   Set SEED_FORCE=true to seed anyway.');
    return;
  }

  const existingRestaurant = await prisma.restaurant.findFirst();
  if (!existingRestaurant) {
    console.log('📦 Creating default restaurant...');
    const restSlug = SEED_RESTAURANT_SLUG || slugify(SEED_RESTAURANT_NAME);
    await prisma.restaurant.upsert({
      where: { slug: restSlug },
      update: {},
      create: {
        name:   SEED_RESTAURANT_NAME,
        nameAr: SEED_RESTAURANT_NAME_AR,
        slug:   restSlug,
      },
    });
    console.log(`   ✅ Restaurant created: ${SEED_RESTAURANT_NAME_AR} (${restSlug})`);
  } else {
    console.log(`   ℹ️  Restaurant exists: ${existingRestaurant.nameAr}`);
  }

  if (SEED_MODE === 'empty') {
    console.log('✅ Base restaurant seeded — no additional data.');
    console.log('📌 Use SEED_MODE=minimal or SEED_MODE=demo to add more default data.');
    return;
  }

  if (SEED_MODE === 'minimal') {
    await seedMinimal();
  } else if (SEED_MODE === 'demo') {
    await seedDemo();
  } else {
    console.log(`⚠️  Unknown SEED_MODE "${SEED_MODE}". Use: empty, minimal, demo`);
  }
}

async function seedMinimal() {
  // NOTE: main() always upserts the restaurant first, so we can't bail just
  // because a restaurant exists. Every step below is an idempotent upsert, so
  // this safely *ensures* an active branch + admin exist on every deploy —
  // which the admin panel needs (writes 400 with "No active branch" otherwise).
  console.log('📦 Ensuring minimal default data (branch + admin)...');

  // Attach to the restaurant main() already created (avoid creating a duplicate
  // when RESTAURANT_NAME/SLUG env differs from the existing record's slug).
  const restaurant =
    (await prisma.restaurant.findFirst()) ??
    (await prisma.restaurant.upsert({
      where: { slug: slugify(SEED_RESTAURANT_NAME) },
      update: {},
      create: {
        name:   SEED_RESTAURANT_NAME,
        nameAr: SEED_RESTAURANT_NAME_AR,
        slug:   slugify(SEED_RESTAURANT_NAME),
      },
    }));
  console.log(`   ✅ Restaurant: ${restaurant.nameAr} (${restaurant.slug})`);

  const branch = await prisma.branch.upsert({
    where: { id: `branch-${restaurant.slug}` },
    update: {},
    create: {
      id:               `branch-${restaurant.slug}`,
      name:             `Main Branch`,
      nameAr:           `الفرع الرئيسي`,
      restaurantId:     restaurant.id,
      isActive:         true,
      acceptingWebOrders: false,
    },
  });
  console.log(`   ✅ Branch: ${branch.nameAr}`);

  if (!SEED_ADMIN_PIN) {
    console.warn('');
    console.warn('⚠️  No admin created: SEED_ADMIN_PIN is not set.');
    console.warn('   Set SEED_ADMIN_PIN (or ADMIN_PIN) to a strong value and');
    console.warn('   restart. Refusing to invent a weak default PIN.');
    console.warn('');
    console.log('Minimal seeding complete (branch only).');
    return;
  }

  const hashedPin = await bcrypt.hash(SEED_ADMIN_PIN, 12);
  const admin = await prisma.user.upsert({
    where: { id: `admin-${restaurant.slug}` },
    update: {},
    create: {
      id:       `admin-${restaurant.slug}`,
      name:     SEED_ADMIN_NAME,
      pin:      hashedPin,
      role:     'ADMIN',
      isActive: true,
      branchId: branch.id,
    },
  });
  // The PIN itself is not logged: deploy logs are retained and widely readable.
  console.log(`   ✅ Admin: ${admin.name} (PIN taken from SEED_ADMIN_PIN)`);

  console.log('\n✅ Minimal seeding complete.');
}

async function seedDemo() {
  await seedMinimal();

  const restaurant = await prisma.restaurant.findFirst({ where: { slug: slugify(SEED_RESTAURANT_NAME) } });
  if (!restaurant) return;

  const branch = await prisma.branch.findFirst({ where: { restaurantId: restaurant.id } });
  if (!branch) return;

  const categories = [
    { name: 'Beverages',  nameAr: 'مشروبات' },
    { name: 'Food',       nameAr: 'أكلات'   },
    { name: 'Desserts',   nameAr: 'حلويات'  },
  ];
  for (const cat of categories) {
    await prisma.category.upsert({
      where: { id: `cat-${cat.name.toLowerCase()}` },
      update: {},
      create: {
        id:       `cat-${cat.name.toLowerCase()}`,
        name:     cat.name,
        nameAr:   cat.nameAr,
        branchId: branch.id,
      },
    });
  }
  console.log(`   ✅ ${categories.length} demo categories`);

  const products = [
    { name: 'Coffee', nameAr: 'قهوة',  price: 10, category: 'cat-beverages' },
    { name: 'Tea',    nameAr: 'شاي',   price: 8,  category: 'cat-beverages' },
    { name: 'Burger', nameAr: 'برجر',  price: 45, category: 'cat-food'      },
  ];
  for (const prod of products) {
    await prisma.product.upsert({
      where: { id: `prod-${prod.name.toLowerCase()}` },
      update: {},
      create: {
        id:         `prod-${prod.name.toLowerCase()}`,
        name:       prod.name,
        nameAr:     prod.nameAr,
        price:      prod.price,
        categoryId: prod.category,
        branchId:   branch.id,
        isActive:   true,
      },
    });
  }
  console.log(`   ✅ ${products.length} demo products`);

  console.log('\n✅ Demo seeding complete.');
}

main()
  .catch((e) => {
    console.error('❌', e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
