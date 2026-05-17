"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.findOrCreateCustomer = findOrCreateCustomer;
const client_1 = require("@prisma/client");
const prisma = new client_1.PrismaClient();
async function findOrCreateCustomer(data) {
    const { phone, name, restaurantId: branchId, orderTotal, address } = data;
    let customer = await prisma.customer.findFirst({
        where: { phone, branchId },
        include: { addresses: true },
    });
    const now = new Date();
    let isNew = false;
    let addressSynced = false;
    if (!customer) {
        customer = await prisma.customer.create({
            data: {
                phone,
                name: name || null,
                branchId,
                totalOrders: 1,
                totalSpent: orderTotal,
                firstOrderAt: now,
                lastOrderAt: now,
            },
            include: { addresses: true },
        });
        isNew = true;
    }
    else {
        customer = await prisma.customer.update({
            where: { id: customer.id },
            data: {
                name: name || customer.name,
                totalOrders: { increment: 1 },
                totalSpent: { increment: orderTotal },
                lastOrderAt: now,
            },
            include: { addresses: true },
        });
    }
    if (address?.areaId && address?.street) {
        const exists = customer.addresses.some((a) => a.areaId === address.areaId && a.address && a.address.includes(address.street.slice(0, 20)));
        if (!exists) {
            await prisma.customerAddress.create({
                data: {
                    customerId: customer.id,
                    areaId: address.areaId,
                    address: address.street,
                    building: address.building,
                    floor: address.floor,
                    apartment: address.apartment,
                    label: 'عنوان توصيل',
                    isDefault: customer.addresses.length === 0,
                    lastUsedAt: now,
                },
            });
            addressSynced = true;
        }
        else {
            const existing = customer.addresses.find((a) => a.areaId === address.areaId && a.address && a.address.includes(address.street.slice(0, 20)));
            if (existing) {
                await prisma.customerAddress.update({ where: { id: existing.id }, data: { lastUsedAt: now } });
            }
        }
    }
    const reloaded = await prisma.customer.findUnique({ where: { id: customer.id }, include: { addresses: true } });
    return { customer: reloaded || customer, isNew, addressSynced };
}
//# sourceMappingURL=customerService.js.map