import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/category_icons.dart';
import 'package:quickserve_shared/widgets/menu/product_modal.dart';

class CategoryProductDialog extends StatefulWidget {
  final List<Category> categories;
  final List<Product> products;
  final void Function(Product product)? onProductSelected;

  const CategoryProductDialog({
    super.key,
    required this.categories,
    required this.products,
    this.onProductSelected,
  });

  @override
  State<CategoryProductDialog> createState() => _CategoryProductDialogState();
}

class _CategoryProductDialogState extends State<CategoryProductDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final Set<int> _expandedCategories = {};

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < widget.categories.length; i++) {
      _expandedCategories.add(i);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Product> _productsForCategory(Category cat) {
    return widget.products.where((p) => p.categoryId == cat.id).toList();
  }

  Map<Category, List<Product>> get _groupedByCategory {
    final map = <Category, List<Product>>{};
    for (final cat in widget.categories) {
      final products = _searchQuery.isEmpty
          ? _productsForCategory(cat)
          : widget.products
                .where(
                  (p) =>
                      p.categoryId == cat.id && p.nameAr.contains(_searchQuery),
                )
                .toList();
      if (products.isNotEmpty) {
        map[cat] = products;
      }
    }
    return map;
  }

  void _addProduct(Product product) {
    if (widget.onProductSelected != null) {
      widget.onProductSelected!(product);
      return;
    }
    final hasSingleSize = product.sizes.length == 1;
    final hasNoExtras = product.extras.isEmpty;
    final isWeight = product.type == ProductType.weight;
    if (!isWeight && hasSingleSize && hasNoExtras) {
      final cart = context.read<CartProvider>();
      final size = product.sizes.isNotEmpty ? product.sizes.first : null;
      cart.addItem(product: product, size: size);
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ProductModal(product: product),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grouped = _groupedByCategory;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: MediaQuery.of(context).size.width * 0.9,
          height: MediaQuery.of(context).size.height * 0.9,
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            children: [
              _buildHeader(context),
              if (_searchQuery.isNotEmpty || widget.categories.isNotEmpty)
                _buildSearchBar(context),
              Expanded(
                child: grouped.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off,
                              size: 64,
                              color: Colors.grey[300],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _searchQuery.isNotEmpty
                                  ? 'لا توجد نتائج'
                                  : 'لا توجد منتجات',
                              style: TextStyle(
                                color: Colors.grey[500],
                                fontSize: 18,
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: grouped.length,
                        itemBuilder: (context, index) {
                          final cat = grouped.keys.elementAt(index);
                          final catProds = grouped[cat]!;
                          return _CategorySection(
                            category: cat,
                            products: catProds,
                            isExpanded: _expandedCategories.contains(
                              widget.categories.indexOf(cat),
                            ),
                            onToggle: () => setState(() {
                              final idx = widget.categories.indexOf(cat);
                              if (_expandedCategories.contains(idx)) {
                                _expandedCategories.remove(idx);
                              } else {
                                _expandedCategories.add(idx);
                              }
                            }),
                            onAddProduct: _addProduct,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Row(
        children: [
          const Icon(Icons.restaurant_menu, color: Colors.white, size: 22),
          const SizedBox(width: 8),
          const Text(
            'اختيار المنتجات',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          Text(
            '${widget.products.length} منتج',
            style: TextStyle(color: Colors.white.withAlpha(200), fontSize: 13),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'بحث عن منتج...',
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  onPressed: () {
                    setState(() {
                      _searchQuery = '';
                      _searchController.clear();
                    });
                  },
                )
              : null,
          filled: true,
          fillColor: Theme.of(context).cardColor,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 12,
          ),
        ),
        onChanged: (v) => setState(() => _searchQuery = v),
      ),
    );
  }
}

class _CategorySection extends StatelessWidget {
  final Category category;
  final List<Product> products;
  final bool isExpanded;
  final VoidCallback onToggle;
  final void Function(Product product) onAddProduct;

  const _CategorySection({
    required this.category,
    required this.products,
    required this.isExpanded,
    required this.onToggle,
    required this.onAddProduct,
  });

  @override
  Widget build(BuildContext context) {
    final icon = CategoryIcons.getIconForCategory(
      category.nameAr,
      category.name,
    );
    final iconColor = CategoryIcons.getIconColor(
      category.nameAr,
      category.name,
    );

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: iconColor.withAlpha(25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 20, color: iconColor),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      category.nameAr,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.primary.withAlpha(15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${products.length}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.expand_more, color: Colors.grey[400]),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  childAspectRatio: 2.5,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: products.length,
                itemBuilder: (context, index) => _ProductAddTile(
                  product: products[index],
                  icon: CategoryIcons.getIconForCategory(
                    category.nameAr,
                    category.name,
                  ),
                  iconColor: iconColor,
                  onAdd: () => onAddProduct(products[index]),
                ),
              ),
            ),
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }
}

class _ProductAddTile extends StatelessWidget {
  final Product product;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onAdd;

  const _ProductAddTile({
    required this.product,
    required this.icon,
    required this.iconColor,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade200),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Icon(icon, size: 16, color: iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  product.nameAr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(Icons.add, size: 16, color: Colors.green.shade700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
