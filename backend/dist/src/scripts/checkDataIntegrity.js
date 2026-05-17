"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const client_1 = require("@prisma/client");
const prisma = new client_1.PrismaClient();
async function checkIntegrity() {
    console.log('🔍 Checking data integrity across all branches...\n');
    const branches = await prisma.branch.findMany({
        include: { restaurant: { select: { name: true, slug: true } } },
    });
    for (const branch of branches) {
        console.log(`📊 Branch: ${branch.name} (${branch.slug}) — Restaurant: ${branch.restaurant.name}`);
        const stats = await prisma.$transaction([
            prisma.product.count({ where: { branchId: branch.id } }),
            prisma.category.count({ where: { branchId: branch.id } }),
            prisma.order.count({ where: { branchId: branch.id } }),
            prisma.customer.count({ where: { branchId: branch.id } }),
            prisma.user.count({ where: { branchId: branch.id } }),
            prisma.area.count({ where: { branchId: branch.id } }),
            prisma.globalExtra.count({ where: { branchId: branch.id } }),
            prisma.driver.count({ where: { branchId: branch.id } }),
            prisma.cashierSession.count({ where: { branchId: branch.id } }),
            prisma.webOrder.count({ where: { branchId: branch.id } }),
        ]);
        console.log(`   Products: ${stats[0]}`);
        console.log(`   Categories: ${stats[1]}`);
        console.log(`   Orders: ${stats[2]}`);
        console.log(`   Customers: ${stats[3]}`);
        console.log(`   Users: ${stats[4]}`);
        console.log(`   Areas: ${stats[5]}`);
        console.log(`   GlobalExtras: ${stats[6]}`);
        console.log(`   Drivers: ${stats[7]}`);
        console.log(`   CashierSessions: ${stats[8]}`);
        console.log(`   WebOrders: ${stats[9]}`);
        console.log('');
    }
    // Check for orphaned records
    const branchIds = branches.map(b => b.id);
    console.log('🔍 Checking for orphaned records...\n');
    const orphanChecks = [
        { model: 'Product', count: await prisma.product.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'Category', count: await prisma.category.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'Order', count: await prisma.order.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'Customer', count: await prisma.customer.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'User', count: await prisma.user.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'Area', count: await prisma.area.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'GlobalExtra', count: await prisma.globalExtra.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'Driver', count: await prisma.driver.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'CashierSession', count: await prisma.cashierSession.count({ where: { branchId: { notIn: branchIds } } }) },
        { model: 'WebOrder', count: await prisma.webOrder.count({ where: { branchId: { notIn: branchIds } } }) },
    ];
    let totalOrphans = 0;
    for (const check of orphanChecks) {
        if (check.count > 0) {
            console.log(`⚠️  ${check.count} orphaned ${check.model}(s) with invalid branchId!`);
            totalOrphans += check.count;
        }
    }
    if (totalOrphans === 0) {
        console.log('✅ No orphaned records found — all data is properly branch-scoped.');
    }
    else {
        console.log(`\n❌ Found ${totalOrphans} total orphaned records that need cleanup.`);
    }
    if (totalOrphans === 0) {
        console.log('\n✅✅✅ INTEGRITY CHECK PASSED - All data is branch-scoped.');
    }
    else {
        console.log('\n❌❌❌ INTEGRITY CHECK FAILED - Data leaks detected!');
    }
    await prisma.$disconnect();
}
checkIntegrity()
    .catch((e) => {
    console.error('Integrity check error:', e);
    process.exit(1);
});
//# sourceMappingURL=checkDataIntegrity.js.map