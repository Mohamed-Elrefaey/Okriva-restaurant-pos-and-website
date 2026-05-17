interface PrintJob {
    orderId: string;
    orderNumber: string;
    type: 'KITCHEN' | 'DELIVERY' | 'WAITING' | 'INVOICE';
    copies: number;
    customerName?: string;
    customerPhone?: string;
    address?: string;
    areaName?: string;
    items: Array<{
        name: string;
        quantity: number;
        price: number;
        extras?: string;
        notes?: string;
    }>;
    total: number;
    paymentMethod?: string;
    createdAt: string;
}
declare class PrintSpooler {
    private queue;
    private isProcessing;
    addJob(job: PrintJob): Promise<void>;
    private processQueue;
    private printJob;
    private simulatePrint;
    private formatReceipt;
    private center;
    private pad;
    private padRight;
    private printUSB;
    private printNetwork;
}
export declare const printSpooler: PrintSpooler;
export default printSpooler;
//# sourceMappingURL=printSpooler.d.ts.map