import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/widgets/menu/extras_selection_sheet.dart';
import 'package:quickserve_shared/widgets/menu/size_selection_dialog.dart';
import 'package:quickserve_shared/widgets/menu/weight_selection_dialog.dart';
import '../providers/restaurant_menu_provider.dart';
import '../utils/customer_theme.dart';
import '../widgets/cart_badge_button.dart';
import '../widgets/offer_carousel.dart';

class RestaurantMenuScreen extends StatefulWidget {
  final String slug;

  const RestaurantMenuScreen({super.key, required this.slug});

  @override
  State<RestaurantMenuScreen> createState() => _RestaurantMenuScreenState();
}

class _RestaurantMenuScreenState extends State<RestaurantMenuScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _categoryScrollController = ScrollController();
  String? _selectedCategoryId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<RestaurantMenuProvider>().loadRestaurantMenu(widget.slug);
      final cart = context.read<CartProvider>();
      cart.setStorageKey(widget.slug);
      cart.loadSavedCart();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _categoryScrollController.dispose();
    super.dispose();
  }

  List<DisplayProduct> _filterProducts(List<DisplayProduct> products) {
    final query = _searchController.text.trim().toLowerCase();
    return products.where((p) {
      if (_selectedCategoryId != null && p.categoryId != _selectedCategoryId) {
        return false;
      }
      if (query.isEmpty) return true;
      return p.nameAr.toLowerCase().contains(query) ||
          p.name.toLowerCase().contains(query);
    }).toList();
  }

  Future<void> _onAddToCart(
      BuildContext context, DisplayProduct product) async {
    final provider = context.read<RestaurantMenuProvider>();
    if (!provider.canOrder) {
      _showSnack(context, 'المطعم لا يستقبل طلبات حالياً');
      return;
    }
    if (!product.isAvailable || product.branchPrices.isEmpty) {
      _showSnack(context, 'المنتج غير متوفر');
      return;
    }

    final cart = context.read<CartProvider>();

    if (product.isWeightProduct) {
      if (!context.mounted) return;
      final result = await WeightSelectionDialog.show(context, product);
      if (result == null || !context.mounted) return;
      final size = ProductSize(
        id: '${product.id}_w${result.grams.toInt()}',
        productId: product.id,
        name: '${result.grams.toInt()}g',
        nameAr: '${result.grams.toInt()} جرام',
        price: result.price,
      );
      cart.addItemDirect(
        productId: product.id,
        productName: product.nameAr,
        size: size,
        weightGrams: result.grams,
      );
      return;
    }

    if (product.isSizedProduct) {
      if (!context.mounted) return;
      final selectedSize =
          await SizeSelectionDialog.show(context, product);
      if (selectedSize == null || !context.mounted) return;
      cart.addItemDirect(
        productId: product.id,
        productName: product.nameAr,
        size: selectedSize,
      );
      return;
    }

    if (product.hasExtras) {
      if (!context.mounted) return;
      final selectedExtras =
          await ExtrasSelectionSheet.show(context, product);
      if (selectedExtras == null || !context.mounted) return;
      final basePrice = product.branchPrices.first.price;
      final extrasTotal =
          selectedExtras.fold(0.0, (sum, e) => sum + e.unitPrice);
      final size = ProductSize(
        id: '${product.id}_default',
        productId: product.id,
        name: 'standard',
        nameAr: '',
        price: basePrice + extrasTotal,
      );
      cart.addItemDirect(
        productId: product.id,
        productName: product.nameAr,
        size: size,
        extras: selectedExtras,
      );
      return;
    }

    final price = product.branchPrices.first.price;
    final size = ProductSize(
      id: '${product.id}_default',
      productId: product.id,
      name: 'standard',
      nameAr: '',
      price: price,
    );
    cart.addItemDirect(
      productId: product.id,
      productName: product.nameAr,
      size: size,
    );
  }

  void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomerColors.bg,
      endDrawer: _buildCartDrawer(context),
      body: SafeArea(
        child: Column(
          children: [
            _buildAppBar(context),
            Expanded(
              child: Consumer<RestaurantMenuProvider>(
                builder: (context, provider, _) {
                  if (provider.isLoading) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: CustomerColors.primary,
                      ),
                    );
                  }
                  if (provider.error != null) {
                    return _buildError(provider);
                  }
                  final restaurant = provider.restaurant;
                  if (restaurant == null) {
                    return const Center(child: Text('جار التحميل...'));
                  }
                  return _buildMenuContent(context, provider);
                },
              ),
            ),
            Consumer2<RestaurantMenuProvider, CartProvider>(
              builder: (_, provider, cart, __) {
                if (cart.isEmpty || !provider.canOrder) return const SizedBox.shrink();
                return _buildFloatingCartBar(context, cart);
              },
            ),

          ],
        ),
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: CustomerColors.outlineVariant.withAlpha(30),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.arrow_back_rounded,
              color: CustomerColors.onSurface,
            ),
            onPressed: () => context.go('/'),
          ),
          Expanded(
            child: Consumer<RestaurantMenuProvider>(
              builder: (_, p, __) {
                final logoUrl = p.restaurant?.logoUrl;
                if (logoUrl != null) {
                  if (logoUrl.startsWith('http://') ||
                      logoUrl.startsWith('https://')) {
                    return Image.network(
                      logoUrl,
                      height: 28,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Text(
                        p.restaurant?.displayName ?? 'القائمة',
                        style: GoogleFonts.getFont(
                          CustomerFonts.displayFont,
                          fontSize: CustomerFonts.titleMd,
                          fontWeight: FontWeight.w700,
                          color: CustomerColors.onSurface,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }
                  if (logoUrl.contains(',')) {
                    try {
                      final bytes = base64Decode(logoUrl.split(',').last);
                      return Image.memory(
                        bytes,
                        height: 28,
                        fit: BoxFit.contain,
                      );
                    } catch (_) {}
                  }
                }
                return Text(
                  p.restaurant?.displayName ?? 'القائمة',
                  style: GoogleFonts.getFont(
                    CustomerFonts.displayFont,
                    fontSize: CustomerFonts.titleMd,
                    fontWeight: FontWeight.w700,
                    color: CustomerColors.onSurface,
                  ),
                  overflow: TextOverflow.ellipsis,
                );
              },
            ),
          ),
          CartBadgeButton(
            onTap: () => Scaffold.of(context).openEndDrawer(),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(60),
        ),
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (_) => setState(() {}),
        style: GoogleFonts.getFont(
          CustomerFonts.bodyFont,
          fontSize: CustomerFonts.bodyMd,
          color: CustomerColors.onSurface,
        ),
        decoration: InputDecoration(
          hintText: 'ابحث في القائمة...',
          hintStyle: GoogleFonts.getFont(
            CustomerFonts.bodyFont,
            fontSize: CustomerFonts.bodyMd,
            color: CustomerColors.onSurfaceVariant.withAlpha(140),
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: CustomerColors.onSurfaceVariant.withAlpha(180),
            size: 22,
          ),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.close_rounded,
                      color: CustomerColors.onSurfaceVariant
                          .withAlpha(180),
                      size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {});
                  },
                )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(vertical: 12),
          filled: false,
        ),
      ),
    );
  }

  Widget _buildCategoryPills(
      BuildContext context, List<Map<String, dynamic>> categories) {
    if (categories.isEmpty) return const SizedBox.shrink();
    return Container(
      height: 44,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: ListView.separated(
        controller: _categoryScrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: categories.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final isAll = index == 0;
          final selected = isAll
              ? _selectedCategoryId == null
              : _selectedCategoryId == categories[index - 1]['id'];
          final label = isAll
              ? 'الكل'
              : (categories[index - 1]['nameAr'] ?? categories[index - 1]['name'] ?? '');
          return GestureDetector(
            onTap: () {
              setState(() {
                _selectedCategoryId = isAll ? null : categories[index - 1]['id'];
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: selected
                    ? CustomerColors.primary
                    : CustomerColors.surfaceContainerHigh,
                borderRadius:
                    BorderRadius.circular(CustomerSpacing.radiusXl),
                border: Border.all(
                  color: selected
                      ? CustomerColors.primary
                      : CustomerColors.outline.withAlpha(40),
                ),
              ),
              child: Center(
                child: Text(
                  label,
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodySm,
                    fontWeight:
                        selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? CustomerColors.onPrimary
                        : CustomerColors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMenuContent(
      BuildContext context, RestaurantMenuProvider provider) {
    final canOrder = provider.canOrder;
    final categories = provider.categories
        .map((c) => {
              'id': c['id'] ?? '',
              'name': c['name'] ?? '',
              'nameAr': c['nameAr'] ?? c['name'] ?? '',
            })
        .toList();

    final filtered = _filterProducts(provider.products);

    return Column(
      children: [
        if (!canOrder) _buildOrdersPausedBanner(),
        OfferCarousel(restaurantSlug: widget.slug),
        _buildSearchBar(),
        _buildCategoryPills(context, categories),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    'لا توجد منتجات',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodyLg,
                      color: CustomerColors.onSurfaceVariant,
                    ),
                  ),
                )
              : _buildProductGrid(filtered, canOrder: canOrder),
        ),
      ],
    );
  }

  Widget _buildOrdersPausedBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: CustomerColors.tertiary.withAlpha(20),
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
        border: Border.all(
          color: CustomerColors.tertiary.withAlpha(50),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.pause_circle_outline_rounded,
              size: 18, color: CustomerColors.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'الطلبات متوقفة حالياً — يمكنك تصفح القائمة فقط',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodySm,
                fontWeight: FontWeight.w500,
                color: CustomerColors.tertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductGrid(List<DisplayProduct> products,
      {bool canOrder = true}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 700 ? 3 : 2;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            childAspectRatio: 0.68,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: products.length,
          itemBuilder: (context, index) {
            return _ProductCard(
              product: products[index],
              canOrder: canOrder,
              onAdd: () => _onAddToCart(context, products[index]),
              onTap: () => _onAddToCart(context, products[index]),
            );
          },
        );
      },
    );
  }

  Widget _buildCartDrawer(BuildContext context) {
    return Drawer(
      width: math.min(380, MediaQuery.of(context).size.width * 0.85),
      backgroundColor: CustomerColors.surfaceContainer,
      child: SafeArea(
        child: Consumer<CartProvider>(
          builder: (context, cart, _) {
            return Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  decoration: BoxDecoration(
                    color: CustomerColors.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(
                        color: CustomerColors.outlineVariant.withAlpha(40),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        'سلة الطلبات',
                        style: GoogleFonts.getFont(
                          CustomerFonts.displayFont,
                          fontSize: CustomerFonts.titleMd,
                          fontWeight: FontWeight.w700,
                          color: CustomerColors.onSurface,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${cart.itemCount} أصناف',
                        style: GoogleFonts.getFont(
                          CustomerFonts.bodyFont,
                          fontSize: CustomerFonts.bodySm,
                          color: CustomerColors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: Icon(Icons.close_rounded,
                            color: CustomerColors.onSurfaceVariant),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                if (cart.isEmpty)
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.shopping_cart_outlined,
                            size: 64,
                            color:
                                CustomerColors.onSurfaceVariant.withAlpha(100),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'السلة فارغة',
                            style: GoogleFonts.getFont(
                              CustomerFonts.bodyFont,
                              fontSize: CustomerFonts.bodyLg,
                              color: CustomerColors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: cart.items.length,
                      itemBuilder: (context, index) {
                        final item = cart.items[index];
                        return _CartDrawerItem(
                          index: index,
                          item: item,
                          onRemove: () => cart.removeItem(index),
                          onQuantityChanged: (q) =>
                              cart.updateQuantity(index, q),
                        );
                      },
                    ),
                  ),
                if (cart.items.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: CustomerColors.surfaceContainerLow,
                      border: Border(
                        top: BorderSide(
                          color: CustomerColors.outlineVariant.withAlpha(40),
                        ),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'الإجمالي',
                                style: GoogleFonts.getFont(
                                  CustomerFonts.bodyFont,
                                  fontSize: CustomerFonts.titleSm,
                                  fontWeight: FontWeight.w600,
                                  color: CustomerColors.onSurface,
                                ),
                              ),
                              Text(
                                '${cart.total.toStringAsFixed(0)} ج.م',
                                style: GoogleFonts.getFont(
                                  CustomerFonts.displayFont,
                                  fontSize: CustomerFonts.titleMd,
                                  fontWeight: FontWeight.w700,
                                  color: CustomerColors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: Consumer<RestaurantMenuProvider>(
                              builder: (_, p, __) {
                                final canCheckout = p.canOrder;
                                return FilledButton.icon(
                                  onPressed: canCheckout
                                      ? () {
                                          Navigator.pop(context);
                                          context.go(
                                              '/restaurant/${widget.slug}/checkout');
                                        }
                                      : () {
                                          Navigator.pop(context);
                                          _showSnack(context,
                                              'المطعم لا يستقبل طلبات حالياً');
                                        },
                                  icon: Icon(canCheckout
                                      ? Icons.shopping_cart_checkout_rounded
                                      : Icons.block_rounded),
                                  label: Text(
                                    canCheckout ? 'إتمام الطلب' : 'الطلبات متوقفة',
                                    style: GoogleFonts.getFont(
                                      CustomerFonts.bodyFont,
                                      fontSize: CustomerFonts.labelLg,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildFloatingCartBar(
      BuildContext context, CartProvider cart) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        border: Border(
          top: BorderSide(
            color: CustomerColors.outlineVariant.withAlpha(40),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${cart.itemCount} ${cart.itemCount == 1 ? 'صنف' : 'أصناف'}',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodySm,
                    color: CustomerColors.onSurfaceVariant,
                  ),
                ),
                Text(
                  '${cart.total.toStringAsFixed(0)} ج.م',
                  style: GoogleFonts.getFont(
                    CustomerFonts.displayFont,
                    fontSize: CustomerFonts.titleMd,
                    fontWeight: FontWeight.w700,
                    color: CustomerColors.tertiary,
                  ),
                ),
              ],
            ),
          ),
          FilledButton.icon(
            onPressed: () =>
                context.go('/restaurant/${widget.slug}/checkout'),
            icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 20),
            label: Text(
              'إتمام الطلب',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.labelMd,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(RestaurantMenuProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: CustomerColors.error.withAlpha(20),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.wifi_off_rounded,
                size: 48,
                color: CustomerColors.error.withAlpha(180),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'حدث خطأ في تحميل القائمة',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.titleSm,
                fontWeight: FontWeight.w600,
                color: CustomerColors.onSurface,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('إعادة المحاولة'),
              onPressed: () {
                provider.clearError();
                provider.loadRestaurantMenu(widget.slug);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  final DisplayProduct product;
  final bool canOrder;
  final VoidCallback onAdd;
  final VoidCallback onTap;

  const _ProductCard({
    required this.product,
    this.canOrder = true,
    required this.onAdd,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final price = product.branchPrices.isNotEmpty
        ? product.branchPrices.first.price
        : 0.0;
    final hasImage = product.imageUrl != null && product.imageUrl!.isNotEmpty;

    return GestureDetector(
      onTap: canOrder ? onTap : null,
      child: Container(
        decoration: BoxDecoration(
          color: CustomerColors.surfaceContainer,
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
          border: Border.all(
            color: CustomerColors.outline.withAlpha(30),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 3,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      CustomerColors.primary.withAlpha(15),
                      CustomerColors.surfaceContainerLowest,
                    ],
                  ),
                ),
                child: Center(
                  child: hasImage
                      ? _buildProductImage()
                      : Icon(
                          Icons.restaurant_rounded,
                          size: 40,
                          color:
                              CustomerColors.primary.withAlpha(60),
                        ),
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.nameAr.isNotEmpty
                          ? product.nameAr
                          : product.name,
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.bodySm,
                        fontWeight: FontWeight.w600,
                        color: CustomerColors.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${price.toStringAsFixed(0)} ج.م',
                          style: GoogleFonts.getFont(
                            CustomerFonts.displayFont,
                            fontSize: CustomerFonts.bodySm,
                            fontWeight: FontWeight.w700,
                            color: CustomerColors.tertiary,
                          ),
                        ),
                        GestureDetector(
                          onTap: canOrder ? onAdd : null,
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: canOrder
                                  ? CustomerColors.primary
                                  : CustomerColors.outlineVariant.withAlpha(80),
                              borderRadius:
                                  BorderRadius.circular(8),
                            ),
                            child: Icon(
                              canOrder
                                  ? Icons.add_rounded
                                  : Icons.block_rounded,
                              color: canOrder
                                  ? Colors.white
                                  : CustomerColors.onSurfaceVariant
                                      .withAlpha(100),
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductImage() {
    final url = product.imageUrl!;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Image.network(
          url,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Icon(
            Icons.restaurant_rounded,
            size: 40,
            color: CustomerColors.primary.withAlpha(60),
          ),
        ),
      );
    }
    if (url.contains(',')) {
      try {
        final bytes = base64Decode(url.split(',').last);
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Image.memory(bytes, fit: BoxFit.contain),
        );
      } catch (_) {}
    }
    return Icon(
      Icons.restaurant_rounded,
      size: 40,
      color: CustomerColors.primary.withAlpha(60),
    );
  }
}

class _CartDrawerItem extends StatelessWidget {
  final int index;
  final dynamic item;
  final VoidCallback onRemove;
  final ValueChanged<int> onQuantityChanged;

  const _CartDrawerItem({
    required this.index,
    required this.item,
    required this.onRemove,
    required this.onQuantityChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.productName,
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w600,
                    color: CustomerColors.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (item.sizeNameAr != null && item.sizeNameAr!.isNotEmpty)
                  Text(
                    item.sizeNameAr!,
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodySm,
                      color: CustomerColors.onSurfaceVariant,
                    ),
                  ),
                if (item.extras != null && item.extras.isNotEmpty)
                  Text(
                    item.extras.map((e) => e.extraName).join(', '),
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodySm,
                      color: CustomerColors.tertiary.withAlpha(180),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          Column(
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => onQuantityChanged(item.quantity - 1),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: CustomerColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: CustomerColors.outline.withAlpha(60),
                        ),
                      ),
                      child: Icon(Icons.remove_rounded,
                          size: 14, color: CustomerColors.onSurfaceVariant),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '${item.quantity}',
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.bodyMd,
                        fontWeight: FontWeight.w700,
                        color: CustomerColors.onSurface,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => onQuantityChanged(item.quantity + 1),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: CustomerColors.primary.withAlpha(30),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(Icons.add_rounded,
                          size: 14, color: CustomerColors.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${(item.unitPrice * item.quantity).toStringAsFixed(0)} ج.م',
                style: GoogleFonts.getFont(
                  CustomerFonts.displayFont,
                  fontSize: CustomerFonts.bodyMd,
                  fontWeight: FontWeight.w700,
                  color: CustomerColors.tertiary,
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onRemove,
            child: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: CustomerColors.error.withAlpha(180),
            ),
          ),
        ],
      ),
    );
  }
}
