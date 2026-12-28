import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/services/api_service.dart';

class MenuProvider extends ChangeNotifier {
  final ApiService _apiService;
  List<Product> _products = [];
  List<Category> _categories = [];
  String _searchQuery = '';
  String? _selectedCategoryId;
  bool _isLoading = false;
  String? _error;

  MenuProvider(this._apiService);

  ApiService get apiService => _apiService;

  List<Product> get products => List.unmodifiable(_products);
  List<Category> get categories => List.unmodifiable(_categories);
  String get searchQuery => _searchQuery;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get selectedCategoryId => _selectedCategoryId;
  bool get hasCategories => _categories.isNotEmpty;

  List<Product> get filteredProducts {
    var result = _products.where((p) => p.isAvailable && p.isActive);
    if (_selectedCategoryId != null && _selectedCategoryId!.isNotEmpty) {
      result = result.where((p) => p.categoryId == _selectedCategoryId);
    }
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      result = result.where(
        (p) =>
            p.nameAr.toLowerCase().contains(q) ||
            p.name.toLowerCase().contains(q),
      );
    }
    return result.toList();
  }

  List<Product> get popularProducts {
    return _products.where((p) => p.isActive && p.isAvailable).toList();
  }

  List<Product> get newProducts {
    final sorted =
        List<Product>.from(_products.where((p) => p.isActive && p.isAvailable));
    sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return sorted.take(8).toList();
  }

  set searchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void filterByCategory(String? categoryId) {
    _selectedCategoryId = categoryId;
    notifyListeners();
  }

  void selectFirstCategory() {
    if (_categories.isNotEmpty && _selectedCategoryId == null) {
      _selectedCategoryId = _categories.first.id;
      notifyListeners();
    }
  }

  List<Product> getProductsByCategory(String categoryId) {
    return _products
        .where((p) => p.categoryId == categoryId && p.isActive && p.isAvailable)
        .toList();
  }

  List<Category> get categoriesWithProducts {
    return _categories
        .where(
          (c) => _products
              .any((p) => p.categoryId == c.id && p.isActive && p.isAvailable),
        )
        .toList();
  }

  int get totalItems => _products.length;

  Future<void> loadMenu() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        _apiService.getProducts(),
        _apiService.getCategories(),
      ]);
      _products = results[0] as List<Product>;
      _categories = results[1] as List<Category>;

      _categories.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

      if (_categories.isNotEmpty && _selectedCategoryId == null) {
        _selectedCategoryId = _categories.first.id;
      }
    } catch (e) {
      _error = e.toString();
    }

    _isLoading = false;
    notifyListeners();
  }
}
