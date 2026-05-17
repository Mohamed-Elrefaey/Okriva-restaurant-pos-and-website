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