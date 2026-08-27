import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/models/display_product.dart';

class ExtrasSelectionSheet extends StatefulWidget {
  final DisplayProduct product;
  final Set<String>? initialSelectedIds;

  /// Counts already on the line, so reopening the sheet on an item with double
  /// cheese shows two rather than resetting it to one.
  final Map<String, int>? initialQuantities;
  final double? basePrice;

  const ExtrasSelectionSheet({
    super.key,
    required this.product,
    this.initialSelectedIds,
    this.initialQuantities,
    this.basePrice,
  });

  /// Shows the extras sheet. Returns the selected [ExtraSelection] list (may
  /// be empty if the customer chose no extras), or null if the sheet was
  /// dismissed without confirming.
  static Future<List<ExtraSelection>?> show(
    BuildContext context,
    DisplayProduct product, {
    Set<String>? initialSelectedIds,
    Map<String, int>? initialQuantities,
    double? basePrice,
  }) {
    return showModalBottomSheet<List<ExtraSelection>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ExtrasSelectionSheet(
        product: product,
        initialSelectedIds: initialSelectedIds,
        initialQuantities: initialQuantities,
        basePrice: basePrice,
      ),
    );
  }

  @override
  State<ExtrasSelectionSheet> createState() => _ExtrasSelectionSheetState();
}

class _ExtrasSelectionSheetState extends State<ExtrasSelectionSheet> {
  /// Extra id to how many were asked for. An id absent from the map is not
  /// selected; a count is never allowed to reach zero while still present, so
  /// membership alone answers "is this chosen".
  late final Map<String, int> _quantities;

  Set<String> get _selectedIds => _quantities.keys.toSet();

  int _qtyOf(String id) => _quantities[id] ?? 0;

  void _setQty(String id, int qty) {
    setState(() {
      if (qty <= 0) {
        _quantities.remove(id);
      } else {
        _quantities[id] = qty;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _quantities = {
      for (final id in widget.initialSelectedIds ?? const <String>{})
        id: widget.initialQuantities?[id] ?? 1,
    };
  }

  List<ExtraSelection> get _selectedExtras => widget.product.extras
      .where((e) => e.isActive && _quantities.containsKey(e.id))
      .map((e) {
        final qty = _qtyOf(e.id);
        return ExtraSelection(
          extraId: e.id,
          extraName: e.nameAr.isNotEmpty ? e.nameAr : e.name,
          quantity: qty,
          // Use the minimum price — cheapest branch will fulfil the order.
          unitPrice: e.price,
          totalPrice: e.price * qty,
        );
      })
      .toList();

  double get _basePrice =>
      widget.basePrice ??
      (widget.product.branchPrices.isEmpty
          ? 0
          : widget.product.branchPrices.first.price);

  double get _extrasTotal => widget.product.extras
      .where((e) => e.isActive && _quantities.containsKey(e.id))
      .fold(0.0, (sum, e) => sum + e.price * _qtyOf(e.id));

  double get _totalPrice => _basePrice + _extrasTotal;

  bool get _anyExtraHasRange =>
      widget.product.extras.any((e) => e.isActive && e.hasPriceRange);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final productName = isRtl ? widget.product.nameAr : widget.product.name;
    final activeExtras =
        widget.product.extras.where((e) => e.isActive).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Header ──────────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            children: [
              // Handle bar
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'إضافة $productName',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 2),
              Text(
                'اختر الإضافات (اختياري)',
                style: TextStyle(color: Colors.grey[600], fontSize: 14),
                textAlign: TextAlign.center,
              ),
              if (_anyExtraHasRange) ...[
                const SizedBox(height: 2),
                Text(
                  'الأسعار تختلف باختلاف الفرع',
                  style: TextStyle(color: Colors.grey[400], fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 4),
              // Base price chip
              Chip(
                label: Text(
                  'السعر الأساسي: ${_basePrice.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(fontSize: 12),
                ),
                avatar: Icon(Icons.restaurant_menu,
                    size: 14, color: theme.colorScheme.primary),
                visualDensity: VisualDensity.compact,
              ),
              const Divider(height: 20),
            ],
          ),
        ),

        // ── Extras list (scrollable) ─────────────────────────────────────
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.45,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: activeExtras.length,
            itemBuilder: (_, i) {
              final extra = activeExtras[i];
              return _ExtraItem(
                nameAr: extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
                price: extra.price,
                maxPrice: extra.maxPrice,
                quantity: _qtyOf(extra.id),
                onChanged: (v) => _setQty(extra.id, v == true ? 1 : 0),
                onQuantityChanged: (q) => _setQty(extra.id, q),
              );
            },
          ),
        ),

        // ── Footer: total + confirm ──────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(height: 1),
              const SizedBox(height: 12),

              // Running total
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('الإجمالي',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      '${_totalPrice.toStringAsFixed(0)} ج.م',
                      key: ValueKey(_totalPrice),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
              if (_selectedIds.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '${_basePrice.toStringAsFixed(0)} + ${_extrasTotal.toStringAsFixed(0)} ج.م إضافات',
                  style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                ),
              ],
              const SizedBox(height: 14),

              // Confirm button
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, _selectedExtras),
                icon: const Icon(Icons.add_shopping_cart),
                label: Text(
                  _selectedIds.isEmpty
                      ? 'إضافة للسلة  •  ${_basePrice.toStringAsFixed(0)} ج.م'
                      : 'إضافة للسلة  •  ${_totalPrice.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(fontSize: 15),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Single extra row ─────────────────────────────────────────────────────────

class _ExtraItem extends StatelessWidget {
  final String nameAr;
  final double price;
  final double maxPrice;

  /// Zero means not chosen. Anything above one is a repeat helping.
  final int quantity;
  final ValueChanged<bool?> onChanged;
  final ValueChanged<int> onQuantityChanged;

  const _ExtraItem({
    required this.nameAr,
    required this.price,
    required this.maxPrice,
    required this.quantity,
    required this.onChanged,
    required this.onQuantityChanged,
  });

  bool get selected => quantity > 0;

  bool get _hasRange => maxPrice > price;

  String get _priceLabel => _hasRange
      ? '+${price.toStringAsFixed(0)} - ${maxPrice.toStringAsFixed(0)} ج.م'
      : '+${price.toStringAsFixed(0)} ج.م';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => onChanged(!selected),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outline.withAlpha(60),
            width: selected ? 2 : 1,
          ),
          color: selected ? theme.colorScheme.primary.withAlpha(15) : null,
        ),
        child: Row(
          children: [
            Checkbox(
              value: selected,
              onChanged: onChanged,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                nameAr,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
            // Stepper, once chosen. Hidden until then so an unselected row
            // stays a single tap rather than a control to read.
            if (selected) ...[
              _StepButton(
                icon: Icons.remove,
                // At one, the minus removes the extra rather than going to
                // zero — a row that shows "0" is a decision left half-made.
                onTap: () => onQuantityChanged(quantity - 1),
              ),
              SizedBox(
                width: 26,
                child: Text(
                  '$quantity',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
              _StepButton(
                icon: Icons.add,
                onTap: () => onQuantityChanged(quantity + 1),
              ),
              const SizedBox(width: 8),
            ],
            // Price or range label
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _priceLabel,
                  style: TextStyle(
                    fontSize: _hasRange ? 12 : 13,
                    fontWeight: FontWeight.bold,
                    color:
                        selected ? theme.colorScheme.primary : Colors.grey[600],
                  ),
                ),
                if (_hasRange)
                  Text(
                    'حسب الفرع',
                    style: TextStyle(fontSize: 10, color: Colors.grey[400]),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


/// Small square +/- control for the extras stepper.
class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _StepButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: theme.colorScheme.primary.withAlpha(90)),
        ),
        child: Icon(icon, size: 16, color: theme.colorScheme.primary),
      ),
    );
  }
}
