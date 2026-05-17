import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/widgets/menu/menu_grid.dart';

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
    return MenuGrid(
      categories: categories,
      products: products,
      isLoading: isLoading,
      showSearch: true,
      crossAxisCount: 2,
      childAspectRatio: 0.95,
      canOrder: true,
    );
  }
}
