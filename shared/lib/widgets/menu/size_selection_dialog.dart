import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/models/product_size_model.dart';

class SizeSelectionDialog extends StatefulWidget {
  final DisplayProduct product;
  final ProductSize? initialSize;
  final bool showQuantity;
  final int initialQuantity;
  final ValueChanged<int>? onQuantityChanged;

  const SizeSelectionDialog({
    super.key,
    required this.product,
    this.initialSize,
    this.showQuantity = false,
    this.initialQuantity = 1,
    this.onQuantityChanged,
  });

  static Future<ProductSize?> show(
    BuildContext context,
    DisplayProduct product, {
    ProductSize? initialSize,
    bool showQuantity = false,
    int initialQuantity = 1,
    ValueChanged<int>? onQuantityChanged,
  }) {
    return showModalBottomSheet<ProductSize>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SizeSelectionDialog(
        product: product,
        initialSize: initialSize,
        showQuantity: showQuantity,
        initialQuantity: initialQuantity,
        onQuantityChanged: onQuantityChanged,
      ),
    );
  }

  @override
  State<SizeSelectionDialog> createState() => _SizeSelectionDialogState();
}

class _SizeSelectionDialogState extends State<SizeSelectionDialog> {
  ProductSize? _selected;
  late int _quantity;

  @override
  void initState() {
    super.initState();
    _quantity = widget.initialQuantity.clamp(1, 99);
    final available = widget.product.sizes.where((s) => s.isAvailable);
    if (widget.initialSize != null &&
        available.any((s) => s.id == widget.initialSize!.id)) {
      _selected = widget.initialSize;
    } else {
      _selected = available.isEmpty ? null : available.first;
    }
  }

  void _changeQuantity(int delta) {
    final next = (_quantity + delta).clamp(1, 99);
    if (next == _quantity) return;
    setState(() => _quantity = next);
    widget.onQuantityChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final productName = isRtl ? widget.product.nameAr : widget.product.name;
    final hasRange = widget.product.sizes.any((s) => s.hasPriceRange);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Handle bar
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
            'إضافة $productName',
            style: theme.textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'اختر المقاس',
            style: TextStyle(color: Colors.grey[600], fontSize: 14),
            textAlign: TextAlign.center,
          ),
          if (hasRange) ...[
            const SizedBox(height: 4),
            Text(
              'الأسعار تختلف باختلاف الفرع',
              style: TextStyle(color: Colors.grey[400], fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 20),

          // Size options
          ...widget.product.sizes.map((size) => _SizeOption(
                size: size,
                selected: _selected?.id == size.id,
                isRtl: isRtl,
                onTap: size.isAvailable
                    ? () => setState(() => _selected = size)
                    : null,
              )),

          if (widget.showQuantity) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'الكمية',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 16),
                IconButton.filledTonal(
                  tooltip: 'تقليل الكمية',
                  onPressed: _quantity > 1 ? () => _changeQuantity(-1) : null,
                  icon: const Icon(Icons.remove),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    '$_quantity',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton.filled(
                  tooltip: 'زيادة الكمية',
                  onPressed: _quantity < 99 ? () => _changeQuantity(1) : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ],

          const SizedBox(height: 16),

          // Add button — shows price range when applicable
          FilledButton.icon(
            onPressed: _selected != null
                ? () => Navigator.pop(context, _selected)
                : null,
            icon: const Icon(Icons.add_shopping_cart),
            label: Text(
              _selected != null
                  ? 'إضافة للسلة  •  ${_selected!.displayPrice}'
                  : 'اختر مقاساً',
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

class _SizeOption extends StatelessWidget {
  final ProductSize size;
  final bool selected;
  final bool isRtl;
  final VoidCallback? onTap;

  const _SizeOption({
    required this.size,
    required this.selected,
    required this.isRtl,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = size.isAvailable;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary
                  : available
                      ? theme.colorScheme.outline.withAlpha(80)
                      : Colors.grey[300]!,
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(12),
            color: selected
                ? theme.colorScheme.primary.withAlpha(20)
                : available
                    ? null
                    : Colors.grey[100],
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected
                    ? theme.colorScheme.primary
                    : available
                        ? Colors.grey[400]
                        : Colors.grey[300],
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  isRtl ? size.nameAr : size.name,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                    fontSize: 15,
                    color: available ? null : Colors.grey[500],
                  ),
                ),
              ),
              // Show price or range
              Text(
                size.displayPrice,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: size.hasPriceRange ? 13 : 15,
                  color:
                      available ? theme.colorScheme.primary : Colors.grey[400],
                ),
              ),
              if (!available) ...[
                const SizedBox(width: 8),
                Text(
                  'غير متوفر',
                  style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
