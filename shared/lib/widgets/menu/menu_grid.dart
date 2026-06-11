import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/category_icons.dart';
import 'package:quickserve_shared/widgets/menu/product_modal.dart';

class MenuGrid extends StatefulWidget {
  final List<Category> categories;
  final List<Product> products;
  final bool isLoading;
  final bool showSearch;
  final int crossAxisCount;
  final double childAspectRatio;
  final double minCardWidth;
  final void Function(Product product)? onProductTap;
  final bool canOrder;
  final bool isShiftActive;

  const MenuGrid({
    super.key,
    required this.categories,
    required this.products,
    this.isLoading = false,
    this.showSearch = true,
    this.crossAxisCount = 4,
    this.childAspectRatio = 0.85,
    this.minCardWidth = 120,
    this.onProductTap,
    this.canOrder = true,
    this.isShiftActive = true,
  });

  @override
  State<MenuGrid> createState() => _MenuGridState();
}

class _MenuGridState extends State<MenuGrid> {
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
    if (!widget.canOrder) return;
    if (!widget.isShiftActive) {
      _showNoShiftSnackBar();
      return;
    }
    if (widget.onProductTap != null) {
      widget.onProductTap!(product);
      return;
    }
    if (product.type == ProductType.weight) {
      _showProductModal(product);
      return;
    }
    if (product.sizes.isEmpty) {
      // No sizes → add with base price
      final cart = context.read<CartProvider>();
      cart.addItem(product: product);
    } else if (product.sizes.length == 1) {
      // Exactly one size → add directly, no dialog needed
      final cart = context.read<CartProvider>();
      cart.addItem(product: product, size: product.sizes.first);
    } else {
      // Multiple sizes → show selection dialog
      _showSizeSelectionDialog(product);
    }
  }

  void _showNoShiftSnackBar() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('لا يمكن إضافة منتجات - يرجى بدء شيفت أولاً'),
        backgroundColor: Colors.orange,
        duration: Duration(seconds: 3),
      ),
    );
  }

  void _showProductModal(Product product) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ProductModal(product: product),
    );
  }

  Future<void> _showSizeSelectionDialog(Product product) async {
    final selectedSize = await showDialog<ProductSize>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(product.nameAr, textAlign: TextAlign.right),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: product.sizes.map((size) =>
                ListTile(
                  title: Text(size.nameAr),
                  trailing: Text(
                    '${size.price.toStringAsFixed(0)} ج.م',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(ctx).colorScheme.primary,
                    ),
                  ),
                  onTap: () => Navigator.pop(ctx, size),
                ),
              ).toList(),
            ),
          ),
        ),
      ),
    );
    if (selectedSize != null && mounted) {
      final cart = context.read<CartProvider>();
      cart.addItem(product: product, size: selectedSize);
    }
  }

  Category? get _selectedCategory {
    if (_searchQuery.isNotEmpty) return null;
    if (widget.categories.isEmpty) return null;
    if (_selectedCategoryIndex >= widget.categories.length) return null;
    return widget.categories[_selectedCategoryIndex];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final products = _filteredProducts;
    return Column(children: [
      if (widget.showSearch) _buildSearchBar(),
      if (_searchQuery.isEmpty && widget.categories.isNotEmpty)
        _buildCategoryTabs(),
      if (_selectedCategory != null &&
          _selectedCategory!.details != null &&
          _selectedCategory!.details!.isNotEmpty)
        _buildDetailsNotesBanner(_selectedCategory!),
      Expanded(child: _buildProductGrid(products)),
    ]);
  }

  Widget _buildDetailsNotesBanner(Category category) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.shade200),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: Colors.amber.shade700, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              category.details!,
              style: TextStyle(fontSize: 13, color: Colors.amber.shade900),
              textDirection: TextDirection.rtl,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'بحث...',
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
        ),
        onChanged: (v) => setState(() => _searchQuery = v),
      ),
    );
  }

  Widget _buildCategoryTabs() {
    return SizedBox(
      height: 50,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: widget.categories.length,
        itemBuilder: (context, index) {
          final category = widget.categories[index];
          final isSelected = _selectedCategoryIndex == index;
          final icon =
              CategoryIcons.getIconForCategory(category.nameAr, category.name);
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: Icon(icon, size: 16),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(category.nameAr),
                  if (category.details != null &&
                      category.details!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(Icons.info_outline,
                          size: 14, color: Colors.amber),
                    ),
                ],
              ),
              selected: isSelected,
              onSelected: (selected) => setState(() {
                _selectedCategoryIndex =
                    selected ? index : _selectedCategoryIndex;
                _searchQuery = '';
                _searchController.clear();
              }),
            ),
          );
        },
      ),
    );
  }

  Widget _buildProductGrid(List<Product> products) {
    if (products.isEmpty) {
      if (widget.categories.isEmpty) {
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.restaurant_menu, size: 64, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text('لا توجد أصناف',
                style: TextStyle(color: Colors.grey[500], fontSize: 18)),
          ]),
        );
      }
      return Center(
        child: Text(
          _searchQuery.isNotEmpty ? 'لا توجد نتائج' : 'اختر قسم',
          style: TextStyle(color: Colors.grey[400]),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 140,
        childAspectRatio: 0.95,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: products.length,
      itemBuilder: (context, index) =>
          _buildProductCard(context, products[index]),
    );
  }

  Widget _buildProductCard(BuildContext context, Product product) {
    final categoryIcon = CategoryIcons.getIconForCategory(
      product.category?.nameAr ?? '',
      product.category?.name ?? '',
    );
    final iconColor = CategoryIcons.getIconColor(
      product.category?.nameAr ?? '',
      product.category?.name ?? '',
    );

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: widget.canOrder ? () => _onProductTap(product) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(categoryIcon, size: 28, color: iconColor),
              const SizedBox(height: 6),
              Text(
                product.nameAr,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${product.displayPrice.toStringAsFixed(0)} ج.م',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
