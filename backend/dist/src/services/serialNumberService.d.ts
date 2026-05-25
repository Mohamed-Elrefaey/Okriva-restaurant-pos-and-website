import { prisma } from '../index';
/** Use this inside a prisma.$transaction for atomic serial + order creation. */
export declare function getNextSerialNumberInTx(tx: Omit<typeof prisma, '$connect' | '$disconnect' | '$on' | '$transaction' | '$use' | '$extends'>, branchId: string): Promise<{
    serialNumber: number;
    simpleOrderNumber: string;
    formattedSerial: string;
}>;
/** Convenience wrapper for non-transactional callers (e.g. web order in index.ts). */
export declare function getNextSerialNumber(branchId: string): Promise<{
    serialNumber: number;
    simpleOrderNumber: string;
    formattedSerial: string;
}>;
export declare function getCurrentSerialNumber(branchId: string): Promise<{
    serialNumber: number;
    simpleOrderNumber: string;
    formattedSerial: string;
}>;
export declare function formatSerialNumber(serialNumber: number, date?: Date): {
    simpleOrderNumber: string;
    formattedSerial: string;
};
//# sourceMappingURL=serialNumberService.d.ts.map