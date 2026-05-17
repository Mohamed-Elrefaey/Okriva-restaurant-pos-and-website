export interface BranchRouteResult {
    branchId: string;
    branchName: string;
    acceptingWebOrders: boolean;
}
export interface ProductValidationResult {
    valid: boolean;
    unavailableProducts: string[];
}
export declare function getBranchForArea(areaId: string): Promise<BranchRouteResult>;
export declare function validateProductsForBranch(branchId: string, items: Array<{
    productId: string;
    productName?: string;
}>): Promise<ProductValidationResult>;
//# sourceMappingURL=orderRouter.d.ts.map