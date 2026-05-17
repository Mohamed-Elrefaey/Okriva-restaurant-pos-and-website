import { prisma } from '../index';

export interface BranchRouteResult {
  branchId: string;
  branchName: string;
  acceptingWebOrders: boolean;
}

export interface ProductValidationResult {
  valid: boolean;
  unavailableProducts: string[];
}

export async function getBranchForArea(areaId: string): Promise<BranchRouteResult> {
  const area = await prisma.area.findUnique({
    where: { id: areaId },
    include: {
      branch: {
        select: {
          id: true,
          name: true,
          nameAr: true,
          isActive: true,
          acceptingWebOrders: true,
        },
      },
    },
  });

  if (!area) {
    throw new Error('المنطقة غير موجودة');
  }

  if (!area.isActive) {
    throw new Error('هذه المنطقة غير متاحة حالياً');
  }

  const branch = area.branch;

  if (!branch.isActive) {
    throw new Error('الفرع غير نشط');
  }

  if (!branch.acceptingWebOrders) {
    throw new Error('هذا الفرع لا يستقبل طلبات التوصيل حالياً');
  }

  return {
    branchId: branch.id,
    branchName: branch.nameAr || branch.name,
    acceptingWebOrders: branch.acceptingWebOrders,
  };
}

export async function validateProductsForBranch(
  branchId: string,
  items: Array<{ productId: string; productName?: string }>,
): Promise<ProductValidationResult> {
  const productIds = items.map((item) => item.productId).filter(Boolean);

  if (productIds.length === 0) {
    return { valid: true, unavailableProducts: [] };
  }

  const products = await prisma.product.findMany({
    where: { id: { in: productIds }, branchId },
    select: { id: true, nameAr: true, name: true, isActive: true, isAvailable: true },
  });

  const productMap = new Map(products.map((p) => [p.id, p]));
  const unavailable: string[] = [];

  for (const item of items) {
    const product = productMap.get(item.productId);
    if (!product) {
      // Name-based fallback: the product ID may belong to a different branch
      // (unified menu groups same-name products under one canonical ID).
      // Check if a product with the same name exists and is active in this branch.
      if (item.productName) {
        const fallback = await prisma.product.findFirst({
          where: {
            branchId,
            isActive: true,
            isAvailable: true,
            OR: [
              { nameAr: item.productName },
              { name: item.productName },
            ],
          },
          select: { id: true },
        });
        if (fallback) continue; // Found same-name product in this branch
      }
      unavailable.push(item.productName || item.productId);
    } else if (!product.isActive || !product.isAvailable) {
      unavailable.push(product.nameAr || product.name);
    }
  }

  return {
    valid: unavailable.length === 0,
    unavailableProducts: unavailable,
  };
}
