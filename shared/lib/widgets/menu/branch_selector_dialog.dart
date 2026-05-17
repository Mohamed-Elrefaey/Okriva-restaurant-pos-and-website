import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/display_product.dart';

class BranchSelectorDialog extends StatelessWidget {
  final DisplayProduct product;

  const BranchSelectorDialog({super.key, required this.product});

  static Future<BranchPrice?> show(
    BuildContext context,
    DisplayProduct product,
  ) {
    return showModalBottomSheet<BranchPrice>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => BranchSelectorDialog(product: product),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isRtl ? product.nameAr : product.name,
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'اختر الفرع',
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ...product.branchPrices.map((branch) => _buildBranchOption(
                context,
                branch,
                theme,
              )),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildBranchOption(
    BuildContext context,
    BranchPrice branch,
    ThemeData theme,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: branch.isAvailable
            ? () => Navigator.pop(context, branch)
            : null,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(
              color: branch.isAvailable
                  ? theme.colorScheme.primary.withAlpha(60)
                  : Colors.grey[300]!,
            ),
            borderRadius: BorderRadius.circular(12),
            color: branch.isAvailable
                ? theme.colorScheme.primary.withAlpha(10)
                : Colors.grey[100],
          ),
          child: Row(
            children: [
              Icon(
                Icons.store,
                size: 20,
                color: branch.isAvailable
                    ? theme.colorScheme.primary
                    : Colors.grey[400],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      branch.branchName,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: branch.isAvailable
                            ? Colors.black87
                            : Colors.grey[500],
                      ),
                    ),
                    Text(
                      '${branch.price.toStringAsFixed(0)} ج.م',
                      style: TextStyle(
                        fontSize: 12,
                        color: branch.isAvailable
                            ? theme.colorScheme.primary
                            : Colors.grey[400],
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              if (!branch.isAvailable)
                Text(
                  'غير متوفر',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey[500],
                  ),
                ),
              if (branch.isAvailable)
                Icon(
                  Icons.add_circle,
                  color: theme.colorScheme.primary,
                  size: 24,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
