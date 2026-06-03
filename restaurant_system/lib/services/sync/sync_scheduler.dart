import 'dart:async';
import 'package:flutter/foundation.dart';

import '../catalog/catalog_server_sync.dart';
import '../connectivity_service.dart';
import '../local_auth_service.dart';
import '../restaurant_api_service.dart';
import 'sync_pull_service.dart';
import 'sync_push_service.dart';

/// Drives the buffer-sync loop every 30 seconds while logged in.
///
///   • Every device pushes its unsynced data (orders/shifts/expenses).
///   • Admin devices additionally pull buffered data from all branches.
///   • Catalog is refreshed if it is more than an hour stale.
class SyncScheduler {
  static Timer? _timer;
  static RestaurantApiService? _api;
  static String? _branchId;

  static void configure(
    RestaurantApiService api, {
    String? branchId,
    void Function()? onCatalogSynced,
  }) {
    _api = api;
    if (branchId != null && branchId.isNotEmpty) _branchId = branchId;
    // onCatalogSynced kept for API compatibility but catalog is now local-only
    SyncPushService.configure(api);
    SyncPullService.configure(api);
  }

  static void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _runSync());
    debugPrint('SyncScheduler: started (30s)');
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    debugPrint('SyncScheduler: stopped');
  }

  static Future<void> _runSync() async {
    final api = _api;
    if (api == null) return;
    if (!await ConnectivityService.isOnline()) return;

    try {
      // 1. Push local data to the server buffer.
      await SyncPushService.push();

      // 2. Admin pulls buffered data from all branches.
      if (LocalAuthService.isAdmin) {
        await SyncPullService.pullBufferedData();
      }

      // 3. Push local catalog to server (for web customer — fire-and-forget).
      //    Never pulls from server; local SQLite is always the source of truth.
      CatalogServerSync.pushCatalogToServer().catchError((_) {});
    } catch (e) {
      debugPrint('SyncScheduler: sync cycle error: $e');
    }
  }
}
