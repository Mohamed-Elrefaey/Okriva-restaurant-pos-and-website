"use strict";
/**
 * Seed: قصر الشام — 3 fully isolated branches
 *
 * Branches:
 *   qasr-main    (الفرع الرئيسي) — admin 1111, cashier 2222
 *   qasr-maadi   (فرع المعادي)   — cashier 3333
 *   qasr-nascity (فرع مدينة نصر) — cashier 4444
 *
 * Every entity (categories, products, areas, drivers, customers,
 * global extras) is created with explicit branchId so each branch
 * is completely isolated.
 */
Object.defineProperty(exports, "__esModule", { value: true });
const client_1 = require("@prisma/client");
const prisma = new client_1.PrismaClient();
// ─── helpers ────────────────────────────────────────────────────────────────
const pad = (n) => String(n).padStart(6, '0');
async function makeOrder(branchId, customerId, serial, areaId, items) {
    const num = `#${pad(serial)}`;
    const subtotal = items.reduce((s, i) => s + i.price * (i.qty ?? 1), 0);
    const deliveryFee = areaId ? 20 : 0;
    return prisma.order.create({
        data: {
            branchId,
            orderNumber: `${branchId.slice(-4)}-${pad(serial)}`,
            serialNumber: serial,
            simpleOrderNumber: num,
            type: areaId ? 'DELIVERY' : 'PICKUP',
            status: 'COMPLETED',
            customerId,
            customerPhone: '0100000000' + serial,
            customerName: `عميل ${serial}`,
            areaId,
            deliveryFee,
            subtotal,
            total: subtotal + deliveryFee,
            paymentMethod: 'cash',
            isPaid: true,
            source: 'POS',
            items: {
                create: items.map((i) => ({
                    productId: i.productId,
                    productName: i.name,
                    sizePrice: i.price,
                    quantity: i.qty ?? 1,
                    unitPrice: i.price,
                    totalPrice: i.price * (i.qty ?? 1),
                })),
            },
        },
    });
}
// ─── main ────────────────────────────────────────────────────────────────────
async function main() {
    console.log('🌱  Seeding قصر الشام — 3-branch isolation test\n');
    // ── 1. WIPE everything in dependency order ───────────────────────────────
    await prisma.driverDelivery.deleteMany();
    await prisma.driver.deleteMany();
    await prisma.orderItemExtra.deleteMany();
    await prisma.orderItem.deleteMany();
    await prisma.orderPrint.deleteMany();
    await prisma.order.deleteMany();
    await prisma.webOrder.deleteMany();
    await prisma.customerAddress.deleteMany();
    await prisma.customer.deleteMany();
    await prisma.productSize.deleteMany();
    await prisma.product.deleteMany();
    await prisma.category.deleteMany();
    await prisma.area.deleteMany();
    await prisma.globalExtra.deleteMany();
    await prisma.cashierSession.deleteMany();
    try {
        await prisma.syncLog.deleteMany();
    }
    catch (_) { }
    await prisma.printer.deleteMany();
    await prisma.offlineUserCache.deleteMany();
    await prisma.syncMetadata.deleteMany();
    await prisma.user.deleteMany();
    await prisma.branchStatus.deleteMany();
    await prisma.branch.deleteMany();
    await prisma.restaurant.deleteMany();
    console.log('🗑️   All existing data wiped\n');
    // ── 2. RESTAURANT ────────────────────────────────────────────────────────
    const restaurant = await prisma.restaurant.create({
        data: {
            name: 'Qasr AlSham',
            nameAr: 'قصر الشام',
            slug: 'qasr-alsham',
            isActive: true,
        },
    });
    console.log(`✅  Restaurant: ${restaurant.nameAr} (${restaurant.slug})`);
    // ── 3. BRANCH 1 — الفرع الرئيسي ─────────────────────────────────────────
    const b1 = await prisma.branch.create({
        data: {
            restaurantId: restaurant.id,
            name: 'Main Branch',
            nameAr: 'الفرع الرئيسي',
            slug: 'qasr-main',
            isMain: true,
            isActive: true,
            acceptingWebOrders: true,
        },
    });
    // Users
    await prisma.user.createMany({
        data: [
            { branchId: b1.id, name: 'مدير قصر الشام', username: 'admin', pin: '1111', role: 'admin', isActive: true },
            { branchId: b1.id, name: 'كاشير الفرع الرئيسي', username: 'cashier1', pin: '2222', role: 'cashier', isActive: true },
        ],
    });
    // Categories
    const [b1Cat1, b1Cat2, b1Cat3] = await Promise.all([
        prisma.category.create({ data: { branchId: b1.id, name: 'Pizza', nameAr: 'بيتزا', sortOrder: 1 } }),
        prisma.category.create({ data: { branchId: b1.id, name: 'Drinks', nameAr: 'مشروبات', sortOrder: 2 } }),
        prisma.category.create({ data: { branchId: b1.id, name: 'Starters', nameAr: 'مقبلات', sortOrder: 3 } }),
    ]);
    // Products
    const [b1P1, b1P2, b1P3] = await Promise.all([
        prisma.product.create({ data: { branchId: b1.id, categoryId: b1Cat1.id, name: 'Margherita Pizza', nameAr: 'بيتزا مارجريتا', basePrice: 80, cost: 30, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b1.id, categoryId: b1Cat1.id, name: 'Chicken Shawarma', nameAr: 'شاورما فراخ', basePrice: 110, cost: 45, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b1.id, categoryId: b1Cat2.id, name: 'Cola', nameAr: 'كولا', basePrice: 15, cost: 5, isActive: true, isAvailable: true } }),
    ]);
    // Areas
    const [b1Area1, b1Area2] = await Promise.all([
        prisma.area.create({ data: { branchId: b1.id, name: 'Downtown', nameAr: 'وسط البلد', deliveryFee: 15, minOrder: 50, estimatedTime: 25, isActive: true } }),
        prisma.area.create({ data: { branchId: b1.id, name: 'Zamalek', nameAr: 'الزمالك', deliveryFee: 20, minOrder: 60, estimatedTime: 35, isActive: true } }),
    ]);
    // Global Extras
    await prisma.globalExtra.create({
        data: { branchId: b1.id, name: 'Extra Cheese', nameAr: 'جبنة إضافية', price: 10, isActive: true },
    });
    // Drivers
    await prisma.driver.createMany({
        data: [
            { branchId: b1.id, name: 'محمد - فرع رئيسي', phone: '01000000001', isActive: true },
            { branchId: b1.id, name: 'أحمد - فرع رئيسي', phone: '01000000002', isActive: true },
        ],
    });
    // Customers
    const b1Cust1 = await prisma.customer.create({
        data: { branchId: b1.id, phone: '01111111111', name: 'خالد الفرع الرئيسي', totalOrders: 2, totalSpent: 190, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    const b1Cust2 = await prisma.customer.create({
        data: { branchId: b1.id, phone: '01111111112', name: 'سارة الفرع الرئيسي', totalOrders: 1, totalSpent: 80, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    // Sample orders
    await makeOrder(b1.id, b1Cust1.id, 1, b1Area1.id, [{ productId: b1P1.id, name: 'بيتزا مارجريتا', price: 80 }]);
    await makeOrder(b1.id, b1Cust1.id, 2, null, [{ productId: b1P2.id, name: 'شاورما فراخ', price: 110 }, { productId: b1P3.id, name: 'كولا', price: 15 }]);
    await makeOrder(b1.id, b1Cust2.id, 3, b1Area2.id, [{ productId: b1P1.id, name: 'بيتزا مارجريتا', price: 80 }]);
    // BranchStatus
    await prisma.branchStatus.create({ data: { branchId: b1.id, isPosConnected: false } });
    console.log(`✅  Branch 1: ${b1.nameAr} (${b1.slug}) — 3 cats, 3 prods, 2 areas, 2 drivers, 2 customers, 3 orders`);
    // ── 4. BRANCH 2 — فرع المعادي ────────────────────────────────────────────
    const b2 = await prisma.branch.create({
        data: {
            restaurantId: restaurant.id,
            name: 'Maadi Branch',
            nameAr: 'فرع المعادي',
            slug: 'qasr-maadi',
            isMain: false,
            isActive: true,
            acceptingWebOrders: true,
        },
    });
    await prisma.user.create({
        data: { branchId: b2.id, name: 'كاشير فرع المعادي', username: 'cashier2', pin: '3333', role: 'cashier', isActive: true },
    });
    const [b2Cat1, b2Cat2, b2Cat3, b2Cat4] = await Promise.all([
        prisma.category.create({ data: { branchId: b2.id, name: 'Maadi Pizza', nameAr: 'بيتزا معادي', sortOrder: 1 } }),
        prisma.category.create({ data: { branchId: b2.id, name: 'Maadi Drinks', nameAr: 'مشروبات معادي', sortOrder: 2 } }),
        prisma.category.create({ data: { branchId: b2.id, name: 'Maadi Starters', nameAr: 'مقبلات معادي', sortOrder: 3 } }),
        prisma.category.create({ data: { branchId: b2.id, name: 'Maadi Sandwiches', nameAr: 'ساندوتشات معادي', sortOrder: 4 } }),
    ]);
    const [b2P1, b2P2, b2P3] = await Promise.all([
        prisma.product.create({ data: { branchId: b2.id, categoryId: b2Cat1.id, name: 'Maadi Special Pizza', nameAr: 'بيتزا معادي سبشيال', basePrice: 90, cost: 35, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b2.id, categoryId: b2Cat4.id, name: 'Maadi Shawarma', nameAr: 'شاورما معادي', basePrice: 65, cost: 25, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b2.id, categoryId: b2Cat2.id, name: 'Maadi Orange Juice', nameAr: 'عصير برتقال معادي', basePrice: 20, cost: 8, isActive: true, isAvailable: true } }),
    ]);
    const [b2Area1, b2Area2] = await Promise.all([
        prisma.area.create({ data: { branchId: b2.id, name: 'Maadi Corniche', nameAr: 'كورنيش المعادي', deliveryFee: 10, minOrder: 40, estimatedTime: 20, isActive: true } }),
        prisma.area.create({ data: { branchId: b2.id, name: 'Maadi Degla', nameAr: 'المعادي دجلة', deliveryFee: 15, minOrder: 50, estimatedTime: 30, isActive: true } }),
    ]);
    await prisma.globalExtra.create({
        data: { branchId: b2.id, name: 'Maadi Hot Sauce', nameAr: 'صوص حار معادي', price: 5, isActive: true },
    });
    await prisma.driver.createMany({
        data: [
            { branchId: b2.id, name: 'علي - فرع المعادي', phone: '01200000001', isActive: true },
            { branchId: b2.id, name: 'كريم - فرع المعادي', phone: '01200000002', isActive: true },
        ],
    });
    const b2Cust1 = await prisma.customer.create({
        data: { branchId: b2.id, phone: '01222222221', name: 'منى فرع المعادي', totalOrders: 2, totalSpent: 155, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    const b2Cust2 = await prisma.customer.create({
        data: { branchId: b2.id, phone: '01222222222', name: 'وليد فرع المعادي', totalOrders: 1, totalSpent: 90, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    await makeOrder(b2.id, b2Cust1.id, 1, b2Area1.id, [{ productId: b2P1.id, name: 'بيتزا معادي سبشيال', price: 90 }]);
    await makeOrder(b2.id, b2Cust1.id, 2, null, [{ productId: b2P2.id, name: 'شاورما معادي', price: 65 }, { productId: b2P3.id, name: 'عصير برتقال معادي', price: 20 }]);
    await makeOrder(b2.id, b2Cust2.id, 3, b2Area2.id, [{ productId: b2P1.id, name: 'بيتزا معادي سبشيال', price: 90 }]);
    await prisma.branchStatus.create({ data: { branchId: b2.id, isPosConnected: false } });
    console.log(`✅  Branch 2: ${b2.nameAr} (${b2.slug}) — 4 cats, 3 prods, 2 areas, 2 drivers, 2 customers, 3 orders`);
    // ── 5. BRANCH 3 — فرع مدينة نصر ─────────────────────────────────────────
    const b3 = await prisma.branch.create({
        data: {
            restaurantId: restaurant.id,
            name: 'Nasr City Branch',
            nameAr: 'فرع مدينة نصر',
            slug: 'qasr-nascity',
            isMain: false,
            isActive: true,
            acceptingWebOrders: true,
        },
    });
    await prisma.user.create({
        data: { branchId: b3.id, name: 'كاشير فرع مدينة نصر', username: 'cashier3', pin: '4444', role: 'cashier', isActive: true },
    });
    const [b3Cat1, b3Cat2, b3Cat3] = await Promise.all([
        prisma.category.create({ data: { branchId: b3.id, name: 'Nasr City Pizza', nameAr: 'بيتزا مدينة نصر', sortOrder: 1 } }),
        prisma.category.create({ data: { branchId: b3.id, name: 'Nasr City Meals', nameAr: 'وجبات مدينة نصر', sortOrder: 2 } }),
        prisma.category.create({ data: { branchId: b3.id, name: 'Nasr City Drinks', nameAr: 'مشروبات مدينة نصر', sortOrder: 3 } }),
    ]);
    const [b3P1, b3P2, b3P3] = await Promise.all([
        prisma.product.create({ data: { branchId: b3.id, categoryId: b3Cat1.id, name: 'Nasr City Special Pizza', nameAr: 'بيتزا نصر سبيشال', basePrice: 95, cost: 38, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b3.id, categoryId: b3Cat2.id, name: 'Nasr City Full Meal', nameAr: 'وجبة نصر كاملة', basePrice: 120, cost: 50, isActive: true, isAvailable: true } }),
        prisma.product.create({ data: { branchId: b3.id, categoryId: b3Cat3.id, name: 'Nasr City Water', nameAr: 'مياه نصر', basePrice: 10, cost: 2, isActive: true, isAvailable: true } }),
    ]);
    const [b3Area1, b3Area2] = await Promise.all([
        prisma.area.create({ data: { branchId: b3.id, name: 'Nasr City Center', nameAr: 'وسط مدينة نصر', deliveryFee: 12, minOrder: 45, estimatedTime: 22, isActive: true } }),
        prisma.area.create({ data: { branchId: b3.id, name: 'Nasr City Gesr', nameAr: 'جسر السويس', deliveryFee: 18, minOrder: 55, estimatedTime: 32, isActive: true } }),
    ]);
    await prisma.globalExtra.create({
        data: { branchId: b3.id, name: 'Nasr City Ketchup', nameAr: 'كاتشب نصر', price: 3, isActive: true },
    });
    await prisma.driver.createMany({
        data: [
            { branchId: b3.id, name: 'حسن - مدينة نصر', phone: '01300000001', isActive: true },
            { branchId: b3.id, name: 'مصطفى - مدينة نصر', phone: '01300000002', isActive: true },
        ],
    });
    const b3Cust1 = await prisma.customer.create({
        data: { branchId: b3.id, phone: '01333333331', name: 'ريم فرع مدينة نصر', totalOrders: 2, totalSpent: 215, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    const b3Cust2 = await prisma.customer.create({
        data: { branchId: b3.id, phone: '01333333332', name: 'تامر فرع مدينة نصر', totalOrders: 1, totalSpent: 95, firstOrderAt: new Date(), lastOrderAt: new Date() },
    });
    await makeOrder(b3.id, b3Cust1.id, 1, b3Area1.id, [{ productId: b3P1.id, name: 'بيتزا نصر سبيشال', price: 95 }]);
    await makeOrder(b3.id, b3Cust1.id, 2, null, [{ productId: b3P2.id, name: 'وجبة نصر كاملة', price: 120 }, { productId: b3P3.id, name: 'مياه نصر', price: 10 }]);
    await makeOrder(b3.id, b3Cust2.id, 3, b3Area2.id, [{ productId: b3P1.id, name: 'بيتزا نصر سبيشال', price: 95 }]);
    await prisma.branchStatus.create({ data: { branchId: b3.id, isPosConnected: false } });
    console.log(`✅  Branch 3: ${b3.nameAr} (${b3.slug}) — 3 cats, 3 prods, 2 areas, 2 drivers, 2 customers, 3 orders`);
    // ── 6. SHARED PRINTERS (not branch-scoped) ───────────────────────────────
    await prisma.printer.createMany({
        data: [
            { name: 'Kitchen Printer', type: 'KITCHEN', connection: 'SIMULATION', isDefault: true },
            { name: 'Delivery Printer', type: 'DELIVERY', connection: 'SIMULATION', isDefault: true },
            { name: 'Invoice Printer', type: 'INVOICE', connection: 'SIMULATION', isDefault: true },
        ],
    });
    // ── 7. SUMMARY ────────────────────────────────────────────────────────────
    console.log('\n══════════════════════════════════════════════════════════');
    console.log('🎉  Database seeded successfully!\n');
    console.log('📋  Restaurant:  قصر الشام  (slug: qasr-alsham)');
    console.log('\n🏬  Branch 1 — الفرع الرئيسي');
    console.log(`    Slug: ${b1.slug}     Login with appType=admin`);
    console.log('    Admin PIN:   1111   (use slug qasr-main)');
    console.log('    Cashier PIN: 2222   (use slug qasr-main)');
    console.log('    Categories: بيتزا | مشروبات | مقبلات');
    console.log('    Products:   بيتزا مارجريتا | شاورما فراخ | كولا');
    console.log('    Areas:      وسط البلد | الزمالك');
    console.log('\n🏬  Branch 2 — فرع المعادي');
    console.log(`    Slug: ${b2.slug}    Login with appType=pos`);
    console.log('    Cashier PIN: 3333   (use slug qasr-maadi)');
    console.log('    Categories: بيتزا معادي | مشروبات معادي | مقبلات معادي | ساندوتشات معادي');
    console.log('    Products:   بيتزا معادي سبشيال | شاورما معادي | عصير برتقال معادي');
    console.log('    Areas:      كورنيش المعادي | المعادي دجلة');
    console.log('\n🏬  Branch 3 — فرع مدينة نصر');
    console.log(`    Slug: ${b3.slug}  Login with appType=pos`);
    console.log('    Cashier PIN: 4444   (use slug qasr-nascity)');
    console.log('    Categories: بيتزا مدينة نصر | وجبات مدينة نصر | مشروبات مدينة نصر');
    console.log('    Products:   بيتزا نصر سبيشال | وجبة نصر كاملة | مياه نصر');
    console.log('    Areas:      وسط مدينة نصر | جسر السويس');
    console.log('\n⚠️   ISOLATION GUARANTEE:');
    console.log('    Every product, category, area, driver, customer and extra');
    console.log('    carries an explicit branchId — NO cross-branch data exists.');
    console.log('══════════════════════════════════════════════════════════\n');
}
main()
    .catch((e) => {
    console.error('❌ Seed error:', e);
    process.exit(1);
})
    .finally(() => prisma.$disconnect());
//# sourceMappingURL=seed.js.map