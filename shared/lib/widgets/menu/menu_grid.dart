import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/category_icons.dart';
import 'package:quickserve_shared/widgets/menu/product_modal.dart';
import 'package:quickserve_shared/widgets/menu/cached_catalog_image.dart';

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
  final bool showImages;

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
    this.showImages = false,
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
              children: product.sizes
                  .map(
                    (size) => ListTile(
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
                  )
                  .toList(),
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
      height: 56,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        itemCount: widget.categories.length,
        itemBuilder: (context, index) {
          final category = widget.categories[index];
          final isSelected = _selectedCategoryIndex == index;
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final icon =
              CategoryIcons.getIconForCategory(category.nameAr, category.name);
          return Padding(
            padding: const EdgeInsetsDirectional.only(end: 10),
            child: Semantics(
              selected: isSelected,
              button: true,
              label: 'تصنيف ${category.nameAr}',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => setState(() {
                    _selectedCategoryIndex = index;
                    _searchQuery = '';
                    _searchController.clear();
                  }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsetsDirectional.only(
                      start: 10,
                      end: 14,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: isSelected
                          ? const LinearGradient(
                              colors: [Color(0xFFFE7A45), Color(0xFFFF4F39)],
                            )
                          : null,
                      color: isSelected
                          ? null
                          : isDark
                              ? const Color(0xFF2B2928)
                              : const Color(0xFFF7F9FC),
                      border: Border.all(
                        color: isSelected
                            ? Colors.transparent
                            : isDark
                                ? Colors.white.withValues(alpha: 0.22)
                                : const Color(0xFFD9E2EC),
                      ),
                      boxShadow: isSelected
                          ? const [
                              BoxShadow(
                                color: Color(0x55FF5C3D),
                                blurRadius: 12,
                                offset: Offset(0, 5),
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected
                                ? Colors.white.withValues(alpha: 0.22)
                                : (isDark
                                    ? const Color(0xFFFF7043)
                                        .withValues(alpha: 0.15)
                                    : const Color(0xFFFF7043)
                                        .withValues(alpha: 0.12)),
                          ),
                          child: Icon(
                            icon,
                            size: 16,
                            color: isSelected
                                ? Colors.white
                                : const Color(0xFFFF7A45),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          category.nameAr,
                          style: TextStyle(
                            color: isSelected
                                ? Colors.white
                                : isDark
                                    ? Colors.white
                                    : const Color(0xFF253246),
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.1,
                          ),
                        ),
                        if (category.details != null &&
                            category.details!.isNotEmpty) ...[
                          const SizedBox(width: 5),
                          Icon(
                            Icons.info_outline_rounded,
                            size: 15,
                            color: isSelected
                                ? Colors.white.withValues(alpha: 0.9)
                                : const Color(0xFFFFC857),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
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
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        // Image cards need a little more breathing room. The normal compact
        // layout remains unchanged whenever the operator turns images off.
        maxCrossAxisExtent: widget.showImages ? 180 : 140,
        childAspectRatio: widget.showImages ? 0.78 : 0.95,
        crossAxisSpacing: widget.showImages ? 12 : 10,
        mainAxisSpacing: widget.showImages ? 12 : 10,
      ),
      itemCount: products.length,
      itemBuilder: (context, index) =>
          _buildProductCard(context, products[index]),
    );
  }

  Widget _buildProductCard(BuildContext context, Product product) {
    Category? category;
    for (final candidate in widget.categories) {
      if (candidate.id == product.categoryId) {
        category = candidate;
        break;
      }
    }
    final categoryIcon = CategoryIcons.getIconForCategory(
      category?.nameAr ?? product.category?.nameAr ?? '',
      category?.name ?? product.category?.name ?? '',
    );
    final iconColor = CategoryIcons.getIconColor(
      category?.nameAr ?? product.category?.nameAr ?? '',
      category?.name ?? product.category?.name ?? '',
    );
    final imageUrl = product.imageUrl?.trim().isNotEmpty == true
        ? product.imageUrl
        : category?.imageUrl;

    if (widget.showImages) {
      return _VisualMenuProductCard(
        product: product,
        imageUrl: imageUrl,
        cacheKey: product.imageUrl?.trim().isNotEmpty == true
            ? 'product_${product.id}'
            : 'category_${category?.id ?? product.categoryId}',
        categoryIcon: categoryIcon,
        iconColor: iconColor,
        enabled: widget.canOrder,
        onTap: () => _onProductTap(product),
      );
    }

    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: iconColor.withAlpha(65)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        splashColor: iconColor.withAlpha(45),
        onTap: widget.canOrder ? () => _onProductTap(product) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (widget.showImages && imageUrl?.isNotEmpty == true)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CachedCatalogImage(
                    imageUrl: imageUrl!,
                    cacheKey: product.imageUrl?.trim().isNotEmpty == true
                        ? 'product_${product.id}'
                        : 'category_${category?.id ?? product.categoryId}',
                    width: 54,
                    height: 54,
                    fit: BoxFit.cover,
                    errorWidget: Icon(categoryIcon, size: 28, color: iconColor),
                  ),
                )
              else
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: iconColor.withAlpha(32),
                    border: Border.all(color: iconColor.withAlpha(85)),
                  ),
                  child: Icon(categoryIcon, size: 28, color: iconColor),
                ),
              const SizedBox(height: 9),
              Text(
                product.nameAr,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${product.displayPrice.toStringAsFixed(0)} ج.م',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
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

/// Image-forward card used in the cashier's optional photo view. It keeps the
/// product name and price readable over any photo, while retaining a large,
/// fast tap target for real counter use.
class _VisualMenuProductCard extends StatefulWidget {
  final Product product;
  final String? imageUrl;
  final String cacheKey;
  final IconData categoryIcon;
  final Color iconColor;
  final bool enabled;
  final VoidCallback onTap;

  const _VisualMenuProductCard({
    required this.product,
    required this.imageUrl,
    required this.cacheKey,
    required this.categoryIcon,
    required this.iconColor,
    required this.enabled,
    required this.onTap,
  });

  @override
  State<_VisualMenuProductCard> createState() => _VisualMenuProductCardState();
}

class _VisualMenuProductCardState extends State<_VisualMenuProductCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasImage = widget.imageUrl?.trim().isNotEmpty == true;
    final price = '${widget.product.displayPrice.toStringAsFixed(0)} ج.م';

    return AnimatedScale(
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      scale: _pressed ? 0.965 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: scheme.primary.withAlpha(_pressed ? 75 : 38),
              blurRadius: _pressed ? 16 : 9,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.enabled ? widget.onTap : null,
            onHighlightChanged: (value) => setState(() => _pressed = value),
            splashColor: scheme.primary.withAlpha(55),
            child: LayoutBuilder(
              builder: (context, constraints) => Stack(
                fit: StackFit.expand,
                children: [
                  if (hasImage)
                    CachedCatalogImage(
                      imageUrl: widget.imageUrl!,
                      cacheKey: widget.cacheKey,
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      fit: BoxFit.cover,
                      errorWidget: _fallbackIcon(),
                    )
                  else
                    _fallbackIcon(),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x0D000000),
                          Color(0x00000000),
                          Color(0xD9000000),
                        ],
                        stops: [0, 0.36, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 9,
                    right: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withAlpha(115)),
                      ),
                      child: Text(
                        price,
                        style: TextStyle(
                          color: scheme.onPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 11,
                    right: 11,
                    bottom: 11,
                    child: Text(
                      widget.product.nameAr,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        shadows: [
                          Shadow(color: Colors.black87, blurRadius: 5),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fallbackIcon() => ColoredBox(
        color: widget.iconColor.withAlpha(32),
        child: Center(
          child: Icon(widget.categoryIcon, size: 48, color: widget.iconColor),
        ),
      );
}
