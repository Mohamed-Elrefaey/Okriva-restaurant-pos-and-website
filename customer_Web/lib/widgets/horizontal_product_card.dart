import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../utils/customer_theme.dart';

class HorizontalProductCard extends StatelessWidget {
  final DisplayProduct product;
  final bool canOrder;
  final VoidCallback onAdd;
  final VoidCallback onTap;

  const HorizontalProductCard({
    super.key,
    required this.product,
    this.canOrder = true,
    required this.onAdd,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final price = product.branchPrices.isNotEmpty
        ? product.branchPrices.first.price
        : 0.0;
    final hasImage = product.imageUrl != null && product.imageUrl!.isNotEmpty;
    final showEnglishName =
        product.name.isNotEmpty && product.name != product.nameAr;

    return GestureDetector(
      onTap: canOrder ? onTap : null,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        decoration: BoxDecoration(
          color: CustomerColors.surfaceContainer,
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
          border: Border.all(
            color: CustomerColors.outline.withAlpha(30),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            // LEFT: Product details
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      product.nameAr.isNotEmpty
                          ? product.nameAr
                          : product.name,
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.bodyMd,
                        fontWeight: FontWeight.w600,
                        color: CustomerColors.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (showEnglishName)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          product.name,
                          style: GoogleFonts.getFont(
                            CustomerFonts.bodyFont,
                            fontSize: CustomerFonts.bodySm,
                            color: CustomerColors.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (product.descriptionAr != null &&
                        product.descriptionAr!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          product.descriptionAr!,
                          style: GoogleFonts.getFont(
                            CustomerFonts.bodyFont,
                            fontSize: CustomerFonts.labelSm,
                            color: CustomerColors.onSurfaceVariant
                                .withAlpha(160),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          '${price.toStringAsFixed(0)} ج.م',
                          style: GoogleFonts.getFont(
                            CustomerFonts.displayFont,
                            fontSize: CustomerFonts.bodyMd,
                            fontWeight: FontWeight.w700,
                            color: CustomerColors.tertiary,
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: canOrder ? onAdd : null,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: canOrder
                                  ? CustomerColors.primary
                                  : CustomerColors.outlineVariant
                                      .withAlpha(80),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              canOrder
                                  ? Icons.add_rounded
                                  : Icons.block_rounded,
                              color: canOrder
                                  ? CustomerColors.onPrimary
                                  : CustomerColors.onSurfaceVariant
                                      .withAlpha(100),
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // RIGHT: Product image
            Container(
              width: 84,
              height: 84,
              margin: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
                color: CustomerColors.primary.withAlpha(15),
              ),
              clipBehavior: Clip.antiAlias,
              child: Center(
                child: hasImage ? _buildImage() : _buildPlaceholder(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImage() {
    final url = UrlHelper.fixImageUrl(product.imageUrl);
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        width: 84,
        height: 84,
        headers: const {'Cache-Control': 'no-cache'},
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Container(
            width: 84,
            height: 84,
            color: CustomerColors.surfaceContainer,
            child: const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
        errorBuilder: (ctx, err, stk) => _buildPlaceholder(),
      );
    }
    if (url.contains(',')) {
      try {
        final bytes = base64Decode(url.split(',').last);
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          width: 84,
          height: 84,
        );
      } catch (_) {}
    }
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() {
    return Icon(
      Icons.restaurant_rounded,
      size: 36,
      color: CustomerColors.primary.withAlpha(60),
    );
  }
}
