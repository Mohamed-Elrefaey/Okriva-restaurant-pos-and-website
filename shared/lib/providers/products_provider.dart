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
  bool _isOffline = false;
  String? _error;

  ProductsProvider(this._apiService, this._authProvider) {
    _authProvider.addListener(_onAuthChanged);
    loadData();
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

  List<Product> get products => List.unmodifiable(_products);
  List<Category> get categories => List.unmodifiable(_categories);
  bool get isLoading => _isLoading;
  bool get isOffline => _isOffline;
  String? get error => _error;

  Future<void> loadData() async {
    _isLoading = true;
    _error = null;
    _isOffline = false;
    notifyListeners();

    try {
      final serverCategories = await _apiService.getCategories();
      final serverProducts = await _apiService.getProducts();

      _categories = serverCategories;
      debugPrint('ProductsProvider: loaded ${_categories.length} categories from server');
      final validCategoryIds = _categories.map((c) => c.id).toSet();
      _products = serverProducts.where((p) => validCategoryIds.contains(p.categoryId)).toList();
      debugPrint('ProductsProvider: loaded ${_products.length} products from server');

      // Persist to local cache for offline use
      await _saveToLocalCache(serverCategories, serverProducts);
    } catch (e) {
      _error = e.toString();
      debugPrint('ProductsProvider: server failed, falling back to local cache: $e');
      await _loadFromLocalCache();
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<void> _saveToLocalCache(List<Category> categories, List<Product> products) async {
    try {
      final rid = await _resolveRestaurantId();
      if (rid == null || rid.isEmpty) return;

      final catMaps = categories.map((c) => c.toJson()).toList();
      final prodMaps = products.map((p) => p.toJson()).toList();

      await OfflineDatabaseService.syncCategories(catMaps, rid);
      await OfflineDatabaseService.syncProducts(prodMaps, rid);

      debugPrint('ProductsProvider: cached ${categories.length} categories, ${products.length} products');
    } catch (e) {
      debugPrint('ProductsProvider: cache save failed: $e');
    }
  }

  Future<void> _loadFromLocalCache() async {
    try {
      final rid = await _resolveRestaurantId();
      if (rid == null || rid.isEmpty) {
        debugPrint('ProductsProvider: cannot load from cache — no restaurantId');
        return;
      }

      final dbCatRows = await OfflineDatabaseService.getCategories(rid);
      final dbProdRows = await OfflineDatabaseService.getProducts(rid);

      if (dbCatRows.isEmpty && dbProdRows.isEmpty) {
        debugPrint('ProductsProvider: local cache is empty');
        return;
      }

      // Batch-load sizes and extras for all products
      final productIds = dbProdRows.map((r) => r['id'] as String).toList();
      final Map<String, List<Map<String, dynamic>>> sizesByProduct = {};
      final Map<String, List<Map<String, dynamic>>> extrasByProduct = {};

      if (productIds.isNotEmpty) {
        final db = await OfflineDatabaseService.database;
        final placeholders = productIds.map((_) => '?').join(',');

        final sizeRows = await db.rawQuery(
          'SELECT * FROM product_size WHERE product_id IN ($placeholders)',
          productIds,
        );
        for (final row in sizeRows) {
          sizesByProduct.putIfAbsent(row['product_id'] as String, () => []).add(row);
        }

        final extraRows = await db.rawQuery('''
          SELECT e.*, r.product_id FROM global_extra e
          JOIN product_extra_relation r ON e.id = r.extra_id
          WHERE r.product_id IN ($placeholders)
        ''', productIds);
        for (final row in extraRows) {
          extrasByProduct.putIfAbsent(row['product_id'] as String, () => []).add(row);
        }
      }

      // Convert DB rows back to model instances
      _categories = dbCatRows.map((row) => Category.fromJson({
        'id': row['id'],
        'name': row['name'],
        'nameAr': row['name_ar'] ?? row['name'],
        'description': row['description'],
        'orderIndex': row['order_index'] ?? 0,
        'isActive': (row['is_active'] as int?) == 1,
        'createdAt': DateTime.now().toIso8601String(),
        'updatedAt': row['updated_at'] != null
            ? DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int).toIso8601String()
            : DateTime.now().toIso8601String(),
      })).toList();

      _products = dbProdRows.map((row) {
        final pid = row['id'] as String;
        final sizes = sizesByProduct[pid] ?? [];
        final extras = extrasByProduct[pid] ?? [];

        return Product.fromJson({
          'id': row['id'],
          'name': row['name'],
          'nameAr': row['name_ar'] ?? row['name'],
          'description': row['description'],
          'imageUrl': row['image_url'],
          'type': (row['type'] as String?)?.toUpperCase() == 'WEIGHT' ? 'weight' : 'fixed',
          'categoryId': row['category_id'],
          'isActive': (row['is_active'] as int?) == 1,
          'isAvailable': (row['is_available'] as int?) == 1,
          'price': (row['price'] as num?)?.toDouble() ?? 0.0,
          'cost': 0.0,
          'prepTime': 15,
          'sizes': sizes.map((s) => <String, dynamic>{
            'id': s['id'],
            'productId': s['product_id'],
            'name': s['name'],
            'nameAr': s['name_ar'] ?? s['name'],
            'price': (s['price'] as num?)?.toDouble() ?? 0.0,
            'sku': s['sku'],
            'prepTime': s['prep_time'] ?? 15,
            'isAvailable': (s['is_available'] as int?) == 1,
          }).toList(),
          'extras': extras.map((e) => <String, dynamic>{
            'id': e['id'],
            'name': e['name'],
            'nameAr': e['name_ar'] ?? e['name'],
            'description': e['description'],
            'price': (e['price'] as num?)?.toDouble() ?? 0.0,
            'isActive': (e['is_active'] as int?) == 1,
          }).toList(),
          'createdAt': DateTime.now().toIso8601String(),
          'updatedAt': row['updated_at'] != null
              ? DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int).toIso8601String()
              : DateTime.now().toIso8601String(),
        });
      }).toList();

      _isOffline = true;
      debugPrint('ProductsProvider: loaded ${_categories.length} categories, ${_products.length} products from local cache (offline)');
    } catch (e) {
      debugPrint('ProductsProvider: local cache load failed: $e');
      _error = 'فشل تحميل البيانات من التخزين المحلي';
    }
  }

  Future<String?> _resolveRestaurantId() async {
    final fromAuth = _authProvider.currentUser?.restaurantId;
    if (fromAuth != null && fromAuth.isNotEmpty) return fromAuth;
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query('restaurant', columns: ['id'], limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (_) {}
    return null;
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

  Future<bool> addCategory(Map<String, dynamic> data) async {
    try {
      await _apiService.createCategory(data);
      await loadData();
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> editCategory(String id, Map<String, dynamic> data) async {
    try {
      await _apiService.updateCategory(id, data);
      await loadData();
      return true;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }

  Future<bool> removeCategory(String id) async {
    try {
      await _apiService.deleteCategory(id);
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
}
