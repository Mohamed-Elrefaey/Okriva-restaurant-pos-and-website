import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/widgets/menu/menu_grid.dart';
import 'package:restaurant_system/providers/pos_provider.dart';

class MenuPanel extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final isShiftActive = context.watch<PosProvider>().hasActiveShift;
    final productsProvider = context.watch<ProductsProvider>();
    final displayCategories = categories.isNotEmpty ? categories : productsProvider.categories;
    final displayProducts = products.isNotEmpty ? products : productsProvider.products;
    final displayLoading = isLoading || productsProvider.isLoading;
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
        Expanded(
          child: MenuGrid(
            categories: displayCategories,
            products: displayProducts,
            isLoading: displayLoading,
            showSearch: true,
            crossAxisCount: 2,
            childAspectRatio: 0.95,
            canOrder: true,
            isShiftActive: isShiftActive,
          ),
        ),
      ],
    );
  }
}
