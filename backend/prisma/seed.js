"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const client_1 = require("@prisma/client");
const bcryptjs_1 = __importDefault(require("bcryptjs"));
const prisma = new client_1.PrismaClient();
const SEED_MODE = process.env.SEED_MODE ?? 'empty';
const SEED_ADMIN_PIN = process.env.SEED_ADMIN_PIN ?? '1234';
const SEED_ADMIN_NAME = process.env.SEED_ADMIN_NAME ?? 'Admin';
const SEED_RESTAURANT_NAME = process.env.SEED_RESTAURANT_NAME ?? 'My Restaurant';
const SEED_RESTAURANT_NAME_AR = process.env.SEED_RESTAURANT_NAME_AR ?? 'مطعمي';
function slugify(text) {
    return text
        .toLowerCase()
        .replace(/[^a-z0-9\s-]/g, '')
        .replace(/\s+/g, '-')
        .replace(/-+/g, '-')
        .replace(/^-|-$/g, '')
        .slice(0, 30) || 'my-restaurant';
}
async function main() {
    console.log('🌱 Seeding database...');
    console.log(`   Mode: ${SEED_MODE}`);
    if (SEED_MODE === 'empty') {
        console.log('✅ No default data — system starts empty.');
        console.log('📌 Use SEED_MODE=minimal or SEED_MODE=demo to add default data.');
        return;
    }
    if (SEED_MODE === 'minimal') {
        await seedMinimal();
    }
    else if (SEED_MODE === 'demo') {
        await seedDemo();
    }
    else {
        console.log(`⚠️  Unknown SEED_MODE "${SEED_MODE}". Use: empty, minimal, demo`);
    }
}
main()
    .catch((e) => {
    console.error('❌', e);
    process.exit(1);
})
    .finally(() => prisma.$disconnect());
async function seedMinimal() {
    const existingRestaurant = await prisma.restaurant.findFirst();
    if (existingRestaurant) {
        console.log('   ℹ️  Restaurant already exists — skipping.');
        return;
    }
    const existingUser = await prisma.user.findFirst();
    if (existingUser) {
        console.log('   ℹ️  Users already exist — skipping.');
        return;
    }
    console.log('📦 Creating minimal default data...');
    const restaurant = await prisma.restaurant.upsert({
        where: { slug: slugify(SEED_RESTAURANT_NAME) },
        update: {},
        create: {
            name: SEED_RESTAURANT_NAME,
            nameAr: SEED_RESTAURANT_NAME_AR,
            slug: slugify(SEED_RESTAURANT_NAME),
        },
    });
    console.log(`   ✅ Restaurant: ${restaurant.nameAr} (${restaurant.slug})`);
    const branch = await prisma.branch.upsert({
        where: { id: `branch-${restaurant.slug}` },
        update: {},
        create: {
            id: `branch-${restaurant.slug}`,
            name: `Main Branch`,
            nameAr: `الفرع الرئيسي`,
            restaurantId: restaurant.id,
            isActive: true,
            acceptingWebOrders: false,
        },
    });
    console.log(`   ✅ Branch: ${branch.nameAr}`);
    const hashedPin = await bcryptjs_1.default.hash(SEED_ADMIN_PIN, 10);
    const admin = await prisma.user.upsert({
        where: { id: `admin-${restaurant.slug}` },
        update: {},
        create: {
            id: `admin-${restaurant.slug}`,
            name: SEED_ADMIN_NAME,
            pin: hashedPin,
            role: 'ADMIN',
            isActive: true,
            branchId: branch.id,
        },
    });
    console.log(`   ✅ Admin: ${admin.name} (PIN: ${SEED_ADMIN_PIN})`);
    console.log('\n✅ Minimal seeding complete.');
}
async function seedDemo() {
    await seedMinimal();
    const restaurant = await prisma.restaurant.findFirst({ where: { slug: slugify(SEED_RESTAURANT_NAME) } });
    if (!restaurant)
        return;
    const branch = await prisma.branch.findFirst({ where: { restaurantId: restaurant.id } });
    if (!branch)
        return;
    const categories = [
        { name: 'Beverages', nameAr: 'مشروبات' },
        { name: 'Food', nameAr: 'أكلات' },
        { name: 'Desserts', nameAr: 'حلويات' },
    ];
    for (const cat of categories) {
        await prisma.category.upsert({
            where: { id: `cat-${cat.name.toLowerCase()}` },
            update: {},
            create: {
                id: `cat-${cat.name.toLowerCase()}`,
                name: cat.name,
                nameAr: cat.nameAr,
                branchId: branch.id,
            },
        });
    }
    console.log(`   ✅ ${categories.length} demo categories`);
    const products = [
        { name: 'Coffee', nameAr: 'قهوة', price: 10, category: 'cat-beverages' },
        { name: 'Tea', nameAr: 'شاي', price: 8, category: 'cat-beverages' },
        { name: 'Burger', nameAr: 'برجر', price: 45, category: 'cat-food' },
    ];
    for (const prod of products) {
        await prisma.product.upsert({
            where: { id: `prod-${prod.name.toLowerCase()}` },
            update: {},
            create: {
                id: `prod-${prod.name.toLowerCase()}`,
                name: prod.name,
                nameAr: prod.nameAr,
                price: prod.price,
                categoryId: prod.category,
                branchId: branch.id,
                isActive: true,
            },
        });
    }
    console.log(`   ✅ ${products.length} demo products`);
    console.log('\n✅ Demo seeding complete.');
}
//# sourceMappingURL=seed.js.map
