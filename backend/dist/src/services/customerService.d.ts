export interface CustomerOrderData {
    phone: string;
    name?: string;
    restaurantId: string;
    orderTotal: number;
    orderId?: string;
    address?: {
        areaId?: string;
        street?: string;
        building?: string;
        floor?: string;
        apartment?: string;
    };
}
export interface CustomerResult {
    customer: any;
    isNew: boolean;
    addressSynced: boolean;
}
export declare function findOrCreateCustomer(data: CustomerOrderData): Promise<CustomerResult>;
//# sourceMappingURL=customerService.d.ts.map