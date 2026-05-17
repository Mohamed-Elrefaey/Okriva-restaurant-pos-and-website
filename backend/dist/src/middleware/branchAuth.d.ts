import { Request, Response, NextFunction } from 'express';
export interface BranchRequest extends Request {
    user?: {
        id: string;
        role: string;
        branchId: string;
        restaurantId: string;
        branchSlug?: string;
        restaurantSlug?: string;
        name?: string;
    };
    userId?: string;
    userRole?: string;
    branchId?: string;
    restaurantId?: string;
    branchSlug?: string;
    restaurantSlug?: string;
}
/**
 * Core branch auth middleware.
 * - Decodes JWT → sets req.branchId from token.branchId
 * - Admin role: if X-Branch-ID header is present, validates that the branch
 *   belongs to the same restaurant as the token, then switches req.branchId
 * - Cashier role: branchId is locked to JWT value; X-Branch-ID is ignored
 */
export declare function requireBranchAuth(req: BranchRequest, res: Response, next: NextFunction): Promise<Response<any, Record<string, any>> | undefined>;
/** Same as requireBranchAuth but also enforces admin role */
export declare function requireBranchAdmin(req: BranchRequest, res: Response, next: NextFunction): Promise<void>;
/** Optional branch auth — sets req.branchId if token present, does NOT block */
export declare function optionalBranchAuth(req: BranchRequest, res: Response, next: NextFunction): Promise<void>;
export default requireBranchAuth;
//# sourceMappingURL=branchAuth.d.ts.map