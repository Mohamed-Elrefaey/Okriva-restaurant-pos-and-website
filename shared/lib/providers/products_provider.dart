import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../utils/log.dart';
import '../widgets/menu/catalog_image_cache.dart';

class ProductsProvider extends ChangeNotifier {
  final ApiService _apiService;
  AuthProvider _authProvider;
  List<Product> _products = [];
  List<Category> _categories = [];
  bool _isLoading = false;
  bool _isOffline = false;
  String? _error;
  Future<void>? _loadFuture;

  ProductsProvider(this._apiService, this._authProvider) {
    _authProvider.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    if (_authProvider.isLoggedIn) {
      loadData(preferLocal: true);
    }
  }

  void updateAuthProvider(AuthProvider authProvider) {
    if (identical(_authProvider, authProvider)) return;
    _authProvider.removeListener(_onAuthChanged);
    _authProvider = authProvider;
    _authProvider.addListener(_onAuthChanged);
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

  Future<void> loadData({bool preferLocal = false}) async {
    final running = _loadFuture;
    if (running != null) return running;

    final operation = _loadData(preferLocal: preferLocal);
    _loadFuture = operation;
    try {
      await operation;
    } finally {
      if (identical(_loadFuture, operation)) {
        _loadFuture = null;
      }
    }
  }

  Future<void> _loadData({required bool preferLocal}) async {
    _isLoading = true;
    _error = null;
    _isOffline = false;
    notifyListeners();

    // The POS must remain usable while the server is slow but the device still
    // reports an internet connection. Always publish SQLite data first.
    await _loadFromLocalCache();
    final hasLocalCatalog = _categories.isNotEmpty || _products.isNotEmpty;
    if (hasLocalCatalog) {
      _isLoading = false;
      notifyListeners();
    }

    try {
      final results = await Future.wait([
        _apiService.getCategories(),
        _apiService.getProducts(),
      ]).timeout(const Duration(seconds: 8));
      final serverCategories = results[0] as List<Category>;
      final serverProducts = results[1] as List<Product>;

      // Never let a transient empty/partial response erase a usable catalog.
      //
      // The two calls are made together with a shared 8 second timeout, so one
      // can arrive while the other does not — 166 products take longer than 10
      // categories. Whichever half is missing, the answer is incomplete and
      // must not be written over what the device already has.
      if (serverCategories.isEmpty && serverProducts.isEmpty) {
        throw StateError('Received an empty catalog from the server');
      }
      if (serverProducts.isNotEmpty && serverCategories.isEmpty) {
        throw StateError('Received products without their categories');
      }
      // The gap that actually bit: categories arrived, products did not, both
      // guards passed, and the save then cleared every product on the till.
      if (serverCategories.isNotEmpty && serverProducts.isEmpty) {
        throw StateError('Received categories without any products');
      }

      _categories = serverCategories;
      Log.d('Products',
          'ProductsProvider: loaded ${_categories.length} categories from server');
      final validCategoryIds = _categories.map((c) => c.id).toSet();
      _products = serverProducts
          .where((p) => validCategoryIds.contains(p.categoryId))
          .toList();
      // SQLite data is published first for an instant startup. Once the server
      // answers successfully, clear that temporary offline state.
      _isOffline = false;
      Log.d('Products',
          'ProductsProvider: loaded ${_products.length} products from server');

      // Persist to local cache for offline use
      await _saveToLocalCache(serverCategories, serverProducts);

      // Pull the pictures down too, while there is still a connection. The
      // catalog rows only carry URLs, so without this an image reached the
      // machine solely because someone scrolled its tile into view — and the
      // first offline shift showed blanks for everything nobody had looked at.
      unawaited(_prefetchCatalogImages());
    } catch (e) {
      _error = e.toString();
      Log.e('Products',
          'ProductsProvider: server failed, falling back to local cache: $e');
      if (!hasLocalCatalog) {
        await _loadFromLocalCache();
      }
    }

    _isLoading = false;
    notifyListeners();
  }

  /// Download any catalog image this machine does not already hold.
  ///
  /// Keyed the same way the menu widget asks for them, so a product without
  /// its own picture shares the one copy of its category's.
  Future<void> _prefetchCatalogImages() async {
    final entries = <String, String>{};
    for (final category in _categories) {
      final url = category.imageUrl?.trim() ?? '';
      if (url.isNotEmpty) entries['category_${category.id}'] = url;
    }
    for (final product in _products) {
      final url = product.imageUrl?.trim() ?? '';
      if (url.isNotEmpty) entries['product_${product.id}'] = url;
    }
    await CatalogImageCache.prefetch(entries);
  }

  Future<void> _saveToLocalCache(
      List<Category> categories, List<Product> products) async {
    try {
      final rid = await _resolveCatalogId();
      if (rid == null || rid.isEmpty) return;

      final catMaps = categories.map((c) => c.toJson()).toList();
      final prodMaps = products.map((p) => p.toJson()).toList();

      await OfflineDatabaseService.syncCategories(catMaps, rid);
      await OfflineDatabaseService.syncProducts(prodMaps, rid);

      Log.d('Products',
          'ProductsProvider: cached ${categories.length} categories, ${products.length} products');
    } catch (e) {
      // Loud on purpose: a failed cache write leaves the offline catalog
      // frozen at whatever it already held, which looks like nothing is wrong
      // until the connection drops.
      Log.e('Products', 'ProductsProvider: cache save failed: $e');
    }
  }

  Future<void> _loadFromLocalCache() async {
    try {
      final ids = await _resolveCatalogIds();
      if (ids.isEmpty) {
        Log.d('Products',
            'ProductsProvider: cannot load from cache — no restaurantId');
        return;
      }

      List<Map<String, dynamic>> dbCatRows = const [];
      List<Map<String, dynamic>> dbProdRows = const [];
      for (final id in ids) {
        final categories = await OfflineDatabaseService.getCategories(id);
        final products = await OfflineDatabaseService.getProducts(id);
        if (categories.isNotEmpty || products.isNotEmpty) {
          dbCatRows = categories;
          dbProdRows = products;
          break;
        }
      }

      if (dbCatRows.isEmpty && dbProdRows.isEmpty) {
        Log.d('Products', 'ProductsProvider: local cache is empty');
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
          sizesByProduct
              .putIfAbsent(row['product_id'] as String, () => [])
              .add(row);
        }

        final extraRows = await db.rawQuery('''
          SELECT e.*, r.product_id FROM global_extra e
          JOIN product_extra_relation r ON e.id = r.extra_id
          WHERE r.product_id IN ($placeholders)
        ''', productIds);
        for (final row in extraRows) {
          extrasByProduct
              .putIfAbsent(row['product_id'] as String, () => [])
              .add(row);
        }
      }

      // Convert DB rows back to model instances
      _categories = dbCatRows
          .map((row) => Category.fromJson({
                'id': row['id'],
                'name': row['name'],
                'nameAr': row['name_ar'] ?? row['name'],
                'description': row['description'],
                'imageUrl': row['image_url'],
                'orderIndex': row['order_index'] ?? 0,
                'isActive': (row['is_active'] as int?) == 1,
                'showOnWeb': (row['show_on_web'] as int? ?? 1) == 1,
                'createdAt': DateTime.now().toIso8601String(),
                'updatedAt': row['updated_at'] != null
                    ? DateTime.fromMillisecondsSinceEpoch(
                            row['updated_at'] as int)
                        .toIso8601String()
                    : DateTime.now().toIso8601String(),
              }))
          .toList();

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
          'type': (row['type'] as String?)?.toUpperCase() == 'WEIGHT'
              ? 'weight'
              : 'fixed',
          'categoryId': row['category_id'],
          'isActive': (row['is_active'] as int?) == 1,
          'isAvailable': (row['is_available'] as int?) == 1,
          'showOnWeb': (row['show_on_web'] as int? ?? 1) == 1,
          'price': (row['price'] as num?)?.toDouble() ?? 0.0,
          'cost': 0.0,
          'prepTime': 15,
          'sizes': sizes
              .map((s) => <String, dynamic>{
                    'id': s['id'],
                    'productId': s['product_id'],
                    'name': s['name'],
                    'nameAr': s['name_ar'] ?? s['name'],
                    'price': (s['price'] as num?)?.toDouble() ?? 0.0,
                    'sku': s['sku'],
                    'prepTime': s['prep_time'] ?? 15,
                    'isAvailable': (s['is_available'] as int?) == 1,
                    'showOnWeb': (s['show_on_web'] as int? ?? 1) == 1,
                  })
              .toList(),
          'extras': extras
              .map((e) => <String, dynamic>{
                    'id': e['id'],
                    'name': e['name'],
                    'nameAr': e['name_ar'] ?? e['name'],
                    'description': e['description'],
                    'price': (e['price'] as num?)?.toDouble() ?? 0.0,
                    'isActive': (e['is_active'] as int?) == 1,
                    'showOnWeb': (e['show_on_web'] as int? ?? 1) == 1,
                  })
              .toList(),
          'createdAt': DateTime.now().toIso8601String(),
          'updatedAt': row['updated_at'] != null
              ? DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int)
                  .toIso8601String()
              : DateTime.now().toIso8601String(),
        });
      }).toList();

      _isOffline = true;
      Log.d('Products',
          'ProductsProvider: loaded ${_categories.length} categories, ${_products.length} products from local cache (offline)');
    } catch (e) {
      Log.e('Products', 'ProductsProvider: local cache load failed: $e');
      _error = 'فشل تحميل البيانات من التخزين المحلي';
    }
  }

  /// The local restaurant row's id.
  ///
  /// The signed-in user's restaurantId is only trusted when a row with that id
  /// actually exists here. It can be the server's id for the restaurant, or —
  /// on an offline login — the branch id, and neither is necessarily a row in
  /// the local restaurant table. Handing an id that is not there to a write
  /// fails the foreign key and loses the whole sync.
  Future<String?> _resolveRestaurantId() async {
    try {
      final db = await OfflineDatabaseService.database;
      final fromAuth = _authProvider.currentUser?.restaurantId;
      if (fromAuth != null && fromAuth.isNotEmpty) {
        final match = await db.query('restaurant',
            columns: ['id'], where: 'id = ?', whereArgs: [fromAuth], limit: 1);
        if (match.isNotEmpty) return fromAuth;
        Log.w(
            'Products',
            'restaurantId "$fromAuth" from the session is not a local '
                'restaurant row — using the local one instead');
      }
      final rows = await db.query('restaurant', columns: ['id'], limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (e) {
      Log.w('Products', '_resolveRestaurantId failed', e);
    }
    return null;
  }

  /// The id catalog rows are *written* under.
  ///
  /// Deliberately not the first entry of [_resolveCatalogIds]: that list is
  /// ordered for reading, and it starts with the branch id. Writing under the
  /// branch id fails outright — category.restaurant_id and product.restaurant_id
  /// are foreign keys onto the restaurant table, and a branch is not a row in
  /// it. Every sync therefore ended in
  /// "cache save failed: FOREIGN KEY constraint failed", leaving the offline
  /// catalog frozen at whatever it held before — which is why image URLs never
  /// reached it and the tills showed icons with no connection.
  Future<String?> _resolveCatalogId() async {
    final restaurantId = await _resolveRestaurantId();
    if (restaurantId != null && restaurantId.isNotEmpty) return restaurantId;
    // Nothing in the restaurant table yet: fall back to whichever id already
    // holds rows, so a device that has been writing under some other key keeps
    // using it rather than splitting the catalog in two.
    final cached = await _cachedCatalogIds();
    return cached.isEmpty ? null : cached.first;
  }

  /// Catalog rows are branch-scoped. Keep restaurant ID as a fallback for
  /// caches created by older POS builds, and the ids actually present in
  /// SQLite as a last resort.
  ///
  /// That last resort is what keeps the POS usable offline. Both of the
  /// preferred ids come from the signed-in user, and a PIN login served from
  /// the local cache can restore a user whose branchId never made it into the
  /// cache. The catalog was then sitting in SQLite under a key nobody asked
  /// for, and the cashier got an empty menu until the device reached the
  /// server again — the one moment it should not have needed to.
  ///
  /// Reading whatever the device already stored cannot show the wrong
  /// catalog: this database only ever holds branches this POS has synced.
  Future<List<String>> _resolveCatalogIds() async {
    final ids = <String>[];
    final branchId = _authProvider.currentUser?.branchId;
    if (branchId != null && branchId.isNotEmpty) ids.add(branchId);
    final restaurantId = await _resolveRestaurantId();
    if (restaurantId != null &&
        restaurantId.isNotEmpty &&
        !ids.contains(restaurantId)) {
      ids.add(restaurantId);
    }
    for (final id in await _cachedCatalogIds()) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  /// Every id that actually has catalog rows in SQLite, most-populated first.
  ///
  /// Ordering by row count matters when an older build left a stray key
  /// behind: the real catalog wins over a remnant holding one or two rows.
  Future<List<String>> _cachedCatalogIds() async {
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.rawQuery(
        'SELECT restaurant_id AS id, COUNT(*) AS n FROM product '
        'WHERE restaurant_id IS NOT NULL GROUP BY restaurant_id '
        'UNION ALL '
        'SELECT restaurant_id AS id, COUNT(*) AS n FROM category '
        'WHERE restaurant_id IS NOT NULL GROUP BY restaurant_id',
      );
      final totals = <String, int>{};
      for (final row in rows) {
        final id = row['id'] as String?;
        if (id == null || id.isEmpty) continue;
        totals[id] = (totals[id] ?? 0) + ((row['n'] as int?) ?? 0);
      }
      final ordered = totals.keys.toList()
        ..sort((a, b) => totals[b]!.compareTo(totals[a]!));
      return ordered;
    } catch (e) {
      Log.w('Products', '_cachedCatalogIds failed', e);
      return const [];
    }
  }

  List<Product> getProductsByCategory(String categoryId) {
    return _products
        .where((p) => p.categoryId == categoryId && p.isAvailable)
        .toList();
  }

  Product? getProduct(String id) {
    try {
      return _products.firstWhere((p) => p.id == id);
    } catch (e) {
      return null;
    }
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
