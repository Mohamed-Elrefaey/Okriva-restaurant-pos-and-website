import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

import '../connectivity_service.dart';
import '../local_database.dart';
import '../restaurant_api_service.dart';

/// Coordinates catalog (categories + products + extras) between the server
/// and the local SQLite cache.
///
/// Rules:
///   • Reads ALWAYS come from local SQLite (offline-first).
///   • Server is the source of truth — `syncFromServer` pulls + replaces local.
///   • If the server is unreachable, local data is used silently (no error UI).
class CatalogService {
  static bool _isSyncing = false;
  static void Function()? _onSynced;

  static bool get isSyncing => _isSyncing;

  /// Called by [SyncScheduler] after a successful catalog sync so the
  /// ProductsProvider can reload from the now-fresh local DB.
  static void setOnSynced(void Function() callback) {
    _onSynced = callback;
  }

  /// Pulls categories + products + extras for [branchId] from the server and
  /// persists them to the local cache. Silent no-op when offline.
  ///
  /// Returns true if a server sync actually completed.
  static Future<bool> syncFromServer(
    RestaurantApiService api,
    String branchId,
  ) async {
    if (_isSyncing) return false;
    if (branchId.isEmpty) return false;

    if (!await ConnectivityService.isOnline()) {
      debugPrint('CatalogService: offline — using local catalog');
      return false;
    }

    _isSyncing = true;
    try {
      final categories = await api.getBranchCategories(branchId);
      await OfflineDatabaseService.syncCategories(
        categories.map((c) => c.toJson()).toList(), branchId,
      );

      final products = await api.getBranchProducts(branchId);
      await OfflineDatabaseService.syncProducts(
        products.map((p) => p.toJson()).toList(), branchId,
      );

      final extras = await api.getBranchExtras(branchId);
      await OfflineDatabaseService.syncGlobalExtras(
        extras.map((e) => e.toJson()).toList(), branchId,
      );

      // Also sync user PINs so local PIN-based login stays up to date
      try {
        final serverUsers = await api.getBranchUsersWithPins(branchId);
        if (serverUsers.isNotEmpty) {
          await OfflineDatabaseService.syncUsers(serverUsers, branchId);
          debugPrint('CatalogService: synced ${serverUsers.length} users');
        }
      } catch (e) {
        debugPrint('CatalogService: user sync failed (non-fatal): $e');
      }

      await LocalDatabase.saveLastCatalogSync(branchId);
      debugPrint('CatalogService: catalog synced for branch $branchId');
      _onSynced?.call();
      return true;
    } catch (e) {
      debugPrint('CatalogService: sync failed (using local): $e');
      return false;
    } finally {
      _isSyncing = false;
    }
  }

  /// Syncs only if the local catalog is older than [thresholdHours].
  static Future<bool> syncIfOutdated(
    RestaurantApiService api,
    String branchId, {
    int thresholdHours = 1,
  }) async {
    if (await LocalDatabase.isCatalogOutdated(branchId, thresholdHours: thresholdHours)) {
      return syncFromServer(api, branchId);
    }
    return false;
  }

  // ─── Local reads (always from SQLite) ──────────────────────────────────────

  /// Products for [branchId] joined with their category name, ordered for display.
  static Future<List<Map<String, dynamic>>> getProducts(String branchId) async {
    final db = await LocalDatabase.database;
    return db.rawQuery('''
      SELECT p.*, c.name_ar AS category_name_ar, c.name AS category_name
      FROM product p
      LEFT JOIN category c ON p.category_id = c.id
      WHERE p.restaurant_id = ? AND p.is_active = 1
      ORDER BY c.order_index ASC, p.name_ar ASC
    ''', [branchId]);
  }

  /// Active categories for [branchId], ordered.
  static Future<List<Map<String, dynamic>>> getCategories(String branchId) =>
      OfflineDatabaseService.getCategories(branchId);

  /// Active extras for [branchId].
  static Future<List<Map<String, dynamic>>> getExtras(String branchId) =>
      OfflineDatabaseService.getAllGlobalExtras(branchId);
}
