import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/widgets/menu/menu_grid.dart';
import 'package:restaurant_system/providers/pos_provider.dart';

final ValueNotifier<bool> posMenuShowImages = ValueNotifier<bool>(false);
const _posMenuShowImagesPreference = 'pos_menu_show_images';

Future<void> setPosMenuShowImages(bool value) async {
  posMenuShowImages.value = value;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_posMenuShowImagesPreference, value);
}

class MenuPanel extends StatefulWidget {
  final List<Category> categories;
  final List<Product> products;
  final bool isLoading;

  const MenuPanel({
    super.key,
    required this.categories,
    required this.products,
    this.isLoading = false,
  });

  @override
  State<MenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends State<MenuPanel> {
  @override
  void initState() {
    super.initState();
    _loadDisplayPreference();
  }

  Future<void> _loadDisplayPreference() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      posMenuShowImages.value =
          prefs.getBool(_posMenuShowImagesPreference) ?? false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isShiftActive = context.watch<PosProvider>().hasActiveShift;
    final productsProvider = context.watch<ProductsProvider>();
    final displayCategories = widget.categories.isNotEmpty
        ? widget.categories
        : productsProvider.categories;
    final displayProducts = widget.products.isNotEmpty
        ? widget.products
        : productsProvider.products;
    final displayLoading = widget.isLoading || productsProvider.isLoading;
    return Column(
      children: [
        if (productsProvider.isOffline)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: Colors.orange.shade100,
            child: Row(
              children: [
                Icon(Icons.cloud_off, size: 16, color: Colors.orange.shade800),
                const SizedBox(width: 8),
                Text(
                  'وضع غير متصل — البيانات من التخزين المحلي',
                  style: TextStyle(color: Colors.orange.shade900, fontSize: 12),
                ),
              ],
            ),
          ),
        if (Theme.of(context).platform == TargetPlatform.fuchsia)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                const Text('عرض صور المنتجات', style: TextStyle(fontSize: 12)),
                Switch.adaptive(
                  value: posMenuShowImages.value,
                  onChanged: setPosMenuShowImages,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ],
            ),
          ),
        Expanded(
          child: ValueListenableBuilder<bool>(
            valueListenable: posMenuShowImages,
            builder: (context, showImages, _) => MenuGrid(
              categories: displayCategories,
              products: displayProducts,
              isLoading: displayLoading,
              showSearch: true,
              crossAxisCount: 2,
              childAspectRatio: 0.95,
              canOrder: true,
              isShiftActive: isShiftActive,
              showImages: showImages,
            ),
          ),
        ),
      ],
    );
  }
}
