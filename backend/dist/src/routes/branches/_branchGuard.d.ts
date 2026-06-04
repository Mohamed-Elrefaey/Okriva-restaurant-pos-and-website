import { AuthRequest } from '../../middleware/auth';
import { Response } from 'express';
/**
 * Verify that branchId from URL belongs to the authenticated user's restaurant.
 * Returns the branch on success, sends 403 and returns null on failure.
 */
export declare function guardBranch(req: AuthRequest, res: Response, branchId: string): Promise<{
    phone: string | null;
    name: string;
    restaurantId: string;
    address: string | null;
    id: string;
    isActive: boolean;
    createdAt: Date;
    updatedAt: Date;
    slug: string;
    apiKey: string | null;
    nameAr: string | null;
    isMain: boolean;
    acceptingWebOrders: boolean;
    currentSerialNumber: number;
    serialNumberUpdatedAt: Date;
    serialDate: Date;
    logoUrl: string | null;
} | null>;
//# sourceMappingURL=_branchGuard.d.ts.map