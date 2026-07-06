import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/widgets/menu/extras_selection_sheet.dart';
import 'package:quickserve_shared/widgets/menu/size_selection_dialog.dart';
import 'package:quickserve_shared/widgets/menu/weight_selection_dialog.dart';
import '../providers/restaurant_menu_provider.dart';
import '../services/customer_api_service.dart';
import '../utils/customer_theme.dart';
import '../widgets/image_carousel.dart';
import '../widgets/offer_carousel.dart';
import '../widgets/horizontal_product_card.dart';
import '../widgets/floating_image.dart';
import '../widgets/decorative_blob.dart';
import '../widgets/glassmorphic_image.dart';

class RestaurantMenuScreen extends StatefulWidget {
  const RestaurantMenuScreen({super.key});

  @override
  State<RestaurantMenuScreen> createState() => _RestaurantMenuScreenState();
}

class _RestaurantMenuScreenState extends State<RestaurantMenuScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _categoryScrollController = ScrollController();
  final ScrollController _mainScrollController = ScrollController();
  String? _selectedCategoryId;
  RestaurantInfo? _restaurantSettings;
  bool _hasActiveOffers = false;
  bool _searchOpen = false;

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (_searchOpen) {
        _searchFocusNode.requestFocus();
      } else {
        _searchController.clear();
        _searchFocusNode.unfocus();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<RestaurantMenuProvider>().loadRestaurantMenu();
      final cart = context.read<CartProvider>();
      cart.setStorageKey('default');
      cart.loadSavedCart();
      _loadRestaurantSettings();
      _checkOffers();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _categoryScrollController.dispose();
    _mainScrollController.dispose();
    super.dispose();
  }

  void _scrollToProducts() {
    if (!_mainScrollController.hasClients) return;
    const estimatedCarouselPlusSearchHeight = 280.0;
    if (_mainScrollController.offset < estimatedCarouselPlusSearchHeight) {
      _mainScrollController.animateTo(
        estimatedCarouselPlusSearchHeight,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _loadRestaurantSettings() async {
    try {
      final api = context.read<CustomerApiService>();
      final settings = await api.getRestaurantSettings();
      if (mounted) {
        setState(() => _restaurantSettings = settings);
      }
    } catch (_) {
      // Server unavailable — name from provider.restaurant?.displayName suffices.
    }
  }

  Future<void> _checkOffers() async {
    try {
      final api = context.read<CustomerApiService>();
      final offers = await api.getCustomerOffers();
      if (mounted) {
        setState(() => _hasActiveOffers = offers.isNotEmpty);
      }
    } catch (_) {
      // Silently degrade — ImageCarousel will load slides independently.
    }
  }

  /// Category filter for the main list. Text search lives in the header
  /// search dropdown, so it no longer narrows the list below.
  List<DisplayProduct> _filterProducts(List<DisplayProduct> products) {
    return products.where((p) {
      if (_selectedCategoryId != null && p.categoryId != _selectedCategoryId) {
        return false;
      }
      return true;
    }).toList();
  }

  List<DisplayProduct> _searchMatches(List<DisplayProduct> products) {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return products
        .where((p) =>
            p.nameAr.toLowerCase().contains(query) ||
            p.name.toLowerCase().contains(query))
        .take(8)
        .toList();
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
      final selectedSize = await SizeSelectionDialog.show(context, product);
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
      final selectedExtras = await ExtrasSelectionSheet.show(context, product);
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
      body: Stack(
        children: [
          // Background decorative blobs
          const DecorativeBlob(
            size: 300,
            color: CustomerColors.primary,
            position: Offset(-120, -80),
            opacity: 0.08,
          ),
          DecorativeBlob(
            size: 250,
            color: CustomerColors.tertiary,
            position: Offset(MediaQuery.of(context).size.width - 130, 250),
            opacity: 0.06,
          ),
          const DecorativeBlob(
            size: 200,
            color: CustomerColors.primary,
            position: Offset(40, 500),
            opacity: 0.15,
          ),
          // Floating restaurant logo overlay
          Consumer<RestaurantMenuProvider>(
            builder: (_, p, __) {
              final lUrl = p.restaurant?.logoUrl;
              if (lUrl == null || lUrl.isEmpty) return const SizedBox.shrink();
              final isNetwork = lUrl.startsWith('http://') || lUrl.startsWith('https://');
              if (!isNetwork) return const SizedBox.shrink();
              return Positioned(
                top: 8,
                right: 8,
                child: FloatingImage(
                  imageUrl: lUrl,
                  width: 44,
                  height: 44,
                  rotation: 5,
                  borderRadius: 14,
                  shadowBlur: 12,
                  floatDistance: 5,
                  shadowColor: CustomerColors.primary.withValues(alpha: 0.35),
                ),
              );
            },
          ),
          // Main content
          SafeArea(
            child: Column(
              children: [
                Consumer<RestaurantMenuProvider>(
                  builder: (_, p, __) {
                    final name = _restaurantSettings?.displayName ??
                        p.restaurant?.displayName ??
                        'القائمة';
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                      child: Row(
                        children: [
                          _buildLogo(p.restaurant?.logoUrl),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 250),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                opacity: animation,
                                child: SizeTransition(
                                  sizeFactor: animation,
                                  axis: Axis.horizontal,
                                  alignment: AlignmentDirectional.centerStart,
                                  child: child,
                                ),
                              ),
                              child: _searchOpen
                                  ? _buildHeaderSearchField()
                                  : Row(
                                      key: const ValueKey('title'),
                                      children: [
                                        Flexible(
                                          child: Text(
                                            name,
                                            style: GoogleFonts.getFont(
                                              CustomerFonts.displayFont,
                                              fontSize: CustomerFonts.titleSm,
                                              fontWeight: FontWeight.w700,
                                              color: CustomerColors.onSurface,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (!p.canOrder) ...[
                                          const SizedBox(width: 8),
                                          _buildPausedPill(),
                                        ],
                                      ],
                                    ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: _toggleSearch,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              _searchOpen
                                  ? Icons.close_rounded
                                  : Icons.search_rounded,
                              color: CustomerColors.onSurface,
                              size: 24,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            Expanded(
              child: Stack(
                children: [
                  Consumer<RestaurantMenuProvider>(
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
                  // Live search results — dropdown under the header field
                  if (_searchOpen &&
                      _searchController.text.trim().isNotEmpty)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _buildSearchDropdown(),
                    ),
                ],
              ),
            ),
            Consumer2<RestaurantMenuProvider, CartProvider>(
              builder: (_, provider, cart, __) {
                if (cart.isEmpty || !provider.canOrder) {
                  return const SizedBox.shrink();
                }
                return _buildFloatingCartBar(context, cart);
              },
            ),
          ],
        ),
      ),
      ],
    ),
    );
  }

  Widget _buildLogo(String? logoUrl) {
    if (logoUrl == null || logoUrl.isEmpty) {
      return Icon(
        Icons.restaurant_rounded,
        size: 26,
        color: CustomerColors.primary.withAlpha(120),
      );
    }
    if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
      return GlassmorphicImage(
        imageUrl: logoUrl,
        size: 36,
      );
    }
    if (logoUrl.contains(',')) {
      try {
        final bytes = base64Decode(logoUrl.split(',').last);
        return Image.memory(
          bytes,
          height: 36,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Icon(
            Icons.restaurant_rounded,
            size: 26,
            color: CustomerColors.primary.withAlpha(120),
          ),
        );
      } catch (_) {}
    }
    return Icon(
      Icons.restaurant_rounded,
      size: 26,
      color: CustomerColors.primary.withAlpha(120),
    );
  }

  /// Compact search field that expands inside the header row.
  Widget _buildHeaderSearchField() {
    return Container(
      key: const ValueKey('search'),
      height: 38,
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusXl),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(60),
        ),
      ),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocusNode,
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
            size: 20,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 9),
          filled: false,
          isDense: true,
        ),
      ),
    );
  }

  /// Dropdown of live search results, overlaid on the menu content just
  /// below the header.
  Widget _buildSearchDropdown() {
    return Consumer<RestaurantMenuProvider>(
      builder: (context, provider, _) {
        final matches = _searchMatches(provider.products);
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          constraints: const BoxConstraints(maxHeight: 320),
          decoration: BoxDecoration(
            color: CustomerColors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
            border: Border.all(color: CustomerColors.outline.withAlpha(60)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(120),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: matches.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'لا توجد نتائج',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodySm,
                      color: CustomerColors.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: matches.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    color: CustomerColors.outlineVariant.withAlpha(40),
                  ),
                  itemBuilder: (ctx, i) {
                    final product = matches[i];
                    final price = product.branchPrices.isNotEmpty
                        ? product.branchPrices.first.price
                        : 0.0;
                    return ListTile(
                      dense: true,
                      onTap: () {
                        _toggleSearch();
                        _onAddToCart(context, product);
                      },
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: CustomerColors.primary.withAlpha(15),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: (product.imageUrl != null &&
                                product.imageUrl!.isNotEmpty)
                            ? Image.network(
                                UrlHelper.fixImageUrl(product.imageUrl),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Icon(
                                  Icons.restaurant_rounded,
                                  size: 20,
                                  color: CustomerColors.primary.withAlpha(60),
                                ),
                              )
                            : Icon(
                                Icons.restaurant_rounded,
                                size: 20,
                                color: CustomerColors.primary.withAlpha(60),
                              ),
                      ),
                      title: Text(
                        product.nameAr.isNotEmpty
                            ? product.nameAr
                            : product.name,
                        style: GoogleFonts.getFont(
                          CustomerFonts.bodyFont,
                          fontSize: CustomerFonts.bodyMd,
                          fontWeight: FontWeight.w600,
                          color: CustomerColors.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(
                        '${price.toStringAsFixed(0)} ج.م',
                        style: GoogleFonts.getFont(
                          CustomerFonts.displayFont,
                          fontSize: CustomerFonts.bodySm,
                          fontWeight: FontWeight.w700,
                          color: CustomerColors.tertiary,
                        ),
                      ),
                    );
                  },
                ),
        );
      },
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

    return CustomScrollView(
      controller: _mainScrollController,
      slivers: [
        // NOTE: the "orders paused" notice lives in the header row now
        // (compact pill beside the logo/name) — no banner sliver here.

        // Carousel — scrolls away
        SliverToBoxAdapter(
          child: _hasActiveOffers ? const OfferCarousel() : const ImageCarousel(),
        ),

        // Category bar — sticky (pinned to top after scrolling past carousel)
        SliverPersistentHeader(
          delegate: _CategoryBarDelegate(
            categories: categories,
            selectedId: _selectedCategoryId,
            scrollController: _categoryScrollController,
            onSelect: (catId) {
              setState(() => _selectedCategoryId = catId);
              _scrollToProducts();
            },
          ),
          pinned: true,
        ),

        // Products
        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'لا توجد منتجات',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyLg,
                    color: CustomerColors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (ctx, i) => HorizontalProductCard(
                  product: filtered[i],
                  canOrder: canOrder,
                  onAdd: () => _onAddToCart(context, filtered[i]),
                  onTap: () => _onAddToCart(context, filtered[i]),
                ),
                childCount: filtered.length,
              ),
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 80)),
      ],
    );
  }

  /// Compact "orders paused" pill shown in the header row beside the
  /// restaurant logo/name (replaces the old full-width banner).
  Widget _buildPausedPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: CustomerColors.tertiary.withAlpha(20),
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusXl),
        border: Border.all(
          color: CustomerColors.tertiary.withAlpha(50),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.pause_circle_outline_rounded,
              size: 14, color: CustomerColors.tertiary),
          const SizedBox(width: 5),
          Text(
            'الطلبات متوقفة',
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: CustomerFonts.labelSm,
              fontWeight: FontWeight.w600,
              color: CustomerColors.tertiary,
            ),
          ),
        ],
      ),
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
                        icon: const Icon(Icons.close_rounded,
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
                                          context.go('/checkout');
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
                                    canCheckout
                                        ? 'إتمام الطلب'
                                        : 'الطلبات متوقفة',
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

  Widget _buildFloatingCartBar(BuildContext context, CartProvider cart) {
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
            onPressed: () => context.go('/checkout'),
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
                provider.loadRestaurantMenu();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryBarDelegate extends SliverPersistentHeaderDelegate {
  final List<Map<String, dynamic>> categories;
  final String? selectedId;
  final ScrollController scrollController;
  final ValueChanged<String?> onSelect;

  const _CategoryBarDelegate({
    required this.categories,
    required this.selectedId,
    required this.scrollController,
    required this.onSelect,
  });

  static const double _height = 52.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      height: _height,
      color: CustomerColors.bg,
      child: ListView.separated(
        controller: scrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        itemCount: categories.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (ctx, index) {
          final isAll = index == 0;
          final catId = isAll ? null : categories[index - 1]['id'] as String?;
          final isSelected = isAll ? selectedId == null : selectedId == catId;
          final label = isAll
              ? 'الكل'
              : (categories[index - 1]['nameAr'] as String? ??
                  categories[index - 1]['name'] as String? ??
                  '');
          return GestureDetector(
            onTap: () => onSelect(catId),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: isSelected
                    ? CustomerColors.primary
                    : CustomerColors.surfaceContainerHigh,
                borderRadius:
                    BorderRadius.circular(CustomerSpacing.radiusXl),
                border: Border.all(
                  color: isSelected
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
                    fontWeight: isSelected
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: isSelected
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

  @override
  bool shouldRebuild(covariant _CategoryBarDelegate oldDelegate) =>
      oldDelegate.selectedId != selectedId ||
      oldDelegate.categories.length != categories.length;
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
                      child: const Icon(Icons.remove_rounded,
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
                      child: const Icon(Icons.add_rounded,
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
