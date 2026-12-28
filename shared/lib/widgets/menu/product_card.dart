import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/utils/category_icons.dart';

class ProductCard extends StatelessWidget {
  final DisplayProduct product;
  final String? categoryNameAr;
  final String? categoryName;
  final bool canOrder;
  final bool isMultiBranchMode;
  final VoidCallback? onTap;
  final VoidCallback? onAddToCart;

  const ProductCard({
    super.key,
    required this.product,
    this.categoryNameAr,
    this.categoryName,
    this.canOrder = true,
    this.isMultiBranchMode = false,
    this.onTap,
    this.onAddToCart,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canOrder ? onTap : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _buildImageSection(theme),
            ),
            _buildInfoSection(theme, isRtl),
          ],
        ),
      ),
    );
  }

  Widget _buildImageSection(ThemeData theme) {
    if (product.imageUrl != null && product.imageUrl!.isNotEmpty) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.network(
            product.imageUrl!,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _buildPlaceholder(theme),
            loadingBuilder: (_, child, progress) {
              if (progress == null) return child;
              return _buildPlaceholder(theme);
            },
          ),
          if (!product.isAvailable)
            Container(
              color: Colors.black45,
              child: const Center(
                child: Text(
                  'غير متوفر',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          if (_productBadge != null)
            Positioned(
              top: 4,
              right: 4,
              child: _productBadge!(theme),
            ),
        ],
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildPlaceholder(theme),
        if (!product.isAvailable)
          Container(
            color: Colors.black45,
            child: const Center(
              child: Text(
                'غير متوفر',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        if (_productBadge != null)
          Positioned(
            top: 4,
            right: 4,
            child: _productBadge!(theme),
          ),
      ],
    );
  }

  Widget _buildPlaceholder(ThemeData theme) {
    final icon = CategoryIcons.getIconForCategory(
      categoryNameAr ?? '',
      categoryName ?? '',
    );
    final iconColor = CategoryIcons.getIconColor(
      categoryNameAr ?? '',
      categoryName ?? '',
    );
    return Container(
      color: theme.colorScheme.surfaceContainerHighest.withAlpha(50),
      child: Icon(icon, size: 28, color: iconColor),
    );
  }

  /// Returns a badge builder for the product type, or null for normal products.
  Widget Function(ThemeData)? get _productBadge {
    if (product.isWeightProduct) {
      return (theme) => _badge('بالوزن', theme.colorScheme.tertiary, theme);
    }
    if (product.isSizedProduct) {
      return (theme) => _badge('مقاسات', theme.colorScheme.secondary, theme);
    }
    if (product.hasExtras) {
      return (theme) => _badge('إضافات', theme.colorScheme.error, theme);
    }
    return null;
  }

  Widget _badge(String label, Color color, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildInfoSection(ThemeData theme, bool isRtl) {
    final showBranchCount =
        isMultiBranchMode && product.branchPrices.length > 1;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isRtl
                ? (product.nameAr.isNotEmpty ? product.nameAr : product.name)
                : (product.name.isNotEmpty ? product.name : product.nameAr),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Text(
                  product.displayPrice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              if (showBranchCount)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${product.branchPrices.length} فروع',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 28,
            child: _buildAddButton(theme),
          ),
        ],
      ),
    );
  }

  Widget _buildAddButton(ThemeData theme) {
    return InkWell(
      onTap: canOrder ? onAddToCart : null,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        decoration: BoxDecoration(
          color: canOrder
              ? theme.colorScheme.primary
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.add_shopping_cart,
          size: 14,
          color: canOrder
              ? theme.colorScheme.onPrimary
              : theme.colorScheme.onSurface.withAlpha(120),
        ),
      ),
    );
  }
}
