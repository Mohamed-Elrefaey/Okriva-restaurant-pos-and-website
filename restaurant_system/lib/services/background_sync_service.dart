import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'catalog/catalog_server_sync.dart';

/// خدمة المزامنة الخلفية — تجلب الطلبات الويب وتحديثات الكتالوج كل 5 دقائق.
/// إرسال التغييرات المحلية للسيرفر يتولاه [SyncService] (كل 10 ثوانٍ).
class BackgroundSyncService {
  static bool _isSyncing = false;
  static Timer? _syncTimer;
  static bool _isInitialized = false;
  static StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  static RestaurantApiService? _api;
  static String? _restaurantSlug;

  /// ضبط مثيل API المشترك الذي يحمل التوكن الصحيح.
  /// Pass [restaurantSlug] so background sync can locate the local restaurant
  /// record even if the SQLite preference was never written (login stores it
  /// only in SharedPreferences).
  static void configure(RestaurantApiService api, {String? restaurantSlug}) {
    _api = api;
    if (restaurantSlug != null && restaurantSlug.isNotEmpty) {
      _restaurantSlug = restaurantSlug;
    }
  }

  /// Update the restaurant slug without changing the API instance.
  /// Called by login_screen after successful authentication.
  static void setRestaurantSlug(String slug) {
    if (slug.isNotEmpty) _restaurantSlug = slug;
  }

  static void startPeriodicSync() {
    if (_isInitialized) return;
    _isInitialized = true;

    _syncTimer = Timer.periodic(const Duration(minutes: 5), (_) async {
      await trySync();
    });

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) async {
      if (results.contains(ConnectivityResult.mobile) ||
          results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet)) {
        await trySync();
      }
    });

    debugPrint('BackgroundSyncService: بدأت (كل 5 دقائق)');
  }

  static Future<bool> trySync() async {
    if (_isSyncing) return false;

    final results = await Connectivity().checkConnectivity();
    final hasInternet = results.contains(ConnectivityResult.mobile) ||
        results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet);

    if (!hasInternet) return false;

    _isSyncing = true;
    try {
      // Web orders: server → POS relay (allowed).
      await _fetchNewWebOrders();
      // Catalog: push local → server (for web customer).
      // Never pull from server — local SQLite is the source of truth.
      CatalogServerSync.pushCatalogToServer().catchError((_) {});
      return true;
    } catch (e) {
      debugPrint('BackgroundSyncService: خطأ $e');
      return false;
    } finally {
      _isSyncing = false;
    }
  }

  static Future<void> _fetchNewWebOrders() async {
    final api = _api;
    if (api == null) return;

    final restaurantSlug = await OfflineDatabaseService.getPreference('last_restaurant_slug') ?? _restaurantSlug;
    if (restaurantSlug == null) return;

    try {
      final restaurant = await OfflineDatabaseService.getRestaurant(restaurantSlug);
      if (restaurant == null) return;
      final restaurantId = restaurant['id'] as String;

      final webOrders = await api.getPendingWebOrders();
      for (final wo in webOrders) {
        final existing = await OfflineDatabaseService.getOrderById(wo.id);
        if (existing != null) continue;

        final mappedItems = wo.items.map((item) => {
          'id': '${wo.id}_${item.productId}',
          'productId': item.productId,
          'productName': item.productName,
          'sizeId': item.sizeId,
          'sizeName': item.sizeName,
          'sizePrice': item.sizePrice,
          'quantity': item.quantity,
          'unitPrice': item.unitPrice,
          'totalPrice': item.totalPrice,
          'notes': null,
          'extras': item.extras.map((e) => {
            'extraId': e.extraId,
            'extraName': e.extraName,
            'quantity': e.quantity,
            'unitPrice': e.unitPrice,
            'totalPrice': e.totalPrice,
          }).toList(),
        }).toList();

        final orderData = wo.toJson();
        orderData['type'] = wo.orderType;
        orderData['restaurantId'] = restaurantId;
        orderData['customerId'] = '';
        orderData['isSynced'] = true;
        orderData['source'] = 'WEB';
        orderData['items'] = mappedItems;

        await OfflineDatabaseService.saveOrder(orderData);
        debugPrint('BackgroundSyncService: حفظ طلب ويب ${wo.orderNumber}');
      }
    } catch (e) {
      debugPrint('BackgroundSyncService: خطأ جلب طلبات الويب $e');
    }
  }

  static Future<void> _syncCatalogUpdates() async {
    final api = _api;
    if (api == null) return;

    final restaurantSlug = await OfflineDatabaseService.getPreference('last_restaurant_slug') ?? _restaurantSlug;
    if (restaurantSlug == null) return;

    final restaurant = await OfflineDatabaseService.getRestaurant(restaurantSlug);
    if (restaurant == null) return;
    final restaurantId = restaurant['id'] as String;

    try {
      final products = await api.getProducts();
      if (products.isNotEmpty) {
        final productsJson = products.map((p) => p.toJson()).toList();
        await OfflineDatabaseService.syncProducts(productsJson, restaurantId);
        debugPrint('BackgroundSyncService: تحديث ${products.length} منتج');
      }

      final categories = await api.getCategories();
      if (categories.isNotEmpty) {
        final categoriesJson = categories.map((c) => c.toJson()).toList();
        await OfflineDatabaseService.syncCategories(categoriesJson, restaurantId);
        debugPrint('BackgroundSyncService: تحديث ${categories.length} فئة');
      }

      final areas = await api.getAreas();
      if (areas.isNotEmpty) {
        final areasJson = areas.map((a) => a.toJson()).toList();
        await OfflineDatabaseService.syncAreas(areasJson, restaurantId);
        debugPrint('BackgroundSyncService: تحديث ${areas.length} منطقة');
      }

      try {
        final customers = await api.getCustomers();
        if (customers.isNotEmpty) {
          final customersJson = customers.map((c) => c.toJson()).toList();
          await OfflineDatabaseService.syncCustomers(customersJson, restaurantId);
          debugPrint('BackgroundSyncService: تحديث ${customers.length} عميل');
        }
      } catch (e) {
        debugPrint('BackgroundSyncService: خطأ مزامنة العملاء $e');
      }

      try {
        final users = await api.getUsers();
        if (users.isNotEmpty) {
          final usersJson = users.map((u) => u.toJson()).toList();
          await OfflineDatabaseService.syncUsers(usersJson, restaurantId);
          debugPrint('BackgroundSyncService: تحديث ${users.length} مستخدم');
        }
      } catch (e) {
        debugPrint('BackgroundSyncService: خطأ مزامنة المستخدمين $e');
      }

      await OfflineDatabaseService.updateLastSync('catalog');
    } catch (e) {
      debugPrint('BackgroundSyncService: خطأ مزامنة الكتالوج $e');
    }
  }

  static void stop() {
    _syncTimer?.cancel();
    _connectivitySubscription?.cancel();
    _isInitialized = false;
  }
}
