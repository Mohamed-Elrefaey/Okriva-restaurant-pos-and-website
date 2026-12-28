import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/utils/category_icons.dart';

class EditOrderDialog extends StatefulWidget {
  final Order order;
  const EditOrderDialog({super.key, required this.order});

  @override
  State<EditOrderDialog> createState() => _EditOrderDialogState();
}

class _EditOrderDialogState extends State<EditOrderDialog> {
  late TextEditingController _nameController;
  late TextEditingController _phoneController;
  late TextEditingController _addressController;
  late List<Map<String, dynamic>> _editableItems;
  List<Product> _allProducts = [];
  List<Category> _allCategories = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.order.customerName ?? '',
    );
    _phoneController = TextEditingController(text: widget.order.customerPhone);
    _addressController = TextEditingController(
      text: widget.order.deliveryAddress ?? '',
    );
    _editableItems = widget.order.items
        .map(
          (item) => {
            'id': item.id,
            'productId': item.productId,
            'productName': item.productName,
            'sizeId': item.sizeId,
            'sizeName': item.sizeName,
            'sizePrice': item.sizePrice,
            'quantity': item.quantity,
            'unitPrice': item.unitPrice,
            'totalPrice': item.totalPrice,
            'notes': item.notes ?? '',
            'extras': item.extras
                .map(
                  (e) => {
                    'extraId': e.extraId,
                    'extraName': e.extraName,
                    'quantity': e.quantity,
                    'unitPrice': e.unitPrice,
                    'totalPrice': e.totalPrice,
                  },
                )
                .toList(),
          },
        )
        .toList();
    _loadData();
  }

  Future<void> _loadData() async {
    final provider = context.read<ProductsProvider>();
    if (provider.products.isEmpty) {
      await provider.loadData();
    }
    if (mounted) {
      setState(() {
        _allProducts = provider.products;
        _allCategories = provider.categories;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _saveChanges() async {
    setState(() => _isLoading = true);
    try {
      final subtotal = _editableItems.fold<double>(
        0,
        (s, i) => s + (i['totalPrice'] as double),
      );
      final total = subtotal + widget.order.deliveryFee;

      final updated = await context
          .read<OrdersProvider>()
          .updateOrder(widget.order.id, {
            'customerName': _nameController.text.trim(),
            'customerPhone': _phoneController.text.trim(),
            if (widget.order.type == 'DELIVERY')
              'deliveryAddress': _addressController.text.trim(),
            'items': _editableItems,
            'subtotal': subtotal,
            'total': total,
            'deliveryFee': widget.order.deliveryFee,
          });

      if (!mounted) return;
      if (updated == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل حفظ الطلب'),
            backgroundColor: Colors.red,
          ),
        );
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _addProduct() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => AddProductToOrderSheet(
        products: _allProducts,
        categories: _allCategories,
        onAdd:
            (
              Product product,
              ProductSize? size,
              int quantity,
              String notes,
              List<GlobalExtra> extras,
            ) {
              setState(() {
                final unitPrice = size?.price ?? product.displayPrice;
                _editableItems.add({
                  'productId': product.id,
                  'productName': product.nameAr,
                  'sizeId': size?.id,
                  'sizeName': size?.nameAr,
                  'sizePrice': unitPrice,
                  'quantity': quantity,
                  'unitPrice': unitPrice,
                  'totalPrice': unitPrice * quantity,
                  'notes': notes,
                  'extras': extras
                      .map(
                        (GlobalExtra e) => ({
                          'extraId': e.id,
                          'extraName': e.nameAr,
                          'quantity': 1,
                          'unitPrice': e.price,
                          'totalPrice': e.price,
                        }),
                      )
                      .toList(),
                });
              });
              Navigator.pop(ctx);
            },
      ),
    );
  }

  void _removeItem(int index) {
    setState(() => _editableItems.removeAt(index));
  }

  void _updateQuantity(int index, int newQuantity) {
    if (newQuantity <= 0) {
      _removeItem(index);
      return;
    }
    setState(() {
      _editableItems[index]['quantity'] = newQuantity;
      _editableItems[index]['totalPrice'] =
          (_editableItems[index]['unitPrice'] as double) * newQuantity;
    });
  }

  double get _calculateTotal {
    double itemsTotal = 0;
    for (final item in _editableItems) {
      itemsTotal += (item['totalPrice'] as double);
    }
    return itemsTotal + widget.order.deliveryFee;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        width: 700,
        height: 650,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'تعديل الطلب ${widget.order.displayOrderNumber}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context, false),
                ),
              ],
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'اسم العميل',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _phoneController,
                      decoration: const InputDecoration(
                        labelText: 'رقم الهاتف',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.phone,
                    ),
                    if (widget.order.type == 'DELIVERY') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _addressController,
                        decoration: const InputDecoration(
                          labelText: 'عنوان التوصيل',
                          border: OutlineInputBorder(),
                        ),
                        maxLines: 2,
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Text(
                          'المنتجات',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: _addProduct,
                          icon: const Icon(Icons.add),
                          label: const Text('إضافة من المنيو'),
                        ),
                      ],
                    ),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _editableItems.length,
                      itemBuilder: (context, index) {
                        final item = _editableItems[index];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item['productName'],
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                          if (item['sizeName'] != null)
                                            Text(
                                              item['sizeName'],
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.grey,
                                              ),
                                            ),
                                          Text(
                                            '${(item['unitPrice'] as double).toStringAsFixed(0)} ج.م × ${item['quantity']}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                          ),
                                          onPressed: () => _updateQuantity(
                                            index,
                                            item['quantity'] - 1,
                                          ),
                                          iconSize: 20,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        Text(
                                          '${item['quantity']}',
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.add_circle_outline,
                                          ),
                                          onPressed: () => _updateQuantity(
                                            index,
                                            item['quantity'] + 1,
                                          ),
                                          iconSize: 20,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: Colors.red,
                                          ),
                                          onPressed: () => _removeItem(index),
                                          iconSize: 20,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                TextFormField(
                                  initialValue: item['notes'] as String? ?? '',
                                  decoration: const InputDecoration(
                                    hintText: 'ملاحظة...',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                  ),
                                  onChanged: (v) {
                                    item['notes'] = v;
                                  },
                                ),
                                if ((item['extras'] as List).isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 2,
                                      children: (item['extras'] as List)
                                          .map<Widget>((extra) {
                                            return Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: Colors.orange.withAlpha(
                                                  26,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '+ ${extra['extraName']} (${(extra['totalPrice'] as double).toStringAsFixed(0)} ج.م)',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.orange,
                                                ),
                                              ),
                                            );
                                          })
                                          .toList(),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.green.withAlpha(13),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Text(
                            'الإجمالي:',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          Text(
                            '${_calculateTotal.toStringAsFixed(0)} ج.م',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Colors.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('إلغاء'),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _isLoading ? null : _saveChanges,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('حفظ التغييرات'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Menu-style product picker ─────────────────────────────────

class AddProductToOrderSheet extends StatefulWidget {
  final List<Product> products;
  final List<Category> categories;
  final void Function(
    Product product,
    ProductSize? size,
    int quantity,
    String notes,
    List<GlobalExtra> extras,
  )
  onAdd;

  const AddProductToOrderSheet({
    super.key,
    required this.products,
    required this.categories,
    required this.onAdd,
  });

  @override
  State<AddProductToOrderSheet> createState() => _AddProductToOrderSheetState();
}

class _AddProductToOrderSheetState extends State<AddProductToOrderSheet> {
  final TextEditingController _searchController = TextEditingController();
  int _selectedCategoryIndex = 0;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Product> get _filteredProducts {
    if (_searchQuery.isNotEmpty) {
      return widget.products
          .where((p) => p.nameAr.contains(_searchQuery))
          .toList();
    }
    if (widget.categories.isEmpty) return widget.products;
    final selectedCat = _selectedCategoryIndex < widget.categories.length
        ? widget.categories[_selectedCategoryIndex]
        : null;
    if (selectedCat == null) return widget.products;
    return widget.products
        .where((p) => p.categoryId == selectedCat.id)
        .toList();
  }

  void _onProductTap(Product product) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _ProductConfigSheet(
        product: product,
        onConfirm: (size, quantity, notes, extras) {
          widget.onAdd(product, size, quantity, notes, extras);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final products = _filteredProducts;
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'اختر منتج',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'بحث عن منتج...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          setState(() {
                            _searchQuery = '';
                            _searchController.clear();
                          });
                        },
                      )
                    : null,
                filled: true,
                fillColor: Theme.of(context).scaffoldBackgroundColor,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
          if (_searchQuery.isEmpty && widget.categories.isNotEmpty)
            SizedBox(
              height: 50,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                itemCount: widget.categories.length,
                itemBuilder: (context, index) {
                  final category = widget.categories[index];
                  final isSelected = _selectedCategoryIndex == index;
                  final icon = CategoryIcons.getIconForCategory(
                    category.nameAr,
                    category.name,
                  );
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: Icon(icon, size: 16),
                      label: Text(category.nameAr),
                      selected: isSelected,
                      onSelected: (selected) => setState(() {
                        _selectedCategoryIndex = selected
                            ? index
                            : _selectedCategoryIndex;
                        _searchQuery = '';
                        _searchController.clear();
                      }),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: products.isEmpty
                ? Center(
                    child: Text(
                      _searchQuery.isNotEmpty ? 'لا توجد نتائج' : 'اختر قسم',
                      style: TextStyle(color: Colors.grey[400]),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          childAspectRatio: 0.85,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                    itemCount: products.length,
                    itemBuilder: (context, index) =>
                        _buildProductCard(products[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductCard(Product product) {
    final categoryIcon = CategoryIcons.getIconForCategory(
      product.category?.nameAr ?? '',
      product.category?.name ?? '',
    );
    final iconColor = CategoryIcons.getIconColor(
      product.category?.nameAr ?? '',
      product.category?.name ?? '',
    );

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _onProductTap(product),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(categoryIcon, size: 36, color: iconColor),
              const SizedBox(height: 8),
              Text(
                product.nameAr,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${product.displayPrice.toStringAsFixed(0)} ج.م',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Product config (size, qty, notes, extras) ─────────────────

class _ProductConfigSheet extends StatefulWidget {
  final Product product;
  final void Function(
    ProductSize? size,
    int quantity,
    String notes,
    List<GlobalExtra> extras,
  )
  onConfirm;

  const _ProductConfigSheet({required this.product, required this.onConfirm});

  @override
  State<_ProductConfigSheet> createState() => _ProductConfigSheetState();
}

class _ProductConfigSheetState extends State<_ProductConfigSheet> {
  ProductSize? _selectedSize;
  int _quantity = 1;
  final TextEditingController _notesController = TextEditingController();
  final List<GlobalExtra> _selectedExtras = [];

  @override
  void initState() {
    super.initState();
    _selectedSize = widget.product.sizes.isNotEmpty
        ? widget.product.sizes.first
        : null;
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  double get _unitPrice => _selectedSize?.price ?? widget.product.displayPrice;
  double get _totalPrice =>
      (_unitPrice * _quantity) +
      _selectedExtras.fold(0, (sum, e) => sum + e.price);

  @override
  Widget build(BuildContext context) {
    final hasMultipleSizes = widget.product.sizes.length > 1;
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.product.nameAr,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (hasMultipleSizes) ...[
              const Text(
                'المقاس',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Row(
                children: widget.product.sizes.map((size) {
                  final isSelected = _selectedSize?.id == size.id;
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: ChoiceChip(
                      label: Text(
                        '${size.nameAr} (${size.price.toStringAsFixed(0)} ج.م)',
                      ),
                      selected: isSelected,
                      onSelected: (v) {
                        if (v) setState(() => _selectedSize = size);
                      },
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],
            const Text('الكمية', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () {
                    if (_quantity > 1) setState(() => _quantity--);
                  },
                ),
                Text(
                  '$_quantity',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: () => setState(() => _quantity++),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notesController,
              decoration: const InputDecoration(
                hintText: 'ملاحظة للمنتج (اختياري)',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.notes, size: 20),
              ),
              maxLines: 2,
            ),
            if (widget.product.extras.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text(
                'الإضافات',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...widget.product.extras.map((extra) {
                final isSelected = _selectedExtras.contains(extra);
                return CheckboxListTile(
                  title: Text(
                    '${extra.nameAr} (+${extra.price.toStringAsFixed(0)} ج.م)',
                  ),
                  value: isSelected,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.trailing,
                  onChanged: (v) {
                    setState(() {
                      if (v == true) {
                        _selectedExtras.add(extra);
                      } else {
                        _selectedExtras.remove(extra);
                      }
                    });
                  },
                );
              }),
            ],
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green.withAlpha(13),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Text(
                    'الإجمالي:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  Text(
                    '${_totalPrice.toStringAsFixed(0)} ج.م',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                      color: Colors.green,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                widget.onConfirm(
                  _selectedSize,
                  _quantity,
                  _notesController.text.trim(),
                  _selectedExtras,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text(
                'إضافة إلى الطلب',
                style: TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
