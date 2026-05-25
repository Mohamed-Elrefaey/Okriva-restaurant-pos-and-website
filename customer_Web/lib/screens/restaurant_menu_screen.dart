import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/widgets/menu/extras_selection_sheet.dart';
import 'package:quickserve_shared/widgets/menu/product_grid.dart';
import 'package:quickserve_shared/widgets/menu/size_selection_dialog.dart';
import 'package:quickserve_shared/widgets/menu/weight_selection_dialog.dart';
import '../providers/restaurant_menu_provider.dart';
import '../utils/customer_theme.dart';
import '../widgets/cart_badge_button.dart';

class RestaurantMenuScreen extends StatefulWidget {
  final String slug;

  const RestaurantMenuScreen({super.key, required this.slug});

  @override
  State<RestaurantMenuScreen> createState() => _RestaurantMenuScreenState();
}

class _RestaurantMenuScreenState extends State<RestaurantMenuScreen> {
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

  Future<void> _onAddToCart(
      BuildContext context, DisplayProduct product) async {
    if (!product.isAvailable || product.branchPrices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('المنتج غير متوفر')),
      );
      return;
    }

    final cart = context.read<CartProvider>();

    // ── Weight product ───────────────────────────────────────────────────────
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
      _showAddedSnack(context, product.nameAr,
          suffix: '${result.grams.toInt()} جرام');
      return;
    }

    // ── Sized product (multiple sizes) ───────────────────────────────────────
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
      _showAddedSnack(context, product.nameAr, suffix: selectedSize.nameAr);
      return;
    }

    // ── Product with extras ──────────────────────────────────────────────────
    if (product.hasExtras) {
      if (!context.mounted) return;
      // Returns selected extras list (possibly empty) or null if dismissed.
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
      _showAddedSnack(
        context,
        product.nameAr,
        suffix: selectedExtras.isEmpty
            ? null
            : '+${selectedExtras.length} إضافات',
      );
      return;
    }

    // ── Normal product — direct add (no dialog) ──────────────────────────────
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
    _showAddedSnack(context, product.nameAr);
  }

  // Success add-to-cart notifications suppressed — cart icon updates instead.
  void _showAddedSnack(BuildContext context, String name, {String? suffix}) {}

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<CustomerThemeProvider>();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
        title: Consumer<RestaurantMenuProvider>(
          builder: (_, p, __) {
            final logoUrl = p.restaurant?.logoUrl;
            if (logoUrl != null) {
              if (logoUrl.startsWith('http://') || logoUrl.startsWith('https://')) {
                return Image.network(
                  logoUrl,
                  height: 32,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Text(
                    p.restaurant?.displayName ?? 'القائمة',
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }
              if (logoUrl.contains(',')) {
                try {
                  final bytes = base64Decode(logoUrl.split(',').last);
                  return Image.memory(bytes, height: 32, fit: BoxFit.contain);
                } catch (_) {}
              }
            }
            return Text(
              p.restaurant?.displayName ?? 'القائمة',
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        actions: [
          IconButton(
            icon:
                Icon(themeProvider.isDark ? Icons.light_mode : Icons.dark_mode),
            onPressed: themeProvider.toggleTheme,
          ),
          CartBadgeButton(
            onTap: () => context.go('/restaurant/${widget.slug}/checkout'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Consumer<RestaurantMenuProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          if (provider.error != null) {
            return _buildError(provider);
          }

          final restaurant = provider.restaurant;
          if (restaurant == null) {
            return const Center(child: Text('جار التحميل...'));
          }

          // Restaurant fully suspended
          if (!restaurant.hasAnyAcceptingBranch) {
            return _buildSuspended(restaurant.displayName);
          }

          final categories = provider.categories
              .map((c) => DisplayCategory(
                    id: c['id'] ?? '',
                    name: c['name'] ?? '',
                    nameAr: c['nameAr'] ?? c['name'] ?? '',
                  ))
              .toList();

          return ProductGrid(
            products: provider.products,
            categories: categories,
            isMultiBranchMode: provider.isMultiBranchMode,
            canOrder: provider.canOrder,
            minCardWidth: 160,
            childAspectRatio: 0.75,
            onProductTap: (p) => _onAddToCart(context, p),
            onAddToCart: (p) => _onAddToCart(context, p),
          );
        },
      ),
      floatingActionButton: Consumer<CartProvider>(
        builder: (_, cart, __) {
          if (cart.isEmpty) return const SizedBox.shrink();
          return FloatingActionButton.extended(
            onPressed: () => context.go('/restaurant/${widget.slug}/checkout'),
            icon: const Icon(Icons.shopping_cart),
            label: Text(
                '${cart.itemCount} ${cart.itemCount == 1 ? 'صنف' : 'أصناف'} • ${cart.total.toStringAsFixed(0)} ج.م'),
          );
        },
      ),
    );
  }

  Widget _buildSuspended(String restaurantName) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.orange.withAlpha(20),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.pause_circle_outline,
                  size: 80, color: Colors.orange),
            ),
            const SizedBox(height: 24),
            Text(
              restaurantName,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
              'المطعم لا يستقبل طلبات أونلاين حالياً',
              style: TextStyle(fontSize: 16, color: Colors.grey[600]),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'يرجى المحاولة لاحقاً',
              style: TextStyle(fontSize: 13, color: Colors.grey[400]),
            ),
            const SizedBox(height: 32),
            OutlinedButton.icon(
              icon: const Icon(Icons.arrow_back),
              label: const Text('العودة للمطاعم'),
              onPressed: () => context.go('/'),
            ),
          ],
        ),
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
            const Icon(Icons.wifi_off, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              'حدث خطأ في تحميل القائمة',
              style: TextStyle(fontSize: 16, color: Colors.grey[600]),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              icon: const Icon(Icons.refresh),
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
