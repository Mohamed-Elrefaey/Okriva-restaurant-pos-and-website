import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/customer_api_service.dart';
import '../utils/customer_theme.dart';

class RestaurantCard extends StatelessWidget {
  final RestaurantSummary restaurant;
  final VoidCallback? onTap;

  const RestaurantCard({
    super.key,
    required this.restaurant,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isAccepting = restaurant.acceptingWebOrders;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: CustomerColors.surfaceContainer,
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
          border: Border.all(
            color: isAccepting
                ? CustomerColors.outlineVariant.withAlpha(60)
                : CustomerColors.outlineVariant.withAlpha(30),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 120,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isAccepting
                      ? [
                          CustomerColors.primary.withAlpha(30),
                          CustomerColors.surfaceContainerLowest,
                        ]
                      : [
                          CustomerColors.outlineVariant.withAlpha(30),
                          CustomerColors.surfaceContainerLowest,
                        ],
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  _buildLogo(),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: _buildStatusBadge(isAccepting),
                  ),
                  if (isAccepting)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: CustomerColors.primary.withAlpha(30),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Icon(
                          Icons.arrow_back_rounded,
                          size: 14,
                          color: CustomerColors.primary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    restaurant.displayName,
                    style: GoogleFonts.getFont(
                      CustomerFonts.displayFont,
                      fontSize: CustomerFonts.titleSm,
                      fontWeight: FontWeight.w700,
                      color: CustomerColors.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.store_outlined,
                          size: 12,
                          color:
                              CustomerColors.onSurfaceVariant.withAlpha(150)),
                      const SizedBox(width: 4),
                      Text(
                        '${restaurant.branchCount} ${restaurant.branchCount == 1 ? 'فرع' : 'فروع'}',
                        style: GoogleFonts.getFont(
                          CustomerFonts.bodyFont,
                          fontSize: CustomerFonts.bodySm,
                          fontWeight: FontWeight.w400,
                          color: CustomerColors.onSurfaceVariant.withAlpha(150),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLogo() {
    final logoUrl = restaurant.logoUrl;
    if (logoUrl != null) {
      if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Image.network(
            logoUrl,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _defaultIcon(),
          ),
        );
      }
      if (logoUrl.contains(',')) {
        try {
          final bytes = base64Decode(logoUrl.split(',').last);
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Image.memory(bytes, fit: BoxFit.contain),
          );
        } catch (_) {}
      }
    }
    return _defaultIcon();
  }

  Widget _defaultIcon() {
    return Icon(
      Icons.restaurant_rounded,
      size: 48,
      color: CustomerColors.primary.withAlpha(80),
    );
  }

  Widget _buildStatusBadge(bool isAccepting) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isAccepting
            ? CustomerColors.secondary.withAlpha(30)
            : CustomerColors.error.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isAccepting
              ? CustomerColors.secondary.withAlpha(80)
              : CustomerColors.error.withAlpha(80),
          width: 0.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isAccepting ? Icons.check_circle_rounded : Icons.cancel_rounded,
            size: 10,
            color:
                isAccepting ? CustomerColors.secondary : CustomerColors.error,
          ),
          const SizedBox(width: 4),
          Text(
            isAccepting ? 'يستقبل طلبات' : 'متوقف',
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color:
                  isAccepting ? CustomerColors.secondary : CustomerColors.error,
            ),
          ),
        ],
      ),
    );
  }
}
