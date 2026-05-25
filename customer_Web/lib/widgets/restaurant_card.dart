import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/customer_api_service.dart';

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
    final theme = Theme.of(context);
    final isAccepting = restaurant.acceptingWebOrders;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Logo / hero image
            Container(
              height: 120,
              color: isAccepting
                  ? theme.colorScheme.primary.withAlpha(20)
                  : Colors.grey.withAlpha(30),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  _buildLogoWidget(theme, isAccepting),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _buildStatusBadge(context, isAccepting),
                  ),
                ],
              ),
            ),
            // Info section
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    restaurant.displayName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (restaurant.name != restaurant.displayName) ...[
                    const SizedBox(height: 2),
                    Text(
                      restaurant.name,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.grey[600],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.store_outlined,
                          size: 14, color: Colors.grey[500]),
                      const SizedBox(width: 4),
                      Text(
                        '${restaurant.branchCount} ${restaurant.branchCount == 1 ? 'فرع' : 'فروع'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.grey[600],
                        ),
                      ),
                      const Spacer(),
                      if (isAccepting)
                        Icon(Icons.arrow_forward_ios,
                            size: 12,
                            color: theme.colorScheme.primary),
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

  Widget _buildLogoWidget(ThemeData theme, bool isAccepting) {
    final logoUrl = restaurant.logoUrl;
    if (logoUrl != null) {
      if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Image.network(
            logoUrl,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _defaultIcon(theme, isAccepting),
            loadingBuilder: (_, child, progress) =>
                progress == null ? child : const Center(child: CircularProgressIndicator()),
          ),
        );
      }
      if (logoUrl.contains(',')) {
        try {
          final bytes = base64Decode(logoUrl.split(',').last);
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Image.memory(bytes, fit: BoxFit.contain),
          );
        } catch (_) {}
      }
    }
    return _defaultIcon(theme, isAccepting);
  }

  Widget _defaultIcon(ThemeData theme, bool isAccepting) {
    return Icon(
      Icons.restaurant,
      size: 48,
      color: isAccepting
          ? theme.colorScheme.primary.withAlpha(100)
          : Colors.grey.withAlpha(80),
    );
  }

  Widget _buildStatusBadge(BuildContext context, bool isAccepting) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isAccepting ? Colors.green : Colors.red,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isAccepting ? Icons.check_circle : Icons.cancel,
            size: 10,
            color: Colors.white,
          ),
          const SizedBox(width: 4),
          Text(
            isAccepting ? 'يستقبل طلبات' : 'متوقف',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
