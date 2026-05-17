"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
const express_1 = require("express");
const index_1 = require("../../index");
const router = (0, express_1.Router)();
router.get('/unified-menu', async (req, res) => {
    try {
        const { restaurantSlug } = req.query;
        if (!restaurantSlug) {
            return res.status(400).json({ error: 'restaurantSlug مطلوب' });
        }
        const restaurant = await index_1.prisma.restaurant.findUnique({
            where: { slug: restaurantSlug, isActive: true },
        });
        if (!restaurant) {
            return res.status(404).json({ error: 'المطعم غير موجود' });
        }
        const branches = await index_1.prisma.branch.findMany({
            where: { restaurantId: restaurant.id, isActive: true },
            select: { id: true, name: true, nameAr: true },
        });
        const branchIds = branches.map((b) => b.id);
        const products = await index_1.prisma.product.findMany({
            where: {
                branchId: { in: branchIds },
                isActive: true,
                isAvailable: true,
            },
            include: {
                branch: { select: { id: true, name: true, nameAr: true } },
                category: true,
                sizes: true,
                extras: true,
            },
            orderBy: { nameAr: 'asc' },
        });
        const categories = await index_1.prisma.category.findMany({
            where: { branchId: { in: branchIds }, isActive: true },
            orderBy: { sortOrder: 'asc' },
        });
        // Deduplicate categories by nameAr keeping the FIRST occurrence so the
        // canonical id is stable regardless of branch order.
        const seenCategoryNames = new Set();
        const uniqueCategories = [];
        for (const c of categories) {
            if (!seenCategoryNames.has(c.nameAr)) {
                seenCategoryNames.add(c.nameAr);
                uniqueCategories.push(c);
            }
        }
        // Build a nameAr → canonical id map so every product references the same
        // category id that appears in uniqueCategories.
        const categoryNameToId = new Map(uniqueCategories.map((c) => [c.nameAr, c.id]));
        // Normalise a product name for deduplication: trim surrounding whitespace,
        // collapse internal whitespace runs to a single space, lower-case.
        // Arabic locale doesn't benefit from .toLowerCase(), but it is harmless and
        // protects against mixed-case Latin product names.
        const normaliseName = (s) => s.trim().replace(/\s+/g, ' ').toLowerCase();
        const unifiedMap = new Map();
        for (const product of products) {
            // Use the Arabic name as canonical; fall back to English if absent.
            const rawName = product.nameAr || product.name;
            const key = normaliseName(rawName);
            const canonicalCategoryId = categoryNameToId.get(product.category?.nameAr || '') ||
                product.categoryId;
            if (!unifiedMap.has(key)) {
                const defaultSize = product.sizes[0];
                unifiedMap.set(key, {
                    id: product.id,
                    name: product.name,
                    nameAr: product.nameAr,
                    description: product.description,
                    descriptionAr: product.descriptionAr,
                    imageUrl: product.imageUrl,
                    type: product.type,
                    categoryId: canonicalCategoryId,
                    categoryName: product.category?.nameAr || '',
                    minPrice: defaultSize?.price || product.basePrice,
                    maxPrice: defaultSize?.price || product.basePrice,
                    prepTime: product.prepTime,
                    branches: [
                        {
                            branchId: product.branchId,
                            branchName: product.branch.nameAr || product.branch.name,
                            price: defaultSize?.price || product.basePrice,
                            sizes: product.sizes,
                            extras: product.extras,
                        },
                    ],
                });
            }
            else {
                const existing = unifiedMap.get(key);
                const price = product.sizes[0]?.price || product.basePrice;
                existing.minPrice = Math.min(existing.minPrice, price);
                existing.maxPrice = Math.max(existing.maxPrice, price);
                existing.branches.push({
                    branchId: product.branchId,
                    branchName: product.branch.nameAr || product.branch.name,
                    price,
                    sizes: product.sizes,
                    extras: product.extras,
                });
            }
        }
        // ── Merge sizes and extras within each unified product ──────────────────
        // Different branches carry the same logical size/extra with different IDs
        // and potentially different prices.  Group by normalised name and compute
        // minPrice / maxPrice so the frontend can show price ranges without doing
        // its own per-branch iteration.
        for (const product of unifiedMap.values()) {
            // ── Sizes ──────────────────────────────────────────────────────────────
            const sizeGroups = new Map();
            for (const branch of product.branches) {
                for (const size of branch.sizes) {
                    const key = normaliseName(size.nameAr || size.name || '');
                    if (!sizeGroups.has(key)) {
                        sizeGroups.set(key, {
                            name: size.name ?? '',
                            nameAr: size.nameAr ?? '',
                            prices: [Number(size.price ?? 0)],
                        });
                    }
                    else {
                        sizeGroups.get(key).prices.push(Number(size.price ?? 0));
                    }
                }
            }
            product.mergedSizes = Array.from(sizeGroups.values()).map((g) => ({
                name: g.name,
                nameAr: g.nameAr,
                minPrice: Math.min(...g.prices),
                maxPrice: Math.max(...g.prices),
                isAvailable: true,
            }));
            // ── Extras ─────────────────────────────────────────────────────────────
            const extraGroups = new Map();
            for (const branch of product.branches) {
                for (const extra of branch.extras) {
                    const key = normaliseName(extra.nameAr || extra.name || '');
                    if (!extraGroups.has(key)) {
                        extraGroups.set(key, {
                            name: extra.name ?? '',
                            nameAr: extra.nameAr ?? '',
                            prices: [Number(extra.price ?? 0)],
                            isActive: extra.isActive ?? true,
                        });
                    }
                    else {
                        extraGroups.get(key).prices.push(Number(extra.price ?? 0));
                    }
                }
            }
            product.mergedExtras = Array.from(extraGroups.values()).map((g) => ({
                name: g.name,
                nameAr: g.nameAr,
                minPrice: Math.min(...g.prices),
                maxPrice: Math.max(...g.prices),
                isActive: g.isActive,
            }));
        }
        const unifiedProducts = Array.from(unifiedMap.values());
        res.json({
            success: true,
            products: unifiedProducts,
            categories: uniqueCategories.map((c) => ({
                id: c.id,
                name: c.name,
                nameAr: c.nameAr,
                sortOrder: c.sortOrder,
            })),
            branches: branches.map((b) => ({
                id: b.id,
                name: b.name,
                nameAr: b.nameAr,
            })),
        });
    }
    catch (error) {
        console.error('Unified menu error:', error);
        res.status(500).json({ error: error.message });
    }
});
exports.default = router;
//# sourceMappingURL=unified-menu.js.map