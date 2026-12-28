import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/widgets/menu/extras_selection_sheet.dart';
import 'package:quickserve_shared/widgets/menu/global_extras_selection_sheet.dart';
import 'package:quickserve_shared/widgets/menu/size_selection_dialog.dart';
import 'package:quickserve_shared/widgets/menu/weight_selection_dialog.dart';

class CartItemRow extends StatefulWidget {
  final CartItem item;
  final int index;
  final bool compact;
  final DisplayProduct? displayProduct;

  /// Global extras available for this item. When non-empty, an "إضافة" button
  /// is always shown even when [displayProduct] is null or has no extras.
  final List<GlobalExtra> globalExtras;

  const CartItemRow({
    super.key,
    required this.item,
    required this.index,
    this.compact = false,
    this.displayProduct,
    this.globalExtras = const [],
  });

  @override
  State<CartItemRow> createState() => _CartItemRowState();
}

class _CartItemRowState extends State<CartItemRow> {
  bool _notesExpanded = false;
  late TextEditingController _notesController;

  @override
  void initState() {
    super.initState();
    _notesController = TextEditingController(text: widget.item.notes ?? '');
  }

  @override
  void didUpdateWidget(CartItemRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.localId != widget.item.localId) {
      _notesController.text = widget.item.notes ?? '';
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return _buildCompact(context);
    }
    return _buildFull(context);
  }

  Widget _buildCompact(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.item.productName,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                _buildVariationInfo(context),
                _buildExtrasButton(context),
              ],
            ),
          ),
          Consumer<CartProvider>(
            builder: (context, cart, _) => Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  onPressed: () => cart.updateQuantity(
                      widget.index, widget.item.quantity - 1),
                ),
                Text('${widget.item.quantity}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: () => cart.updateQuantity(
                      widget.index, widget.item.quantity + 1),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 80,
            child: Text(
                '${(widget.item.unitPrice * widget.item.quantity).toStringAsFixed(0)} ج.م',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.green)),
          ),
          Consumer<CartProvider>(
            builder: (context, cart, _) => IconButton(
              icon:
                  const Icon(Icons.delete_outline, size: 18, color: Colors.red),
              onPressed: () => cart.removeItem(widget.index),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVariationInfo(BuildContext context) {
    final item = widget.item;
    final children = <Widget>[];
    if (item.sizeNameAr != null) {
      children.add(Text(item.sizeNameAr!,
          style: TextStyle(color: Colors.grey[600], fontSize: 12)));
    }
    if (item.weightGrams != null && item.weightGrams! > 0) {
      children.add(Text('الوزن: ${item.weightGrams!.toStringAsFixed(0)} جرام',
          style: TextStyle(color: Colors.purple[600], fontSize: 12)));
    }
    if (item.extras.isNotEmpty) {
      for (final e in item.extras) {
        children.add(Text(
          '+ ${e.extraName}'
          '${e.quantity > 1 ? ' ×${e.quantity}' : ''}'
          ' (${e.totalPrice.toStringAsFixed(0)} ج.م)',
          style: TextStyle(fontSize: 11, color: Colors.orange[700]),
        ));
      }
    }
    if (item.notes != null && item.notes!.isNotEmpty) {
      children.add(Text(item.notes!,
          style: TextStyle(color: Colors.grey[500], fontSize: 11)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _buildFull(BuildContext context) {
    final item = widget.item;
    final prod = widget.displayProduct;
    final isWeight = prod?.isWeightProduct ??
        (item.weightGrams != null && item.weightGrams! > 0);
    final hasSizes = prod?.isSizedProduct ?? (item.sizeId != null);
    final canEditSize = prod != null && hasSizes;
    final canEditWeight = prod != null && isWeight;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: name + quantity + price + delete
            Consumer<CartProvider>(
              builder: (context, cart, _) => Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.productName,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        _buildVariationLabels(context),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (isWeight)
                    const SizedBox(
                      width: 60,
                      child: Text('1',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Colors.purple)),
                    )
                  else
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      _qtyButton(
                          Icons.remove,
                          () => cart.updateQuantity(
                              widget.index, item.quantity - 1)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text('${item.quantity}',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                      _qtyButton(
                          Icons.add,
                          () => cart.updateQuantity(
                              widget.index, item.quantity + 1)),
                    ]),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 50,
                    child: Text('${item.unitPrice.toStringAsFixed(0)} ج.م',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(color: Colors.grey[700], fontSize: 11)),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 60,
                    child: Text('${item.totalPrice.toStringAsFixed(0)} ج.م',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.blue,
                            fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.delete_outline,
                        color: Colors.red, size: 18),
                    onPressed: () => cart.removeItem(widget.index),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 28, minHeight: 28),
                    tooltip: 'حذف',
                  ),
                ],
              ),
            ),
            // Row 2: variation edit buttons
            if (canEditSize || canEditWeight)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  children: [
                    if (canEditSize)
                      _editChip(context, 'تغيير المقاس', Icons.straighten,
                          () => _editSize(context)),
                    if (canEditWeight)
                      _editChip(context, 'تغيير الوزن', Icons.monitor_weight,
                          () => _editWeight(context)),
                  ],
                ),
              ),
            // Row 2.5: inline extras list with individual remove buttons
            _buildExtrasInline(context),
            // Row 3: expandable notes + extras button
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () =>
                          setState(() => _notesExpanded = !_notesExpanded),
                      borderRadius: BorderRadius.circular(4),
                      child: Row(
                        children: [
                          Icon(
                            _notesExpanded ? Icons.expand_less : Icons.notes,
                            size: 14,
                            color: Colors.grey[500],
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _notesExpanded
                                ? 'إخفاء الملاحظات'
                                : 'ملاحظات على المنتج',
                            style: TextStyle(
                                fontSize: 11, color: Colors.grey[500]),
                          ),
                          if (item.notes != null && item.notes!.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(right: 4),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: Colors.orange.withAlpha(30),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text('ملاحظة موجودة',
                                  style: TextStyle(
                                      fontSize: 9, color: Colors.orange[700])),
                            ),
                        ],
                      ),
                    ),
                  ),
                  _buildExtrasButton(context),
                ],
              ),
            ),
            if (_notesExpanded) _buildNotesField(context),
          ],
        ),
      ),
    );
  }

  Widget _buildVariationLabels(BuildContext context) {
    final item = widget.item;
    final chips = <Widget>[];
    if (item.sizeNameAr != null) {
      chips.add(Text(item.sizeNameAr!,
          style: TextStyle(color: Colors.grey[600], fontSize: 10)));
    }
    if (item.weightGrams != null && item.weightGrams! > 0) {
      chips.add(Text('الوزن: ${item.weightGrams!.toStringAsFixed(0)} جرام',
          style: TextStyle(color: Colors.purple[600], fontSize: 10)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: chips,
    );
  }

  Widget _buildExtrasInline(BuildContext context) {
    final item = widget.item;
    if (item.extras.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(height: 8, thickness: 1, color: Colors.orange.withAlpha(30)),
        ...item.extras.map((extra) => Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  InkWell(
                    onTap: () => _removeExtra(context, extra),
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(Icons.close,
                          size: 13, color: Colors.orange[700]),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${extra.extraName}'
                      '${extra.quantity > 1 ? ' ×${extra.quantity}' : ''}',
                      style: TextStyle(fontSize: 11, color: Colors.orange[800]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    // Line total, not unit price: two helpings must not read as one.
                    '+${extra.totalPrice.toStringAsFixed(0)} ج.م',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.orange[700],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            )),
      ],
    );
  }

  void _removeExtra(BuildContext context, ExtraSelection extra) {
    final cart = context.read<CartProvider>();
    final newExtras =
        widget.item.extras.where((e) => e.extraId != extra.extraId).toList();
    final extrasTotal = newExtras.fold<double>(0, (s, e) => s + e.totalPrice);
    final newUnitPrice = widget.item.sizePrice + extrasTotal;
    final newTotalPrice = newUnitPrice * widget.item.quantity;
    cart.replaceItem(
      widget.index,
      widget.item.copyWith(
        extras: newExtras,
        unitPrice: newUnitPrice,
        totalPrice: newTotalPrice,
      ),
    );
  }

  Widget _buildExtrasButton(BuildContext context) {
    final prod = widget.displayProduct;
    final hasProductExtras = prod != null && prod.extras.any((e) => e.isActive);
    final hasGlobalExtras = widget.globalExtras.any((e) => e.isActive);

    // Show button when there are product-specific extras OR global extras.
    if (!hasProductExtras && !hasGlobalExtras) return const SizedBox.shrink();

    final hasSelected = widget.item.extras.isNotEmpty;
    return InkWell(
      onTap: () {
        if (hasGlobalExtras && !hasProductExtras) {
          _editGlobalExtras(context);
        } else {
          _editExtras(context);
        }
      },
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasSelected ? Icons.edit_note : Icons.add_circle_outline,
              size: 14,
              color: Colors.orange[700],
            ),
            const SizedBox(width: 4),
            Text(
              hasSelected ? 'إضافات (${widget.item.extras.length})' : 'إضافة +',
              style: TextStyle(
                fontSize: 11,
                color: Colors.orange[700],
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editChip(
      BuildContext context, String label, IconData icon, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, size: 14),
      label: Text(label, style: const TextStyle(fontSize: 10)),
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }

  Widget _buildNotesField(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Consumer<CartProvider>(
        builder: (context, cart, _) => TextField(
          controller: _notesController,
          maxLength: 200,
          maxLines: 2,
          decoration: InputDecoration(
            hintText: 'مثال: من غير بصل، صوص جانب، إلخ',
            isDense: true,
            counterText: '',
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          onChanged: (v) {
            cart.updateItemNotes(widget.index, v);
          },
        ),
      ),
    );
  }

  Future<void> _editSize(BuildContext context) async {
    final prod = widget.displayProduct;
    if (prod == null) return;
    final currentSize =
        prod.sizes.where((s) => s.id == widget.item.sizeId).isNotEmpty
            ? prod.sizes.firstWhere((s) => s.id == widget.item.sizeId)
            : null;
    final result =
        await SizeSelectionDialog.show(context, prod, initialSize: currentSize);
    if (result == null || !context.mounted) return;
    final cart = context.read<CartProvider>();
    final extrasTotal =
        widget.item.extras.fold<double>(0, (s, e) => s + e.totalPrice);
    final newUnitPrice = result.price + extrasTotal;
    final newTotalPrice = newUnitPrice * widget.item.quantity;
    cart.replaceItem(
      widget.index,
      widget.item.copyWith(
        sizeId: result.id,
        sizeName: result.name,
        sizeNameAr: result.nameAr,
        sizePrice: result.price,
        unitPrice: newUnitPrice,
        totalPrice: newTotalPrice,
      ),
    );
  }

  Future<void> _editWeight(BuildContext context) async {
    final prod = widget.displayProduct;
    if (prod == null) return;
    final currentWeight = widget.item.weightGrams;
    final result = await WeightSelectionDialog.show(context, prod,
        initialWeightGrams: currentWeight);
    if (result == null || !context.mounted) return;
    final cart = context.read<CartProvider>();
    cart.replaceItem(
      widget.index,
      widget.item.copyWith(
        weightGrams: result.grams,
        unitPrice: result.price,
        totalPrice: result.price,
        quantity: 1,
      ),
    );
  }

  Future<void> _editExtras(BuildContext context) async {
    final prod = widget.displayProduct;
    if (prod == null) return;
    final currentIds = widget.item.extras.map((e) => e.extraId).toSet();
    // Counts travel with the ids, otherwise editing a line silently reset every
    // extra on it back to a single helping.
    final currentQuantities = {
      for (final e in widget.item.extras) e.extraId: e.quantity,
    };
    final result = await ExtrasSelectionSheet.show(
      context,
      prod,
      initialSelectedIds: currentIds,
      initialQuantities: currentQuantities,
    );
    if (result == null || !context.mounted) return;
    final cart = context.read<CartProvider>();
    final extrasTotal = result.fold<double>(0, (s, e) => s + e.totalPrice);
    final newUnitPrice = widget.item.sizePrice + extrasTotal;
    final newTotalPrice = newUnitPrice * widget.item.quantity;
    cart.replaceItem(
      widget.index,
      widget.item.copyWith(
        extras: result,
        unitPrice: newUnitPrice,
        totalPrice: newTotalPrice,
      ),
    );
  }

  Future<void> _editGlobalExtras(BuildContext context) async {
    final result = await GlobalExtrasSelectionSheet.show(
      context,
      productName: widget.item.productNameAr ?? widget.item.productName,
      allExtras: widget.globalExtras,
      initialSelected: widget.item.extras,
      basePrice: widget.item.sizePrice,
    );
    if (result == null || !context.mounted) return;
    final cart = context.read<CartProvider>();
    final extrasTotal = result.fold<double>(0, (s, e) => s + e.totalPrice);
    final newUnitPrice = widget.item.sizePrice + extrasTotal;
    final newTotalPrice = newUnitPrice * widget.item.quantity;
    cart.replaceItem(
      widget.index,
      widget.item.copyWith(
        extras: result,
        unitPrice: newUnitPrice,
        totalPrice: newTotalPrice,
      ),
    );
  }

  Widget _qtyButton(IconData icon, VoidCallback onPressed) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onPressed,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          child: Icon(icon,
              size: 16, color: Theme.of(context).colorScheme.onSurface),
        ),
      ),
    );
  }
}
