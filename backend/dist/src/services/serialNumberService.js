"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.getNextSerialNumber = getNextSerialNumber;
exports.getCurrentSerialNumber = getCurrentSerialNumber;
exports.formatSerialNumber = formatSerialNumber;
const index_1 = require("../index");
const MAX_SERIAL = 1000;
function formatDayMonth(date) {
    const d = date.getDate().toString().padStart(2, '0');
    const m = (date.getMonth() + 1).toString().padStart(2, '0');
    return `${d}${m}`;
}
function isSameDay(a, b) {
    return (a.getFullYear() === b.getFullYear() &&
        a.getMonth() === b.getMonth() &&
        a.getDate() === b.getDate());
}
async function getNextSerialNumber(branchId) {
    const branch = await index_1.prisma.branch.findUnique({
        where: { id: branchId },
        select: { currentSerialNumber: true, serialDate: true },
    });
    if (!branch)
        throw new Error('Branch not found');
    const now = new Date();
    const isNewDay = !isSameDay(branch.serialDate, now);
    const nextSerial = isNewDay ? 1 : (branch.currentSerialNumber >= MAX_SERIAL ? 1 : branch.currentSerialNumber + 1);
    const dayMonth = formatDayMonth(now);
    await index_1.prisma.branch.update({
        where: { id: branchId },
        data: { currentSerialNumber: nextSerial, serialNumberUpdatedAt: now, serialDate: now },
    });
    return {
        serialNumber: nextSerial,
        simpleOrderNumber: `#${nextSerial}`,
        formattedSerial: `#${nextSerial}-${dayMonth}`,
    };
}
async function getCurrentSerialNumber(branchId) {
    const branch = await index_1.prisma.branch.findUnique({
        where: { id: branchId },
        select: { currentSerialNumber: true, serialDate: true },
    });
    if (!branch)
        throw new Error('Branch not found');
    const now = new Date();
    const isNewDay = !isSameDay(branch.serialDate, now);
    const serial = isNewDay ? 0 : branch.currentSerialNumber;
    const dayMonth = formatDayMonth(now);
    return {
        serialNumber: serial,
        simpleOrderNumber: `#${serial}`,
        formattedSerial: `#${serial}-${dayMonth}`,
    };
}
function formatSerialNumber(serialNumber, date = new Date()) {
    const dayMonth = formatDayMonth(date);
    return {
        simpleOrderNumber: `#${serialNumber}`,
        formattedSerial: `#${serialNumber}-${dayMonth}`,
    };
}
//# sourceMappingURL=serialNumberService.js.map