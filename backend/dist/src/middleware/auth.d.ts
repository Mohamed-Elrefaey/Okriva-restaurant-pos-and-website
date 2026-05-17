import { Request, Response, NextFunction } from 'express';
export interface AuthRequest extends Request {
    user?: {
        id: string;
        role: string;
        branchId?: string;
        restaurantId?: string;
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
export declare function requireAuth(req: AuthRequest, res: Response, next: NextFunction): Promise<Response<any, Record<string, any>> | undefined>;
export declare function requireAdmin(req: AuthRequest, res: Response, next: NextFunction): Promise<Response<any, Record<string, any>> | undefined>;
export declare function optionalAuth(req: AuthRequest, res: Response, next: NextFunction): Promise<void>;
export default requireAuth;
//# sourceMappingURL=auth.d.ts.map