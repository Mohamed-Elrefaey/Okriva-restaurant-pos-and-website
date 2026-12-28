import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../providers/restaurant_menu_provider.dart';
import '../services/customer_api_service.dart';
import '../utils/customer_theme.dart';
import '../widgets/image_carousel.dart';
import '../widgets/offer_carousel.dart';
import '../widgets/horizontal_product_card.dart';
import '../widgets/floating_image.dart';
import '../widgets/decorative_blob.dart';
import '../widgets/announcement_ticker.dart';
import '../widgets/glassmorphic_image.dart';
import '../widgets/product_customization_sheet.dart';
import 'package:quickserve_shared/utils/log.dart';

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
  final Set<String> _warmedImageUrls = <String>{};
  final Map<String, GlobalKey> _categorySectionKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _categoryChipKeys = <String, GlobalKey>{};
  String? _selectedCategoryId;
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
    _mainScrollController.addListener(_syncCategoryWithScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<RestaurantMenuProvider>().loadRestaurantMenu();
      final cart = context.read<CartProvider>();
      cart.setStorageKey('default');
      cart.loadSavedCart();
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

  GlobalKey _sectionKeyFor(String categoryId) =>
      _categorySectionKeys.putIfAbsent(categoryId, GlobalKey.new);

  /// Key for a category's chip in the sticky strip, so the strip can scroll
  /// itself to reveal whichever chip becomes active.
  GlobalKey _chipKeyFor(String categoryId) =>
      _categoryChipKeys.putIfAbsent(categoryId, GlobalKey.new);

  /// The id of the last category currently rendered, used for the
  /// bottom-of-list case below.
  String? _lastVisibleCategoryId;

  void _syncCategoryWithScroll() {
    if (!_mainScrollController.hasClients) return;

    final position = _mainScrollController.position;
    final currentOffset = position.pixels;

    String? visibleCategoryId;

    // Reaching the end of the list must always land on the final category.
    // Picking "the last section that starts above the fold" can never select
    // it when that section is shorter than the viewport — its header sits
    // below the threshold even at maximum scroll, so the strip used to stay
    // stuck on the previous category no matter how far down you went.
    if (position.maxScrollExtent > 0 &&
        currentOffset >= position.maxScrollExtent - 8) {
      visibleCategoryId = _lastVisibleCategoryId;
    }

    if (visibleCategoryId == null) {
      double closestOffset = double.negativeInfinity;
      for (final entry in _categorySectionKeys.entries) {
        final renderObject = entry.value.currentContext?.findRenderObject();
        final viewport = renderObject == null
            ? null
            : RenderAbstractViewport.maybeOf(renderObject);
        if (renderObject == null || viewport == null) continue;
        final sectionOffset =
            viewport.getOffsetToReveal(renderObject, 0).offset;
        if (sectionOffset <= currentOffset + 74 &&
            sectionOffset > closestOffset) {
          closestOffset = sectionOffset;
          visibleCategoryId = entry.key;
        }
      }
    }

    if (visibleCategoryId != null && visibleCategoryId != _selectedCategoryId) {
      setState(() => _selectedCategoryId = visibleCategoryId);
      _revealCategoryChip(visibleCategoryId);
    }
  }

  /// Brings the active chip into view inside the horizontal strip.
  ///
  /// Without this the strip highlighted a chip that could be entirely offscreen
  /// — scrolling down past a few categories left the marker invisible and the
  /// strip looking unresponsive.
  ///
  /// This drives [_categoryScrollController] directly instead of calling
  /// `Scrollable.ensureVisible` on the chip. That helper scrolls *every*
  /// enclosing scrollable, and the strip lives inside the vertical
  /// [CustomScrollView] — so revealing a chip also yanked the whole menu back
  /// toward the pinned header, which read as "scrolling snaps me to the first
  /// category and won't go further".
  void _revealCategoryChip(String categoryId) {
    // Defer so the chip has been laid out at its new selected width.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_categoryScrollController.hasClients) return;

      final chipContext = _categoryChipKeys[categoryId]?.currentContext;
      final chipBox = chipContext?.findRenderObject();
      if (chipBox == null) return;

      // The nearest viewport is the strip itself, so this offset is in the
      // strip's own coordinate space — nothing vertical is touched.
      final viewport = RenderAbstractViewport.maybeOf(chipBox);
      if (viewport == null) return;

      final position = _categoryScrollController.position;
      final target = viewport
          .getOffsetToReveal(chipBox, 0.5) // 0.5 = centre it
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent);

      if ((target - position.pixels).abs() < 1) return;
      _categoryScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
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

  Future<void> _goToCategory(String? categoryId) async {
    if (categoryId == null || categoryId.isEmpty) return;
    final target = _sectionKeyFor(categoryId).currentContext;
    if (target == null) return;
    setState(() => _selectedCategoryId = categoryId);
    _revealCategoryChip(categoryId);
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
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

  /// Fetch the first visible thumbnails before the customer scrolls to them.
  /// The matching 240px cache key is then reused by the product cards.
  void _warmVisibleImageCache(List<DisplayProduct> products) {
    final urls = products
        .map((product) => product.imageUrl?.trim() ?? '')
        .where((url) => url.startsWith('http://') || url.startsWith('https://'))
        .take(6)
        .where(_warmedImageUrls.add)
        .toList(growable: false);
    if (urls.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final url in urls) {
        precacheImage(
          ResizeImage(
            NetworkImage(UrlHelper.fixImageUrl(url)),
            width: 240,
            height: 240,
          ),
          context,
        ).catchError((_) {});
      }
    });
  }

  Future<void> _onAddToCart(
      BuildContext context, DisplayProduct product) async {
    final provider = context.read<RestaurantMenuProvider>();
    if (!provider.canOrder) {
      _showSnack(context, 'المطعم لا يستقبل طلبات حالياً');
      return;
    }
    if (!product.isAvailable || product.branchPrices.isEmpty) {
      _showSnack(context, 'المنتج غير متاح حالياً');
      return;
    }

    final cart = context.read<CartProvider>();

    if (product.isWeightProduct) {
      if (!context.mounted) return;
      final customization = await ProductCustomizationSheet.show(
        context,
        product,
      );
      if (customization == null || !context.mounted) return;

      final extrasTotal =
          customization.extras.fold(0.0, (sum, extra) => sum + extra.unitPrice);
      final pricedSize = customization.size.copyWith(
        price: customization.size.price + extrasTotal,
        maxPrice: customization.size.maxPrice + extrasTotal,
      );
      cart.addItemDirect(
        productId: product.id,
        productName: product.nameAr,
        size: pricedSize,
        extras: customization.extras,
        quantity: customization.quantity,
        weightGrams: customization.weightGrams,
      );
      return;
    }

    if (!context.mounted) return;
    final customization =
        await ProductCustomizationSheet.show(context, product);
    if (customization == null || !context.mounted) return;
    final extrasTotal =
        customization.extras.fold(0.0, (sum, extra) => sum + extra.unitPrice);
    final pricedSize = customization.size.copyWith(
      price: customization.size.price + extrasTotal,
      maxPrice: customization.size.maxPrice + extrasTotal,
    );
    cart.addItemDirect(
      productId: product.id,
      productName: product.nameAr,
      size: pricedSize,
      extras: customization.extras,
      quantity: customization.quantity,
      weightGrams: customization.weightGrams,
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
              final isNetwork =
                  lUrl.startsWith('http://') || lUrl.startsWith('https://');
              if (!isNetwork) return const SizedBox.shrink();
              return Positioned(
                // Sits behind the header bar. Kept short enough that it stays
                // hidden now the bar is slim — at its old 8+44 it poked out
                // below the bar and read as a stray duplicate logo.
                top: 4,
                right: 8,
                child: FloatingImage(
                  imageUrl: lUrl,
                  width: 34,
                  height: 34,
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
                    final name = p.restaurant?.displayName ?? 'القائمة';
                    return Container(
                      width: double.infinity,
                      // Slim bar: just tall enough for the logo, the name and
                      // the search button, with no incidental chrome height.
                      padding:
                          const EdgeInsetsDirectional.fromSTEB(14, 5, 6, 5),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            CustomerColors.surfaceContainerLow,
                            CustomerColors.surfaceContainer,
                          ],
                        ),
                        border: Border(
                          bottom: BorderSide(
                            color: CustomerColors.outline.withAlpha(32),
                          ),
                        ),
                      ),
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
                          // A default IconButton reserves a 48px box, which was
                          // setting the bar's height on its own. Constrain it to
                          // a 36px tap target — still comfortable, no longer the
                          // tallest thing in the row.
                          IconButton(
                            onPressed: _toggleSearch,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            tooltip: _searchOpen ? 'إغلاق البحث' : 'بحث',
                            icon: Icon(
                              _searchOpen
                                  ? Icons.close_rounded
                                  : Icons.search_rounded,
                              color: CustomerColors.onSurface,
                              size: 22,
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
        size: 32,
      );
    }
    if (logoUrl.contains(',')) {
      try {
        final bytes = base64Decode(logoUrl.split(',').last);
        return Image.memory(
          bytes,
          height: 32,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Icon(
            Icons.restaurant_rounded,
            size: 26,
            color: CustomerColors.primary.withAlpha(120),
          ),
        );
      } catch (e) {
        Log.w('RestaurantMenu', '_buildLogo failed', e);
      }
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
                          color: product.isAvailable
                              ? CustomerColors.onSurface
                              : CustomerColors.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: product.isAvailable
                          ? null
                          : Text(
                              'غير متاح حالياً',
                              style: GoogleFonts.getFont(
                                CustomerFonts.bodyFont,
                                fontSize: CustomerFonts.labelSm,
                                fontWeight: FontWeight.w700,
                                color: CustomerColors.error,
                              ),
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
              'imageUrl': c['imageUrl'] ?? '',
            })
        .toList();

    final productsByCategory = <String, List<DisplayProduct>>{};
    for (final product in provider.products) {
      productsByCategory.putIfAbsent(product.categoryId, () => []).add(product);
    }
    final visibleCategories = categories
        .where((category) =>
            (productsByCategory[category['id'] as String] ?? []).isNotEmpty)
        .toList(growable: false);
    final visibleProducts = visibleCategories
        .expand((category) =>
            productsByCategory[category['id'] as String] ??
            const <DisplayProduct>[])
        .toList(growable: false);
    _warmVisibleImageCache(visibleProducts);
    final selectedId = _selectedCategoryId ??
        (visibleCategories.isEmpty
            ? null
            : visibleCategories.first['id'] as String);
    _lastVisibleCategoryId = visibleCategories.isEmpty
        ? null
        : visibleCategories.last['id'] as String;

    return CustomScrollView(
      controller: _mainScrollController,
      slivers: [
        if (provider.restaurant?.announcementEnabled == true &&
            (provider.restaurant?.announcementText?.trim().isNotEmpty ?? false))
          SliverToBoxAdapter(
            child: AnnouncementTicker(
              text: provider.restaurant!.announcementText!.trim(),
              direction: provider.restaurant!.announcementDirection,
            ),
          ),
        // NOTE: the "orders paused" notice lives in the header row now
        // (compact pill beside the logo/name) — no banner sliver here.

        // Carousel — scrolls away
        SliverToBoxAdapter(
          child:
              _hasActiveOffers ? const OfferCarousel() : const ImageCarousel(),
        ),

        // Category bar — sticky (pinned to top after scrolling past carousel)
        SliverPersistentHeader(
          delegate: _CategoryBarDelegate(
            categories: visibleCategories,
            selectedId: selectedId,
            scrollController: _categoryScrollController,
            onSelect: _goToCategory,
            chipKeyFor: _chipKeyFor,
          ),
          pinned: true,
        ),

        // Products
        if (visibleCategories.isEmpty)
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
        else ...[
          // The global "اختار اللي على مزاجك" strip was removed: every category
          // now carries its own header with name, icon and count, so a second
          // banner above them was pure vertical cost with nothing to say.
          const SliverToBoxAdapter(child: SizedBox(height: 6)),
          for (final category in visibleCategories) ...[
            SliverToBoxAdapter(
              child: _buildCategorySectionHeader(
                key: _sectionKeyFor(category['id'] as String),
                category: category,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final products =
                      productsByCategory[category['id'] as String] ??
                          const <DisplayProduct>[];
                  final crossAxisCount = constraints.crossAxisExtent >= 1500
                      ? 5
                      : constraints.crossAxisExtent >= 1100
                          ? 4
                          : constraints.crossAxisExtent >= 760
                              ? 3
                              : constraints.crossAxisExtent >= 500
                                  ? 2
                                  : 1;
                  return SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) => HorizontalProductCard(
                        product: products[i],
                        canOrder: canOrder,
                        onAdd: () => _onAddToCart(context, products[i]),
                        onTap: () => _onAddToCart(context, products[i]),
                      ),
                      childCount: products.length,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      mainAxisExtent: HorizontalProductCard.height,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                    ),
                  );
                },
              ),
            ),
          ],
        ],

        const SliverToBoxAdapter(child: SizedBox(height: 80)),
      ],
    );
  }

  Widget _buildCategorySectionHeader({
    required Key key,
    required Map<String, dynamic> category,
  }) {
    final imageUrl = (category['imageUrl'] as String? ?? '').trim();
    final label =
        (category['nameAr'] as String? ?? category['name'] as String? ?? '')
            .trim();
    return Container(
      key: key,
      padding: const EdgeInsetsDirectional.fromSTEB(18, 20, 18, 10),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: CustomerColors.primary.withAlpha(18),
              shape: BoxShape.circle,
              border: Border.all(color: CustomerColors.primary.withAlpha(60)),
            ),
            clipBehavior: Clip.antiAlias,
            child: imageUrl.isEmpty
                ? const Icon(Icons.restaurant_menu_rounded,
                    size: 20, color: CustomerColors.primary)
                : Image.network(
                    UrlHelper.fixImageUrl(imageUrl),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.restaurant_menu_rounded,
                      size: 20,
                      color: CustomerColors.primary,
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.getFont(
                CustomerFonts.displayFont,
                fontSize: CustomerFonts.titleSm,
                fontWeight: FontWeight.w800,
                color: CustomerColors.onSurface,
              ),
            ),
          ),
        ],
      ),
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
  final GlobalKey Function(String categoryId) chipKeyFor;

  const _CategoryBarDelegate({
    required this.categories,
    required this.selectedId,
    required this.scrollController,
    required this.onSelect,
    required this.chipKeyFor,
  });

  static const double _height = 62.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      height: _height,
      decoration: BoxDecoration(
        color: CustomerColors.bg.withAlpha(245),
        border: Border(
          bottom: BorderSide(color: CustomerColors.outline.withAlpha(25)),
        ),
      ),
      // Fade the leading/trailing edges so a strip that continues past the
      // screen looks like it continues, instead of ending in a hard cut.
      child: ShaderMask(
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.transparent,
            Colors.black,
            Colors.black,
            Colors.transparent,
          ],
          stops: [0.0, 0.035, 0.965, 1.0],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: SingleChildScrollView(
          controller: scrollController,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          // A Row rather than ListView.builder: the builder recycles chips that
          // scroll out of view, and a recycled chip has no BuildContext for
          // Scrollable.ensureVisible to target — which is precisely the chip we
          // need to reach when the reader has scrolled far down the menu.
          // Category counts are small, so building them all is cheap.
          child: Row(
            children: [
              for (var i = 0; i < categories.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _buildChip(categories[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChip(Map<String, dynamic> category) {
    final catId = category['id'] as String? ?? '';
    final isSelected = selectedId == catId;
    final imageUrl = (category['imageUrl'] as String? ?? '').trim();
    final label =
        (category['nameAr'] as String? ?? category['name'] as String? ?? '');

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: GestureDetector(
        key: catId.isEmpty ? null : chipKeyFor(catId),
        onTap: () => onSelect(catId),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? CustomerColors.primary
                : CustomerColors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusXl),
            border: Border.all(
              color: isSelected
                  ? CustomerColors.primary
                  : CustomerColors.outline.withAlpha(40),
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: CustomerColors.primary.withAlpha(70),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (imageUrl.isNotEmpty) ...[
                  ClipOval(
                    child: Image.network(
                      UrlHelper.fixImageUrl(imageUrl),
                      width: 26,
                      height: 26,
                      fit: BoxFit.cover,
                      // Collapse the gap too when the image fails, otherwise the
                      // label sits 6px off-centre from its neighbours.
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? CustomerColors.onPrimary
                        : CustomerColors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _CategoryBarDelegate oldDelegate) =>
      oldDelegate.selectedId != selectedId ||
      // Compare identity, not just length: renaming a category or swapping its
      // image leaves the count unchanged but must still repaint the strip.
      !identical(oldDelegate.categories, categories);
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
                    item.extras
                        .map((e) => e.quantity > 1
                            ? '${e.extraName} ×${e.quantity}'
                            : e.extraName)
                        .join(', '),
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
