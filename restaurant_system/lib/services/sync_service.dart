import 'package:flutter/foundation.dart';

/// Sync service is disabled — backend does not expose /api/sync/* endpoints.
/// All data is fetched directly from the regular API routes.
class SyncService {
  static void configure({String? token, String? restaurantSlug}) {
    debugPrint('SyncService.configure disabled');
  }

  static void startPeriodicSync({String? token, String? restaurantSlug}) {
    debugPrint('SyncService.startPeriodicSync disabled');
  }

  static Future<bool> performInitialSync(String restaurantSlug, String token) async {
    debugPrint('SyncService.performInitialSync disabled');
    return false;
  }

  static Future<bool> trySync() async => false;

  static void stop() {}
}
