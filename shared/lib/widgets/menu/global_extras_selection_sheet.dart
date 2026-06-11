import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';

/// A bottom sheet that lets the user pick global extras to add to a cart item.
///
/// Unlike [ExtrasSelectionSheet], this sheet works with a flat [List<GlobalExtra>]
/// instead of a [DisplayProduct], so it can be used for ANY cart item regardless
/// of whether the product was loaded from the product catalog.
///
/// Returns the updated [List<ExtraSelection>] (may be empty), or null if the
/// sheet was dismissed without confirming.
class GlobalExtrasSelectionSheet extends StatefulWidget {
  final String productName;
  final List<GlobalExtra> allExtras;
  final List<ExtraSelection> initialSelected;
  final double basePrice;

  const GlobalExtrasSelectionSheet({
    super.key,
    required this.productName,
    required this.allExtras,
    required this.initialSelected,
    this.basePrice = 0,
  });

  static Future<List<ExtraSelection>?> show(
    BuildContext context, {
    required String productName,
    required List<GlobalExtra> allExtras,
    required List<ExtraSelection> initialSelected,
    double basePrice = 0,
  }) {
    return showModalBottomSheet<List<ExtraSelection>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => GlobalExtrasSelectionSheet(
        productName: productName,
        allExtras: allExtras,
        initialSelected: initialSelected,
        basePrice: basePrice,
      ),
    );
  }

  @override
  State<GlobalExtrasSelectionSheet> createState() =>
      _GlobalExtrasSelectionSheetState();
}

class _GlobalExtrasSelectionSheetState
    extends State<GlobalExtrasSelectionSheet> {
  late final Set<String> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = widget.initialSelected.map((e) => e.extraId).toSet();
  }

  List<ExtraSelection> get _result => widget.allExtras
      .where((e) => e.isActive && _selectedIds.contains(e.id))
      .map((e) => ExtraSelection(
            extraId: e.id,
            extraName: e.nameAr.isNotEmpty ? e.nameAr : e.name,
            unitPrice: e.price,
            totalPrice: e.price,
          ))
      .toList();

  double get _extrasTotal => widget.allExtras
      .where((e) => e.isActive && _selectedIds.contains(e.id))
      .fold(0.0, (sum, e) => sum + e.price);

  double get _totalPrice => widget.basePrice + _extrasTotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = widget.allExtras.where((e) => e.isActive).toList();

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
                'إضافات — ${widget.productName}',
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
              const SizedBox(height: 4),
              if (widget.basePrice > 0)
                Chip(
                  label: Text(
                    'السعر الأساسي: ${widget.basePrice.toStringAsFixed(0)} ج.م',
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

        // ── Extras list ──────────────────────────────────────────────────────
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.45,
          ),
          child: active.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'لا توجد إضافات متاحة',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: active.length,
                  itemBuilder: (_, i) {
                    final extra = active[i];
                    final selected = _selectedIds.contains(extra.id);
                    return _GlobalExtraItem(
                      nameAr: extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
                      price: extra.price,
                      selected: selected,
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _selectedIds.add(extra.id);
                        } else {
                          _selectedIds.remove(extra.id);
                        }
                      }),
                    );
                  },
                ),
        ),

        // ── Footer: total + confirm ──────────────────────────────────────────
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
                  Text('إجمالي الإضافات',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      '+${_extrasTotal.toStringAsFixed(0)} ج.م',
                      key: ValueKey(_extrasTotal),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
              if (_selectedIds.isNotEmpty && widget.basePrice > 0) ...[
                const SizedBox(height: 4),
                Text(
                  'الإجمالي: ${_totalPrice.toStringAsFixed(0)} ج.م',
                  style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                ),
              ],
              const SizedBox(height: 14),

              // Confirm button
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, _result),
                icon: const Icon(Icons.check),
                label: Text(
                  _selectedIds.isEmpty
                      ? 'تأكيد (بدون إضافات)'
                      : 'تأكيد الإضافات  •  +${_extrasTotal.toStringAsFixed(0)} ج.م',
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

// ── Single extra row ──────────────────────────────────────────────────────────

class _GlobalExtraItem extends StatelessWidget {
  final String nameAr;
  final double price;
  final bool selected;
  final ValueChanged<bool?> onChanged;

  const _GlobalExtraItem({
    required this.nameAr,
    required this.price,
    required this.selected,
    required this.onChanged,
  });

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
                  fontWeight:
                      selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
            Text(
              '+${price.toStringAsFixed(0)} ج.م',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: selected ? theme.colorScheme.primary : Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
