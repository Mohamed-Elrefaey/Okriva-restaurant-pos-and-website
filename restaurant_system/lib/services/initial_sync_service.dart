import 'package:quickserve_shared/services/offline_database_service.dart';
import 'restaurant_api_service.dart';
import 'sync_service.dart';

class InitialSyncService {
  static bool _isSyncing = false;

  static bool get isSyncing => _isSyncing;

  static Future<bool> syncAllData(String restaurantSlug, String token) async {
    if (_isSyncing) return false;
    _isSyncing = true;

    try {
      final api = RestaurantApiService();
      api.setToken(token);

      final restaurantInfo = await api.getRestaurantBySlug(restaurantSlug);
      if (restaurantInfo == null) {
        _isSyncing = false;
        return false;
      }

      await OfflineDatabaseService.syncRestaurant({
        'id': restaurantInfo.id,
        'slug': restaurantInfo.slug ?? restaurantSlug,
        'name': restaurantInfo.name,
        'nameAr': restaurantInfo.nameAr,
        'isActive': restaurantInfo.isActive,
        'acceptingWebOrders': restaurantInfo.acceptingWebOrders,
        'currentSerialNumber': 0,
      });

      final restaurantId = restaurantInfo.id;

      final categories = await api.getCategories();
      final categoriesJson = categories.map((c) => c.toJson()).toList();
      await OfflineDatabaseService.syncCategories(categoriesJson, restaurantId);

      final products = await api.getProducts();
      final productsJson = products.map((p) => p.toJson()).toList();
      await OfflineDatabaseService.syncProducts(productsJson, restaurantId);

      final extras = await api.getGlobalExtras();
      final extrasJson = extras.map((e) => e.toJson()).toList();
      await OfflineDatabaseService.syncGlobalExtras(extrasJson, restaurantId);

      final areas = await api.getAreas();
      final areasJson = areas.map((a) => a.toJson()).toList();
      await OfflineDatabaseService.syncAreas(areasJson, restaurantId);

      final customers = await api.getCustomers();
      final customersJson = customers.map((c) => c.toJson()).toList();
      await OfflineDatabaseService.syncCustomers(customersJson, restaurantId);

      try {
        final drivers = await api.getBranchDrivers(restaurantId);
        final driversJson = drivers.map((d) => d.toJson()).toList();
        await OfflineDatabaseService.syncDrivers(driversJson, restaurantId);
      } catch (_) {} // driver sync failure is non-fatal

      final users = await api.getUsers();
      final usersJson = users.map((u) => u.toJson()).toList();
      await OfflineDatabaseService.syncUsers(usersJson, restaurantId);

      final orders = await api.getOrders();
      for (final order in orders) {
        await OfflineDatabaseService.saveOrder(order.toJson());
      }
      final serverIds = orders.map((o) => o.id).toSet();
      await OfflineDatabaseService.purgeStaleServerOrders(restaurantId, serverIds);
      SyncService.notifyOrdersChanged();

      await OfflineDatabaseService.updateLastSync('full_sync');

      _isSyncing = false;
      return true;
    } catch (e) {
      _isSyncing = false;
      return false;
    }
  }
}
