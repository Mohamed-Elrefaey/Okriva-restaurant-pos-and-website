import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/utils/log.dart';
import 'package:quickserve_shared/utils/url_helper.dart';

import '../utils/customer_theme.dart';

/// A compact, image-led card that works equally well in a one-column phone
/// list and a multi-column web menu.
class HorizontalProductCard extends StatelessWidget {
  /// Card height. Kept as a constant because the image is sized to match it and
  /// the menu grid needs it to compute row extents.
  static const double height = 102;

  /// The image is square — same width as the card is tall.
  /// Breathing room around the photo on all four sides.
  static const double _imageInset = 7;

  /// Kept square: the card is [height] tall, so the tile is that minus the
  /// inset above and below.
  static const double _imageSize = height - (_imageInset * 2);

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
    final hasImage = product.imageUrl?.trim().isNotEmpty ?? false;
    final available = product.isAvailable;
    final orderable = canOrder && available;

    return Semantics(
      button: orderable,
      label: product.nameAr.isNotEmpty ? product.nameAr : product.name,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: orderable ? onTap : null,
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusLg),
          child: Opacity(
            opacity: available ? 1 : .52,
            child: Ink(
              height: height,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    CustomerColors.surfaceContainerHigh,
                    CustomerColors.surfaceContainer
                  ],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(CustomerSpacing.radiusLg),
                border: Border.all(color: CustomerColors.outline.withAlpha(38)),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withAlpha(34),
                      blurRadius: 18,
                      offset: const Offset(0, 8))
                ],
              ),
              child: Row(
                children: [
                  // Inset and rounded, so the photo reads as a tile sitting on
                  // the card rather than a panel welded to its edge. The
                  // divider that separated it is gone with the gap — the
                  // margin already does that job.
                  Padding(
                    padding: const EdgeInsets.all(_imageInset),
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular(CustomerSpacing.radiusLg),
                      child: Container(
                        width: _imageSize,
                        height: _imageSize,
                        color: CustomerColors.primary.withAlpha(18),
                        child: hasImage ? _buildImage() : _buildPlaceholder(),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding:
                          const EdgeInsetsDirectional.fromSTEB(11, 8, 9, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.nameAr.isNotEmpty
                                ? product.nameAr
                                : product.name,
                            style: GoogleFonts.getFont(CustomerFonts.bodyFont,
                                fontSize: CustomerFonts.bodyMd,
                                fontWeight: FontWeight.w800,
                                height: 1.2,
                                color: CustomerColors.onSurface),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          // The description is dropped when the item can't be
                          // ordered so the "غير متاح" badge takes its row
                          // instead — at this height only one of the two fits.
                          if (available &&
                              (product.descriptionAr?.isNotEmpty ?? false))
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(product.descriptionAr!,
                                  style: GoogleFonts.getFont(
                                      CustomerFonts.bodyFont,
                                      fontSize: CustomerFonts.labelSm,
                                      height: 1.3,
                                      color: CustomerColors.onSurfaceVariant
                                          .withAlpha(170)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                          if (!available)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text('غير متاح حالياً',
                                  style: GoogleFonts.getFont(
                                      CustomerFonts.bodyFont,
                                      fontSize: CustomerFonts.labelSm,
                                      fontWeight: FontWeight.w700,
                                      color: CustomerColors.error)),
                            ),
                          const Spacer(),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                    color:
                                        CustomerColors.tertiary.withAlpha(22),
                                    borderRadius: BorderRadius.circular(20)),
                                child: Text('${price.toStringAsFixed(0)} ج.م',
                                    style: GoogleFonts.getFont(
                                        CustomerFonts.displayFont,
                                        fontSize: CustomerFonts.bodyMd,
                                        fontWeight: FontWeight.w800,
                                        color: CustomerColors.tertiary)),
                              ),
                              const Spacer(),
                              Semantics(
                                button: true,
                                label: 'إضافة إلى السلة',
                                child: InkResponse(
                                  onTap: orderable ? onAdd : null,
                                  radius: 28,
                                  child: Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: orderable
                                          ? CustomerColors.primary
                                          : CustomerColors.outlineVariant
                                              .withAlpha(80),
                                      shape: BoxShape.circle,
                                      boxShadow: orderable
                                          ? [
                                              BoxShadow(
                                                  color: CustomerColors.primary
                                                      .withAlpha(80),
                                                  blurRadius: 12,
                                                  offset: const Offset(0, 4))
                                            ]
                                          : null,
                                    ),
                                    child: Icon(
                                        orderable
                                            ? Icons.add_rounded
                                            : Icons.block_rounded,
                                        color: orderable
                                            ? CustomerColors.onPrimary
                                            : CustomerColors.onSurfaceVariant
                                                .withAlpha(100),
                                        size: 21),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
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
        width: _imageSize,
        height: _imageSize,
        cacheWidth: 255,
        cacheHeight: 255,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : _buildImageLoading(),
        errorBuilder: (_, __, ___) => _buildPlaceholder(),
      );
    }
    if (url.contains(',')) {
      try {
        return Image.memory(base64Decode(url.split(',').last),
            fit: BoxFit.cover, width: _imageSize, height: _imageSize);
      } catch (error) {
        Log.w('HorizontalProductCard', 'Could not decode image', error);
      }
    }
    return _buildPlaceholder();
  }

  Widget _buildImageLoading() => Container(
        color: CustomerColors.surfaceContainerHigh,
        child: Center(
          child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: CustomerColors.primary.withAlpha(180))),
        ),
      );

  Widget _buildPlaceholder() => Container(
        color: CustomerColors.surfaceContainerHigh,
        child: Center(
            child: Icon(Icons.restaurant_menu_rounded,
                size: 34, color: CustomerColors.primary.withAlpha(105))),
      );
}
