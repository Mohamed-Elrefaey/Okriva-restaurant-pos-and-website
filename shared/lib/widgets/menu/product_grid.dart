import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/widgets/menu/product_card.dart';

class ProductGrid extends StatefulWidget {
  final List<DisplayProduct> products;
  final List<DisplayCategory> categories;
  final bool isLoading;
  final bool showSearch;
  final int crossAxisCount;
  final double childAspectRatio;
  final double minCardWidth;
  final bool canOrder;
  final bool isMultiBranchMode;
  final void Function(DisplayProduct product)? onProductTap;
  final void Function(DisplayProduct product)? onAddToCart;

  const ProductGrid({
    super.key,
    required this.products,
    this.categories = const [],
    this.isLoading = false,
    this.showSearch = true,
    this.crossAxisCount = 4,
    this.childAspectRatio = 0.85,
    this.minCardWidth = 120,
    this.canOrder = true,
    this.isMultiBranchMode = false,
    this.onProductTap,
    this.onAddToCart,
  });

  @override
  State<ProductGrid> createState() => _ProductGridState();
}

class _ProductGridState extends State<ProductGrid> {
  final TextEditingController _searchController = TextEditingController();
  int _selectedCategoryIndex = 0;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<DisplayProduct> get _filteredProducts {
    if (_searchQuery.isNotEmpty) {
      return widget.products
          .where((p) =>
              p.nameAr.contains(_searchQuery) || p.name.contains(_searchQuery))
          .toList();
    }
    if (widget.categories.isEmpty) return widget.products;
    final selectedCat = _selectedCategoryIndex < widget.categories.length
        ? widget.categories[_selectedCategoryIndex]
        : null;
    if (selectedCat == null) return widget.products;
    return widget.products
        .where((p) =>
            p.categoryName == selectedCat.nameAr ||
            p.categoryName == selectedCat.name ||
            p.categoryId == selectedCat.id)
        .toList();
  }

  DisplayCategory? get _selectedCategory {
    if (_searchQuery.isNotEmpty) return null;
    if (widget.categories.isEmpty) return null;
    if (_selectedCategoryIndex >= widget.categories.length) return null;
    return widget.categories[_selectedCategoryIndex];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return _buildLoadingShimmer();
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
      Expanded(
        child: products.isEmpty ? _buildEmptyState() : _buildGrid(products),
      ),
    ]);
  }

  Widget _buildDetailsNotesBanner(DisplayCategory category) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: Colors.green.shade700, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              category.details!,
              style: TextStyle(
                  fontSize: 13, color: Colors.green.shade800, height: 1.4),
              textDirection: TextDirection.rtl,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingShimmer() {
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: _gridDelegate(),
      itemCount: 8,
      itemBuilder: (_, __) => _buildShimmerCard(),
    );
  }

  Widget _buildShimmerCard() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.grey[200],
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Container(
                  height: 8,
                  width: 60,
                  decoration: BoxDecoration(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 8,
                  width: 40,
                  decoration: BoxDecoration(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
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
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(category.nameAr),
                  if (category.details != null && category.details!.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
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

  SliverGridDelegate _gridDelegate() {
    if (widget.minCardWidth > 0) {
      return SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: widget.minCardWidth + 20,
        childAspectRatio: widget.childAspectRatio,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      );
    }
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: widget.crossAxisCount,
      childAspectRatio: widget.childAspectRatio,
      crossAxisSpacing: 10,
      mainAxisSpacing: 10,
    );
  }

  Widget _buildGrid(List<DisplayProduct> products) {
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: _gridDelegate(),
      itemCount: products.length,
      itemBuilder: (context, index) {
        final product = products[index];
        final category = widget.categories.isNotEmpty
            ? (widget.categories
                    .where((c) => c.nameAr == product.categoryName)
                    .firstOrNull ??
                widget.categories
                    .where((c) => c.id == product.categoryId)
                    .firstOrNull)
            : null;
        return ProductCard(
          product: product,
          categoryNameAr: category?.nameAr,
          categoryName: category?.name,
          canOrder: widget.canOrder && product.isAvailable,
          isMultiBranchMode: widget.isMultiBranchMode,
          onTap: widget.onProductTap != null
              ? () => widget.onProductTap!(product)
              : null,
          onAddToCart: widget.onAddToCart != null
              ? () => widget.onAddToCart!(product)
              : null,
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(100);
    if (_searchQuery.isNotEmpty) {
      return Center(
        child: Text(
          'لا توجد نتائج',
          style: TextStyle(color: muted),
        ),
      );
    }
    if (widget.categories.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.restaurant_menu, size: 64, color: muted),
          const SizedBox(height: 16),
          Text(
            'لا توجد أصناف',
            style: TextStyle(color: muted, fontSize: 18),
          ),
        ]),
      );
    }
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.inventory_2_outlined, size: 64, color: muted),
        const SizedBox(height: 16),
        Text(
          'لا توجد منتجات في هذا القسم',
          style: TextStyle(color: muted, fontSize: 16),
        ),
      ]),
    );
  }
}

class DisplayCategory {
  final String id;
  final String name;
  final String nameAr;
  final String? details;

  const DisplayCategory({
    required this.id,
    required this.name,
    required this.nameAr,
    this.details,
  });
}
