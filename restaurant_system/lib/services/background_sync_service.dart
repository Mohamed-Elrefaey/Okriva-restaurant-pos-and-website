import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class BackgroundSyncService {
  static bool _isSyncing = false;
  static Timer? _syncTimer;
  static bool _isInitialized = false;
  static StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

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

    debugPrint('Background sync service started (periodic: 5 min)');
  }

  static Future<bool> trySync() async {
    if (_isSyncing) return false;

    final results = await Connectivity().checkConnectivity();
    final hasInternet = results.contains(ConnectivityResult.mobile) ||
        results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet);

    if (!hasInternet) {
      debugPrint('No internet connection, skipping sync');
      return false;
    }

    _isSyncing = true;
    debugPrint('Starting background sync...');

    try {
      await _syncPendingOrders();
      await _fetchNewWebOrders();
      await _syncCatalogUpdates();
      debugPrint('Background sync completed');
      return true;
    } catch (e) {
      debugPrint('Background sync failed: $e');
      return false;
    } finally {
      _isSyncing = false;
    }
  }

  static Future<void> _syncPendingOrders() async {
    final pendingOrders = await OfflineDatabaseService.getPendingOrders();
    if (pendingOrders.isEmpty) return;

    debugPrint('Syncing ${pendingOrders.length} pending orders...');

    final api = RestaurantApiService();

    for (final orderRow in pendingOrders) {
      try {
        final orderData = Map<String, dynamic>.from(orderRow);
        orderData['restaurantId'] = orderRow['restaurant_id'];
        orderData['customerName'] = orderRow['customer_name'];
        orderData['customerPhone'] = orderRow['customer_phone'];
        orderData['deliveryAddress'] = orderRow['delivery_address'];
        orderData['deliveryFee'] = orderRow['delivery_fee'];
        orderData['tableNumber'] = orderRow['table_number'];
        orderData['isPaid'] = orderRow['is_paid'] == 1;
        orderData['isPrinted'] = orderRow['is_printed'] == 1;

        // Get items for this order
        final fullOrder = await OfflineDatabaseService.getOrderById(orderRow['id']);
        if (fullOrder != null) {
          orderData['items'] = fullOrder['items'];
        }

        final result = await api.createOrder(orderData);
        if (result != null) {
          await OfflineDatabaseService.markOrderAsSynced(orderRow['id']);
          debugPrint('Synced order: ${orderRow['id']}');
        }
      } catch (e) {
        debugPrint('Failed to sync order ${orderRow['id']}: $e');
      }
    }
  }

  static Future<void> _fetchNewWebOrders() async {
    final api = RestaurantApiService();
    final restaurantSlug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (restaurantSlug == null) return;

    try {
      final restaurant = await OfflineDatabaseService.getRestaurant(restaurantSlug);
      if (restaurant == null) return;
      final restaurantId = restaurant['id'] as String;

      final webOrders = await api.getPendingWebOrders();
      for (final wo in webOrders) {
        final existing = await OfflineDatabaseService.getOrderById(wo.id);
        if (existing == null) {
          // Map WebOrder data to order table format
          final orderData = wo.toJson();
          orderData['type'] = wo.orderType;
          orderData['restaurantId'] = restaurantId;
          orderData['customerId'] = '';
          orderData['isSynced'] = true;
          orderData['source'] = 'WEB';

          // Map items to order_item format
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
          orderData['items'] = mappedItems;

          await OfflineDatabaseService.saveOrder(orderData);
          debugPrint('Saved new web order: ${wo.orderNumber}');
        }
      }
    } catch (e) {
      debugPrint('Error fetching web orders: $e');
    }
  }

  static Future<void> _syncCatalogUpdates() async {
    final api = RestaurantApiService();

    final restaurantSlug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (restaurantSlug == null) return;

    final restaurant = await OfflineDatabaseService.getRestaurant(restaurantSlug);
    if (restaurant == null) return;
    final restaurantId = restaurant['id'] as String;

    try {
      final products = await api.getProducts();
      if (products.isNotEmpty) {
        final productsJson = products.map((p) => p.toJson()).toList();
        await OfflineDatabaseService.syncProducts(productsJson, restaurantId);
        debugPrint('Updated ${products.length} products');
      }

      final categories = await api.getCategories();
      if (categories.isNotEmpty) {
        final categoriesJson = categories.map((c) => c.toJson()).toList();
        await OfflineDatabaseService.syncCategories(categoriesJson, restaurantId);
        debugPrint('Updated ${categories.length} categories');
      }

      await OfflineDatabaseService.updateLastSync('catalog');
    } catch (e) {
      debugPrint('Error syncing catalog: $e');
    }
  }

  static void stop() {
    _syncTimer?.cancel();
    _connectivitySubscription?.cancel();
    _isInitialized = false;
  }
}
