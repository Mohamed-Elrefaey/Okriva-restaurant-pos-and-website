import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class ProductsProvider extends ChangeNotifier {
  final ApiService _apiService;
  final AuthProvider _authProvider;
  List<Product> _products = [];
  List<Category> _categories = [];
  bool _isLoading = false;
  String? _error;

  ProductsProvider(this._apiService, this._authProvider) {
    _authProvider.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    if (_authProvider.isLoggedIn) {
      loadData();
    }
  }

  @override
  void dispose() {
    _authProvider.removeListener(_onAuthChanged);
    super.dispose();
  }

  String? _currentBranchId;

  List<Product> get products => List.unmodifiable(_products);
  List<Category> get categories => List.unmodifiable(_categories);
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get currentBranchId => _currentBranchId;

  Future<void> loadData({String? branchId, String? restaurantId, bool forceApi = false}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    // Branch-scoped load: local DB first (keyed by branchId), background API sync
    if (branchId != null && branchId.isNotEmpty) {
      _currentBranchId = branchId;
      final rid = restaurantId ?? _authProvider.currentUser?.restaurantId ?? '';

      // Local-first: branch categories/products are stored under branchId as the key
      if (!forceApi) {
        try {
          final localCategories = await OfflineDatabaseService.getCategories(branchId);
          if (localCategories.isNotEmpty) {
            _categories = localCategories.map((c) => Category.fromJson({
              'id': c['id'],
              'name': c['name'],
              'nameAr': c['name_ar'],
              'orderIndex': c['order_index'],
              'isActive': c['is_active'] == 1,
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
            })).toList();
            final localProducts = await OfflineDatabaseService.getProducts(branchId);
            _products = [];
            for (final p in localProducts) {
              final sizes = await OfflineDatabaseService.getProductSizes(p['id']);
              final extras = await OfflineDatabaseService.getProductExtras(p['id']);
              _products.add(Product.fromJson({
                'id': p['id'],
                'name': p['name'],
                'nameAr': p['name_ar'],
                'description': p['description'],
                'imageUrl': p['image_url'],
                'type': p['type'],
                'categoryId': p['category_id'],
                'isActive': p['is_active'] == 1,
                'isAvailable': p['is_available'] == 1,
                'sizes': sizes.map((s) => {
                  'id': s['id'],
                  'productId': s['product_id'],
                  'name': s['name'],
                  'nameAr': s['name_ar'],
                  'price': s['price'],
                  'sku': s['sku'],
                  'prepTime': s['prep_time'],
                }).toList(),
                'extras': extras.map((e) => {
                  'id': e['id'],
                  'name': e['name'],
                  'nameAr': e['name_ar'],
                  'price': e['price'],
                  'isActive': e['is_active'] == 1,
                  'createdAt': DateTime.now().toIso8601String(),
                  'updatedAt': DateTime.now().toIso8601String(),
                }).toList(),
                'createdAt': DateTime.now().toIso8601String(),
                'updatedAt': DateTime.now().toIso8601String(),
              }));
            }
            debugPrint('Loaded ${_products.length} branch products from local DB');
            _isLoading = false;
            notifyListeners();
            return;
          }
        } catch (_) {}
      }

      // forceApi=true OR local cache empty — fetch from server directly
      try {
        await _syncFromServer(rid, branchId: branchId);
      } catch (e) {
        _error = e.toString();
      }
      _isLoading = false;
      notifyListeners();
      return;
    }

    // Global fallback: used at startup before a branch is selected
    try {
      final rid = restaurantId ?? _authProvider.currentUser?.restaurantId ?? '';

      if (!forceApi && rid.isNotEmpty) {
        final localCategories = await OfflineDatabaseService.getCategories(rid);

        if (localCategories.isNotEmpty) {
          _categories = localCategories.map((c) => Category.fromJson({
            'id': c['id'],
            'name': c['name'],
            'nameAr': c['name_ar'],
            'orderIndex': c['order_index'],
            'isActive': c['is_active'] == 1,
            'createdAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
          })).toList();

          final localProducts = await OfflineDatabaseService.getProducts(rid);
          _products = [];
          for (final p in localProducts) {
            final sizes = await OfflineDatabaseService.getProductSizes(p['id']);
            final extras = await OfflineDatabaseService.getProductExtras(p['id']);
            _products.add(Product.fromJson({
              'id': p['id'],
              'name': p['name'],
              'nameAr': p['name_ar'],
              'description': p['description'],
              'imageUrl': p['image_url'],
              'type': p['type'],
              'categoryId': p['category_id'],
              'isActive': p['is_active'] == 1,
              'isAvailable': p['is_available'] == 1,
              'sizes': sizes.map((s) => {
                'id': s['id'],
                'productId': s['product_id'],
                'name': s['name'],
                'nameAr': s['name_ar'],
                'price': s['price'],
                'sku': s['sku'],
                'prepTime': s['prep_time'],
              }).toList(),
              'extras': extras.map((e) => {
                'id': e['id'],
                'name': e['name'],
                'nameAr': e['name_ar'],
                'price': e['price'],
                'isActive': e['is_active'] == 1,
                'createdAt': DateTime.now().toIso8601String(),
                'updatedAt': DateTime.now().toIso8601String(),
              }).toList(),
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
            }));
          }

          debugPrint('Loaded ${_products.length} products from local DB');
          _isLoading = false;
          notifyListeners();
          return;
        }
      }

      debugPrint('Loading products from API (global)...');
      await _syncFromServer(rid);
    } catch (e) {
      _error = e.toString();
    }

    if (_isLoading) {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _syncFromServer(String restaurantId, {String? branchId}) async {
    try {
      final List<Category> serverCategories;
      final List<Product> serverProducts;

      if (branchId != null && branchId.isNotEmpty) {
        // Branch-scoped: fetch and persist under branchId so screens work offline
        serverCategories = await _apiService.getBranchCategories(branchId);
        serverProducts = await _apiService.getBranchProducts(branchId);
        await OfflineDatabaseService.syncCategories(
          serverCategories.map((c) => c.toJson()).toList(),
          branchId,
        );
        await OfflineDatabaseService.syncProducts(
          serverProducts.map((p) => p.toJson()).toList(),
          branchId,
        );
        debugPrint('Branch sync: loaded ${serverProducts.length} products for branch $branchId');
      } else {
        // Global fallback: cache in offline DB for POS use
        serverCategories = await _apiService.getCategories();
        serverProducts = await _apiService.getProducts();
        if (restaurantId.isNotEmpty) {
          await OfflineDatabaseService.syncCategories(
            serverCategories.map((c) => c.toJson()).toList(),
            restaurantId,
          );
          await OfflineDatabaseService.syncProducts(
            serverProducts.map((p) => p.toJson()).toList(),
            restaurantId,
          );
        }
        debugPrint('Global sync: loaded ${serverProducts.length} products');
      }

      _categories = serverCategories;
      final validCategoryIds = _categories.map((c) => c.id).toSet();
      _products = serverProducts.where((p) => validCategoryIds.contains(p.categoryId)).toList();
      notifyListeners();
    } catch (e) {
      debugPrint('Sync failed: $e');
    }
  }

  List<Product> getProductsByCategory(String categoryId) {
    return _products.where((p) => p.categoryId == categoryId && p.isAvailable).toList();
  }

  Product? getProduct(String id) {
    try { return _products.firstWhere((p) => p.id == id); } catch (e) { return null; }
  }

  Future<bool> addProduct(Map<String, dynamic> data) async {
    try {
      final success = await _apiService.createProduct(data);
      if (success) await loadData();
      return success;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> editProduct(String id, Map<String, dynamic> data) async {
    try {
      final success = await _apiService.updateProduct(id, data);
      if (success) await loadData();
      return success;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> removeProduct(String id) async {
    try {
      final success = await _apiService.deleteProduct(id);
      if (success) {
        _products.removeWhere((p) => p.id == id);
        notifyListeners();
      }
      return success;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> addCategory(String branchId, Map<String, dynamic> data) async {
    try {
      await _apiService.createBranchCategory(branchId, data);
      await loadData(branchId: branchId, forceApi: true);
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> editCategory(String branchId, String id, Map<String, dynamic> data) async {
    try {
      await _apiService.updateBranchCategory(branchId, id, data);
      await loadData(branchId: branchId, forceApi: true);
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> removeCategory(String branchId, String id) async {
    try {
      await _apiService.deleteBranchCategory(branchId, id);
      _categories.removeWhere((c) => c.id == id);
      _products.removeWhere((p) => p.categoryId == id);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<List<Area>> loadAreas() async {
    try {
      return await _apiService.getAreas();
    } catch (e) {
      _error = e.toString();
      return [];
    }
  }

  Future<bool> deleteArea(String id) async {
    try {
      return await _apiService.deleteArea(id);
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<Map<String, dynamic>> forceDeleteProduct(String branchId, String productId) async {
    final result = await _apiService.forceDeleteBranchProduct(branchId, productId);
    _products.removeWhere((p) => p.id == productId);
    notifyListeners();
    return result;
  }
}
