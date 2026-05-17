import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';

class ProductModal extends StatefulWidget {
  final Product product;
  const ProductModal({super.key, required this.product});

  @override
  State<ProductModal> createState() => _ProductModalState();
}

class _ProductModalState extends State<ProductModal> {
  ProductSize? _selectedSize;
  List<ExtraSelection> _selectedExtras = [];
  int _quantity = 1;
  double _weightGrams = 0;
  final TextEditingController _weightController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.product.sizes.isNotEmpty) {
      _selectedSize = widget.product.sizes.first;
    }
  }

  @override
  void dispose() {
    _weightController.dispose();
    super.dispose();
  }

  bool get _isWeightBased => widget.product.type == ProductType.weight;

  double get _basePrice {
    if (_isWeightBased && _weightGrams > 0) {
      final pricePerKg = widget.product.displayPrice;
      return (pricePerKg / 1000) * _weightGrams;
    }
    return _selectedSize?.price ?? widget.product.displayPrice;
  }

  double get _extrasTotal {
    return _selectedExtras.fold(0, (sum, e) => sum + e.unitPrice);
  }

  double get _totalPrice {
    return (_basePrice + _extrasTotal) * _quantity;
  }

  bool get _canAdd {
    if (_isWeightBased && _weightGrams <= 0) return false;
    if (!_isWeightBased &&
        widget.product.sizes.length > 1 &&
        _selectedSize == null) return false;
    return true;
  }

  void _addToCart() {
    if (!_canAdd) return;
    final cart = context.read<CartProvider>();
    cart.addItem(
      product: widget.product,
      size: _selectedSize,
      extras: _selectedExtras.isEmpty ? null : _selectedExtras,
      quantity: _isWeightBased ? 1 : _quantity,
      weightGrams: _isWeightBased ? _weightGrams : null,
    );
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(
      content: Text('تم إضافة ${widget.product.nameAr}'),
      duration: const Duration(seconds: 1),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: _isWeightBased ? 0.7 : 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) {
          return SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.all(20),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                        child: Text(product.nameAr,
                            style: Theme.of(context).textTheme.titleLarge)),
                    if (product.name.isNotEmpty &&
                        product.name != product.nameAr)
                      Text(product.name,
                          style:
                              TextStyle(fontSize: 12, color: Colors.grey[500])),
                    IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context)),
                  ]),
                  if (product.descriptionAr != null) ...[
                    const SizedBox(height: 8),
                    Text(product.descriptionAr!,
                        style:
                            TextStyle(fontSize: 12, color: Colors.grey[600])),
                  ],
                  const SizedBox(height: 16),
                  if (_isWeightBased) ...[
                    TextFormField(
                      controller: _weightController,
                      decoration: InputDecoration(
                        labelText: 'الوزن (بالجرام)',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.monitor_weight),
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (v) {
                        setState(() {
                          _weightGrams = double.tryParse(v) ?? 0;
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Text('السعر: ',
                          style:
                              TextStyle(fontSize: 12, color: Colors.grey[600])),
                      Text(
                          '${product.displayPrice.toStringAsFixed(0)} ج.م / كيلو',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 12)),
                      const Spacer(),
                      Text('السعر الحالي: ',
                          style:
                              TextStyle(fontSize: 12, color: Colors.grey[600])),
                      Text('${_basePrice.toStringAsFixed(0)} ج.م',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 12)),
                    ]),
                    const SizedBox(height: 16),
                  ],
                  if (!_isWeightBased && product.sizes.length > 1) ...[
                    const Text('المقاس',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: product.sizes.map((size) {
                          return ChoiceChip(
                            label: Text(
                                '${size.nameAr} - ${size.price.toStringAsFixed(0)} ج.م'),
                            selected: _selectedSize?.id == size.id,
                            onSelected: (selected) =>
                                setState(() => _selectedSize = size),
                          );
                        }).toList()),
                    const SizedBox(height: 16),
                  ],
                  if (product.extras.isNotEmpty) ...[
                    const Text('الإضافات',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: product.extras.map((extra) {
                          final isSelected =
                              _selectedExtras.any((e) => e.extraId == extra.id);
                          return FilterChip(
                            label: Text(
                                '${extra.nameAr} +${extra.price.toStringAsFixed(0)} ج.م'),
                            selected: isSelected,
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedExtras.add(ExtraSelection(
                                    extraId: extra.id,
                                    extraName: extra.nameAr,
                                    unitPrice: extra.price,
                                    totalPrice: extra.price,
                                  ));
                                } else {
                                  _selectedExtras.removeWhere(
                                      (e) => e.extraId == extra.id);
                                }
                              });
                            },
                          );
                        }).toList()),
                    const SizedBox(height: 16),
                  ],
                  Row(children: [
                    const Text('الكمية',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Spacer(),
                    IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: _quantity > 1
                            ? () => setState(() => _quantity--)
                            : null),
                    Text('$_quantity',
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    IconButton(
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: () => setState(() => _quantity++)),
                  ]),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration:
                        BoxDecoration(borderRadius: BorderRadius.circular(12)),
                    child: Column(children: [
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('سعر الوحدة:',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey[600])),
                            Text('${_basePrice.toStringAsFixed(0)} ج.م',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey[600])),
                          ]),
                      if (_extrasTotal > 0)
                        Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('الإضافات:',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey[600])),
                              Text('+${_extrasTotal.toStringAsFixed(0)} ج.م',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey[600])),
                            ]),
                      if (_quantity > 1)
                        Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('الكمية:',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey[600])),
                              Text('x$_quantity',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey[600])),
                            ]),
                      const Divider(height: 12),
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('الإجمالي',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                )),
                            Text('${_totalPrice.toStringAsFixed(0)} ج.م',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 20,
                                    color: Colors.green)),
                          ]),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _canAdd ? _addToCart : null,
                      icon: const Icon(Icons.add_shopping_cart),
                      label: const Text('إضافة إلى السلة'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                ]),
          );
        },
      ),
    );
  }
}
